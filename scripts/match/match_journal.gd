class_name MatchJournal
extends RefCounted

## 仅保存基础 Variant 的带长度帧日志。哈希用于检测损坏，不是身份认证。
const MAGIC := "FATEJNL1"
const MAX_FRAME_BYTES := 16 * 1024 * 1024
var error: String = ""
var _file: FileAccess
var _sequence: int = 0
var _previous: PackedByteArray = PackedByteArray()
const FRAME_VERSION:int = 2
# 事务审计只在内存（D90.19-25）：发编号、重复键检查、尾部只消费一次；不写文件、不设条数上限（D90.19-26）。
# 审计在规则图之外，不被撤销；不透明根身份不携带牌面或凭据。
const AUDIT_VERSION:int = 3
const AUDIT_EVENTS:Array = ["start", "child", "pause", "resume", "rollback_intent", "rollback", "commit", "tail_registered", "tail_consumed", "aborted"]
const AUDIT_REASONS:Array = ["", "host_skip", "player_choice", "step_budget", "time_budget", "checkpoint_unavailable", "redacted"]
## 内存里只保留最近这么多条审计记录供诊断；编号、重复键与尾部消费不受此限。
const AUDIT_RECENT_RECORDS:int = 4096
var _append_mutex:Mutex = Mutex.new()
var _written_length:int = 0
static var _audit_mutex:Mutex = Mutex.new()
static var _audit_namespace:String = ""
static var _root_names:Dictionary = {}
static var _audit_receipts:Dictionary = {}
static var _audit_phases:Dictionary = {}
static var audit_error:String = ""
static var audit_records:Array = []
static var audit_revision:int = 0
static var _audit_identity:int = 0
static var _audit_previous:String = ""
static var _tail_consumptions:Dictionary = {}

# 只读图外观察；不创建命名空间、不分配编号。
static func audit_boundary() -> Dictionary:
	_audit_mutex.lock()
	var boundary:Dictionary = {"identity":_audit_identity, "revision":audit_revision,
		"records":audit_records.size(), "hash":_audit_previous, "error":audit_error}
	_audit_mutex.unlock()
	return boundary

# 影子诊断而非可提升的审计；无 FileAccess、live namespace/编号回指。
# 不声称复现真实审计幂等链/故障策略；需要该能力的完整 forecast 仍须 unknown。
class ShadowSink extends RefCounted:
	var error:String = ""
	var _identity:int = 0
	var _records:Array = []

	func next_audit_identity() -> int:
		if _identity == 9223372036854775807:
			error = "影子诊断身份空间已满"
			return 0
		_identity += 1
		return _identity

	func audit_event(event:String, metadata:Dictionary = {}) -> bool:
		if not error.is_empty(): return false
		if event not in MatchJournal.AUDIT_EVENTS or not MatchJournal._plain(metadata):
			error = "影子诊断事件或基础载荷无效"
			return false
		_records.append({"event":event, "metadata":metadata.duplicate(true)})
		return true

	func records() -> Array:
		return _records.duplicate(true)

static func new_shadow_sink() -> ShadowSink:
	return ShadowSink.new()


static func next_audit_identity() -> int:
	_audit_mutex.lock()
	if _audit_identity == 9223372036854775807:
		audit_error = "事务局部身份空间已满"
		_audit_mutex.unlock()
		return 0
	_audit_identity += 1
	var identity:int = _audit_identity
	_audit_mutex.unlock()
	return identity

static func reset_audit_memory() -> bool:
	_audit_mutex.lock()
	audit_error = ""
	audit_records.clear()
	audit_revision = 0
	_audit_identity = 0
	_audit_previous = ""
	_tail_consumptions.clear()
	_root_names.clear()
	_audit_receipts.clear()
	_audit_phases.clear()
	_audit_namespace = Crypto.new().generate_random_bytes(32).hex_encode()
	var accepted:bool = _audit_namespace.length() == 64
	_audit_mutex.unlock()
	return accepted

static func audit_event(event:String, metadata:Dictionary = {}) -> bool:
	_audit_mutex.lock()
	var accepted:bool = _append_audit_event(event, metadata)
	_audit_mutex.unlock()
	return accepted

static func _append_audit_event(event:String, metadata:Dictionary) -> bool:
	if not audit_error.is_empty(): return false
	if event not in AUDIT_EVENTS:
		audit_error = "未知事务审计事件"
		return false
	var safe:Dictionary = {}
	var metadata_keys:Array = metadata.keys()
	for metadata_key in metadata_keys:
		if not metadata_key is String:
			audit_error = "事务审计字段名无效"
			return false
	metadata_keys.sort()
	for key in metadata_keys:
		if key not in ["root_id", "effect_id", "parent_id", "player_id", "card_id", "ticket_id", "consumption", "reason", "checkpoint_ready"]:
			audit_error = "事务审计字段无效"
			return false
		if key.ends_with("_id") or key == "consumption":
			var integer_value = metadata[key]
			if integer_value is float:
				var integer_limit:float = float(9007199254740991)
				if not is_finite(integer_value) or floor(integer_value) != integer_value or abs(integer_value) > integer_limit:
					audit_error = "事务审计身份及次数必须为有效整数"
					return false
				integer_value = int(integer_value)
			if not integer_value is int or (key in ["root_id", "effect_id", "parent_id", "ticket_id", "consumption"] and integer_value < 0):
				audit_error = "事务审计身份及次数必须为有效整数"
				return false
			safe[key] = integer_value
			continue
		if key == "reason" and not metadata[key] is String:
			audit_error = "事务审计原因类型无效"
			return false
		if key == "checkpoint_ready" and not metadata[key] is bool:
			audit_error = "事务审计检查点资格必须为布尔值"
			return false
		safe[key] = metadata[key]
	if safe.has("reason") and safe.reason not in AUDIT_REASONS: safe.reason = "redacted"
	if _audit_namespace.is_empty():
		_audit_namespace = Crypto.new().generate_random_bytes(32).hex_encode()
	if _audit_namespace.length() != 64:
		audit_error = "无法分配事务命名空间"
		return false
	var root_id:int = int(safe.get("root_id", 0))
	if root_id > 0 and not _root_names.has(root_id):
		_root_names[root_id] = _audit_namespace + ":" + str(root_id)
	var transaction_id:String = str(_root_names.get(root_id, _audit_namespace + ":0"))
	var payload_digest:String = _digest(var_to_bytes(safe)).hex_encode()
	var signature:String = event + ":" + payload_digest
	var phase:int = int(_audit_phases.get(root_id, 0))
	# 生命周期暂停/续行只在实际状态交替时生成新阶段；重试保持相同键。
	if event in ["pause", "resume"]:
		var last_event:String = str(_audit_phases.get("last:" + str(root_id), ""))
		if last_event != signature: phase += 1
	var key:String = transaction_id + ":" + event
	if event in ["pause", "resume"]: key += ":" + str(phase)
	if event == "child": key += ":" + str(safe.get("effect_id", 0))
	if event in ["tail_registered", "tail_consumed"]: key += ":" + str(safe.get("ticket_id", 0))
	if _audit_receipts.has(key):
		if _audit_receipts[key] == payload_digest: return true
		audit_error = "事务审计重复键载荷冲突"
		return false
	var record:Dictionary = {"format":AUDIT_VERSION, "kind":"transaction", "event":event,
		"sequence":audit_revision, "revision_before":audit_revision,
		"revision_after":audit_revision + 1, "previous_hash":_audit_previous,
		"transaction_id":transaction_id, "idempotency_key":key, "phase":phase}
	for name in safe: record[name] = safe[name]
	var hash_value:String = _digest(var_to_bytes(record)).hex_encode()
	record["hash"] = hash_value
	_audit_receipts[key] = payload_digest
	_audit_phases[root_id] = phase
	_audit_phases["last:" + str(root_id)] = signature
	_audit_previous = hash_value
	audit_revision += 1
	audit_records.append(record)
	if audit_records.size() > AUDIT_RECENT_RECORDS: audit_records.pop_front()
	return true

static func consume_tail(ticket_id:int, root_id:int) -> bool:
	_audit_mutex.lock()
	var accepted:bool = false
	# 重试 append 是幂等成功；消费能力则必须拒绝二次执行。
	if not _tail_consumptions.has(ticket_id):
		accepted = _append_audit_event("tail_consumed", {"ticket_id":ticket_id, "root_id":root_id, "consumption":1})
		if accepted: _tail_consumptions[ticket_id] = 1
	_audit_mutex.unlock()
	return accepted

## 审计不写盘：「刷新」只确认内存审计没有锁存故障，调用方的失败语义保持不变。
static func flush_audit() -> bool:
	_audit_mutex.lock()
	var accepted:bool = audit_error.is_empty()
	_audit_mutex.unlock()
	return accepted

func create(path: String, header: Dictionary) -> bool:
	var accepted:bool = _create_file(path, header)
	if not accepted: close()
	return accepted

func _create_file(path:String, header:Dictionary) -> bool:
	close()
	error = ""
	if FileAccess.file_exists(path):
		error = "存档已存在，不覆盖"
		return false
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		error = "无法创建存档目录"
		return false
	_file = FileAccess.open(path, FileAccess.WRITE)
	if _file == null:
		error = "无法创建存档"
		return false
	_file.store_buffer(MAGIC.to_ascii_buffer())
	_sequence = 0
	_previous = PackedByteArray()
	_written_length = _file.get_position()
	return append(header)

func append(record: Dictionary) -> bool:
	if not audit_error.is_empty():
		error = audit_error
		return false
	_append_mutex.lock()
	var accepted:bool = _append_record(record)
	_append_mutex.unlock()
	return accepted

func _append_record(record:Dictionary) -> bool:
	if not error.is_empty(): return false
	if _file == null:
		error = "存档未打开或已关闭"
		return false
	if not _plain(record):
		error = "存档不接受可执行对象或调用句柄"
		return false
	if _file.get_length() != _written_length or _file.get_position() != _written_length:
		error = "日志在写入期间被外部修改"
		return false
	var body := var_to_bytes({"version":FRAME_VERSION, "sequence": _sequence, "record": record})
	if body.size() > MAX_FRAME_BYTES:
		error = "存档记录超出大小上限"
		return false
	var digest := _digest(_previous + body)
	_file.store_32(body.size())
	_file.store_buffer(digest)
	_file.store_buffer(body)
	_file.flush()
	if _file.get_error() != OK:
		error = "存档写入失败"
		return false
	_previous = digest
	_written_length = _file.get_position()
	_sequence += 1
	return true

func flush() -> bool:
	_append_mutex.lock()
	var accepted:bool = _flush_file()
	_append_mutex.unlock()
	if not accepted: return false
	return flush_audit()

func _flush_file() -> bool:
	if not error.is_empty(): return false
	if _file == null:
		error = "存档未打开或已关闭"
		return false
	_file.flush()
	if _file.get_error() != OK:
		error = "存档刷新失败"
		return false
	return true

## 已写入的记录条数（含文件头）；只读查询。
func written_records() -> int:
	return _sequence

func close() -> void:
	_append_mutex.lock()
	if _file != null:
		_file.close()
	_file = null
	_append_mutex.unlock()

## 打开已有日志并从末尾续写；损坏或截断的日志拒绝续写。
func resume(path: String, maintenance:Callable = Callable()) -> bool:
	var accepted:bool = _resume_file(path, maintenance)
	if not accepted: close()
	return accepted

func _resume_file(path:String, maintenance:Callable) -> bool:
	close()
	error = ""
	var parsed := read_all(path, maintenance)
	if not parsed.ok or parsed.truncated:
		error = "不能续写损坏或截断的存档"
		return false
	# 旧帧与新帧编码不同，续写必须沿用读回的真实链头。
	_previous = parsed.chain_head
	_sequence = parsed.records.size()
	_file = FileAccess.open(path, FileAccess.READ_WRITE)
	if _file == null:
		error = "无法打开存档续写"
		return false
	_file.seek_end()
	_written_length = _file.get_length()
	return true

func read_all(path: String, maintenance:Callable = Callable(), lease = null) -> Dictionary:
	var result := {"ok": false, "records": [], "truncated": false, "error": "", "error_index": -1, "chain_head":PackedByteArray()}
	if lease == null: lease = preload("res://scripts/io/archive_read_guard.gd").new()
	var file = lease.stream(path)
	if file == null:
		result.error = "无法读取存档"
		return result
	if file.get_buffer(MAGIC.length()).get_string_from_ascii() != MAGIC:
		result.error = "存档格式不兼容"
		return result
	var previous := PackedByteArray()
	while file.get_position() < file.get_length():
		if maintenance.is_valid() and maintenance.call() == false:
			result.error = "维护回调取消日志校验"
			return result
		var index: int = result.records.size()
		if file.get_length() - file.get_position() < 36:
			result.truncated = true
			break
		var length:int = file.get_32()
		if length <= 0 or length > MAX_FRAME_BYTES:
			result.error = "记录长度无效"
			result.error_index = index
			return result
		var digest:PackedByteArray = file.get_buffer(32)
		if digest.size() != 32:
			result.error = "日志摘要读取失败"
			return result
		if file.get_length() - file.get_position() < length:
			result.truncated = true
			break
		var body := PackedByteArray()
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		if not previous.is_empty(): context.update(previous)
		while body.size() < length:
			var amount:int = mini(256 * 1024, length - body.size())
			var chunk:PackedByteArray = file.get_buffer(amount)
			if chunk.size() != amount or file.get_error() != OK:
				result.error = "日志分块读取失败"
				result.error_index = index
				return result
			body.append_array(chunk)
			context.update(chunk)
			if maintenance.is_valid() and maintenance.call() == false:
				result.error = "维护回调取消日志校验"
				return result
		if context.finish() != digest:
			result.error = "记录校验失败"
			result.error_index = index
			return result
		var frame = bytes_to_var(body)
		if not frame is Dictionary or not frame.get("version", 1) is int or frame.get("version", 1) not in [1, FRAME_VERSION] or not frame.get("sequence") is int or frame.get("sequence") != index or not frame.get("record") is Dictionary or not _plain(frame):
			result.error = "记录序号或内容无效"
			result.error_index = index
			return result
		result.records.append(frame.record)
		previous = digest
	if not preload("res://scripts/io/archive_read_guard.gd").verified(file):
		result.error = "读取期间存档已变化"
		result.records.clear()
		return result
	result.chain_head = previous
	result.ok = not result.records.is_empty()
	if not result.ok:
		result.error = "存档缺少完整文件头"
	return result

static func _digest(bytes: PackedByteArray) -> PackedByteArray:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish()

static func _plain(value, depth: int = 0) -> bool:
	if depth > 128:
		return false
	if value is Array:
		for item in value:
			if not _plain(item, depth + 1):
				return false
		return true
	if value is Dictionary:
		for key in value:
			if not _plain(key, depth + 1) or not _plain(value[key], depth + 1):
				return false
		return true
	return typeof(value) in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_PACKED_BYTE_ARRAY]
