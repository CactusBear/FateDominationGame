class_name MatchSaveFile
extends RefCounted

## 单个存档文件的记录排布（D90.19-1/-12/-37）：第 0 条是存档头，之后「文件块」与普通记录逐条追加。
## 本模块只管字节与排布，不认识规则、对局或卡牌；逐帧格式、哈希链、截断识别全部复用 MatchJournal。
## 写入方与读取方都只经过这里，不再各自拼存档内文件名。
const Journal = preload("res://scripts/match/match_journal.gd")
const FILE_KIND := "save_file"
const DEFAULT_CHUNK_BYTES:int = 4 * 1024 * 1024
## 单块上限取 MatchJournal 单帧上限；帧自身编码开销导致超限时由 MatchJournal 拒绝并如实报错。
const MAX_CHUNK_BYTES:int = Journal.MAX_FRAME_BYTES
const FILE_FIELDS:Array = ["kind", "name", "index", "count", "size", "sha256", "bytes"]

## 进程内「已打开」登记：只在内存，不落盘，进程崩溃不留残留（D90.19-21/-23）。
static var _open_paths:Dictionary = {}
static var _open_mutex:Mutex = Mutex.new()

var error:String = ""
var path:String = ""
var _journal = null
var _key:String = ""
var _files_written:Dictionary = {}

## 新建存档文件并写入存档头；同一路径已存在或本进程已打开时拒绝，不覆盖。
func create(target:String, header:Dictionary) -> bool:
	if _journal != null: return _fail("存档文件已打开")
	error = ""
	if target.is_empty(): return _fail("存档路径为空")
	if header.get("kind") == FILE_KIND: return _fail("存档头不能是文件块")
	var key:String = path_key(target)
	if not _claim(key): return _fail("本程序已打开同一存档，拒绝重复写入")
	var journal = Journal.new()
	if not journal.create(target, header):
		_release(key)
		return _fail(journal.error)
	_journal = journal
	_key = key
	path = target
	_files_written.clear()
	return true

## 打开已有存档并从末尾接着写（续录、进行中文件用）；损坏、截断或有未写完文件的存档拒绝续写。
## 已写过的文件名照常登记，续写时不能再写同名文件。
func open_append(target:String, maintenance:Callable = Callable()) -> bool:
	if _journal != null: return _fail("存档文件已打开")
	error = ""
	if target.is_empty(): return _fail("存档路径为空")
	var key:String = path_key(target)
	if not _claim(key): return _fail("本程序已打开同一存档，拒绝重复写入")
	var parsed:Dictionary = read(target, maintenance)
	if not parsed.ok or parsed.truncated or not parsed.incomplete.is_empty():
		_release(key)
		return _fail("不能续写损坏、截断或有未写完文件的存档" + ("" if parsed.ok else ": " + str(parsed.error)))
	var journal = Journal.new()
	if not journal.resume(target, maintenance):
		_release(key)
		return _fail(journal.error)
	_journal = journal
	_key = key
	path = target
	_files_written.clear()
	for name in parsed.files:
		_files_written[name] = digest_hex(parsed.files[name])
	return true

## 把一份文件按块写入；块大小由调用方给出，默认 4MB，上限为单帧上限。
func append_file(name:String, bytes:PackedByteArray, chunk_bytes:int = DEFAULT_CHUNK_BYTES) -> bool:
	if not error.is_empty(): return false
	if _journal == null: return _fail("存档文件未打开或已关闭")
	if not valid_name(name): return _fail("存档内文件名无效: " + name)
	if chunk_bytes <= 0 or chunk_bytes > MAX_CHUNK_BYTES: return _fail("分块大小无效: %d" % chunk_bytes)
	if _files_written.has(name): return _fail("存档内文件重名: " + name)
	var size:int = bytes.size()
	# 空文件也写一块，读取方才能区分「空文件」与「没有这个文件」。
	var count:int = maxi(1, (size + chunk_bytes - 1) / chunk_bytes)
	var sha:String = digest_hex(bytes)
	for index in range(count):
		var start:int = index * chunk_bytes
		var part:PackedByteArray = bytes.slice(start, mini(start + chunk_bytes, size))
		if not _journal.append({"kind":FILE_KIND, "name":name, "index":index, "count":count, "size":size, "sha256":sha, "bytes":part}):
			return _fail(_journal.error)
	_files_written[name] = sha
	return true

## 追加一条普通记录（变化、日志等）；不接受冒充文件块的记录。
func append(record:Dictionary) -> bool:
	if not error.is_empty(): return false
	if _journal == null: return _fail("存档文件未打开或已关闭")
	if record.get("kind") == FILE_KIND: return _fail("普通记录不能冒充文件块")
	if not _journal.append(record): return _fail(_journal.error)
	return true

func flush() -> bool:
	if not error.is_empty(): return false
	if _journal == null: return _fail("存档文件未打开或已关闭")
	if not _journal.flush(): return _fail(_journal.error)
	return true

## 只关闭文件并注销登记；是否成功由调用方读 error。
func close() -> void:
	if _journal != null:
		_journal.close()
		_journal = null
	if not _key.is_empty():
		_release(_key)
		_key = ""

func is_open() -> bool:
	return _journal != null

## 已写入的记录条数（含存档头与文件块）；只读查询。
func written_records() -> int:
	return _journal.written_records() if _journal != null else 0

func _notification(what:int) -> void:
	if what == NOTIFICATION_PREDELETE and not _key.is_empty():
		_release(_key)
		_key = ""

func _fail(reason:String) -> bool:
	error = reason
	return false

## 取第一条指定类别的普通记录（存档头与文件块不算）；复用 read 的完整校验，不另写一套解析。找不到返回 ok=false。
static func read_first(target:String, kind:String, maintenance:Callable = Callable(), lease = null) -> Dictionary:
	var result:Dictionary = {"ok":false, "error":"", "header":{}, "record":{}, "truncated":false}
	var parsed:Dictionary = read(target, maintenance, lease)
	result.truncated = parsed.truncated
	if not parsed.ok:
		result.error = parsed.error
		return result
	result.header = parsed.header
	for record in parsed.records:
		if record.get("kind") == kind:
			result.record = record
			result.ok = true
			return result
	result.error = "存档里没有 %s 记录" % kind
	return result

## 读回整个存档：存档头、文件表（逐份按存档头外的块内哈希核对）、普通记录，以及截断与未写完的文件。
## 截断只如实报告；是否接受截断档由调用方决定。
static func read(target:String, maintenance:Callable = Callable(), lease = null) -> Dictionary:
	var result:Dictionary = {"ok":false, "error":"", "header":{}, "files":{}, "records":[], "incomplete":[], "truncated":false, "error_index":-1}
	var parsed:Dictionary = Journal.new().read_all(target, maintenance, lease)
	result.truncated = bool(parsed.get("truncated", false))
	result.error_index = int(parsed.get("error_index", -1))
	if not parsed.get("ok", false):
		result.error = str(parsed.get("error", "无法读取存档"))
		return result
	var records:Array = parsed.records
	if records[0].get("kind") == FILE_KIND:
		result.error = "存档缺少存档头"
		result.error_index = 0
		return result
	var pending:Dictionary = {}
	for index in range(1, records.size()):
		if maintenance.is_valid() and maintenance.call() == false:
			result.error = "维护回调取消存档读取"
			return result
		var record:Dictionary = records[index]
		if record.get("kind") != FILE_KIND:
			result.records.append(record)
			continue
		var reason:String = _accept_chunk(record, pending, result.files)
		if not reason.is_empty():
			result.error = reason
			result.error_index = index
			return result
	var incomplete:Array = pending.keys()
	incomplete.sort()
	result.incomplete = incomplete
	result.header = records[0]
	result.ok = true
	return result

static func _accept_chunk(record:Dictionary, pending:Dictionary, files:Dictionary) -> String:
	for field in record:
		if field not in FILE_FIELDS: return "文件块含未知字段"
	for field in FILE_FIELDS:
		if not record.has(field): return "文件块缺少字段: " + field
	var name = record.name
	if not name is String or not valid_name(name): return "文件块文件名无效"
	if not record.index is int or not record.count is int or not record.size is int: return "文件块序号或大小类型无效: " + name
	if not record.sha256 is String or not _hex64(record.sha256): return "文件块哈希无效: " + name
	if not record.bytes is PackedByteArray: return "文件块内容类型无效: " + name
	if record.count < 1 or record.index < 0 or record.index >= record.count or record.size < 0: return "文件块序号或大小越界: " + name
	if files.has(name): return "存档内文件重复: " + name
	var state = pending.get(name)
	if state == null:
		if record.index != 0: return "文件块缺少开头: " + name
		state = {"count":record.count, "size":record.size, "sha256":record.sha256, "next":0, "bytes":PackedByteArray()}
		pending[name] = state
	if record.count != state.count or record.size != state.size or record.sha256 != state.sha256: return "文件块前后声明不一致: " + name
	if record.index != state.next: return "文件块顺序错误: " + name
	state.bytes.append_array(record.bytes)
	state.next += 1
	if state.bytes.size() > state.size: return "文件块超出声明大小: " + name
	if state.next < state.count: return ""
	if state.bytes.size() != state.size or digest_hex(state.bytes) != state.sha256: return "文件内容与声明哈希不符: " + name
	files[name] = state.bytes
	pending.erase(name)
	return ""

## 存档内文件名：相对路径、用 / 分隔，不含空段、. 或 ..，不含反斜杠和冒号（防止解包时逃出目标目录）。
static func valid_name(name:String) -> bool:
	if name.is_empty() or name.begins_with("/") or name.contains("\\") or name.contains(":"): return false
	for part in name.split("/"):
		if part.is_empty() or part == "." or part == "..": return false
	return true

static func digest_hex(bytes:PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	# 引擎对空输入 update 会报错；空文件的哈希就是不 update 直接 finish。
	if not bytes.is_empty(): context.update(bytes)
	return context.finish().hex_encode()

## 登记用的路径键：绝对化、规整；Windows 路径不区分大小写。
static func path_key(target:String) -> String:
	var absolute:String = ProjectSettings.globalize_path(target).simplify_path()
	return absolute.to_lower() if OS.get_name() == "Windows" else absolute

static func is_path_open(target:String) -> bool:
	_open_mutex.lock()
	var opened:bool = _open_paths.has(path_key(target))
	_open_mutex.unlock()
	return opened

static func _claim(key:String) -> bool:
	_open_mutex.lock()
	var accepted:bool = not _open_paths.has(key)
	if accepted: _open_paths[key] = true
	_open_mutex.unlock()
	return accepted

static func _release(key:String) -> void:
	_open_mutex.lock()
	_open_paths.erase(key)
	_open_mutex.unlock()

static func _hex64(value:String) -> bool:
	if value.length() != 64: return false
	for character in value:
		if character not in "0123456789abcdef": return false
	return true
