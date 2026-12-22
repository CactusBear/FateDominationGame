extends RefCounted

## 一次读取的原生租约；调用方须持有到读取/复制及校验全部完成。
## 不赋予路径权限，不解析存档，不创建额外锁文件；无后端时明确拒绝。
const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const BACKEND:StringName = &"FateArchiveReadGuard"
var _backend:Object
var identity:String = ""
var error:String = ""
var _size:int = -1
var _source:String = ""

func open_read(approved_root:String, source:String, expected_identity:String = "") -> bool:
	if _backend != null:
		error = "读取租约已打开"
		return false
	if not ClassDB.class_exists(BACKEND) or not ClassDB.can_instantiate(BACKEND):
		error = "缺少受保护存档读取组件，拒绝在未保护状态下读档"
		return false
	var candidate:Object = ClassDB.instantiate(BACKEND)
	if candidate == null or not candidate.has_method("open_read") or not candidate.has_method("close_read"):
		error = "受保护存档读取接口不完整"
		return false
	var resolved_root:String = Paths.resolve_trusted_user_root(approved_root)
	var resolved_source:String = Paths.resolve_trusted_user_root(source)
	var result:Variant = candidate.call("open_read", resolved_root if not resolved_root.is_empty() else ProjectSettings.globalize_path(approved_root), resolved_source if not resolved_source.is_empty() else ProjectSettings.globalize_path(source), expected_identity)
	if not result is Dictionary or result.get("ok") != true or not result.get("identity") is String or result.identity.is_empty():
		candidate.call("close_read")
		error = "存档读取被拒绝：" + str(result.get("code", "invalid_result") if result is Dictionary else "invalid_result")
		return false
	if OS.get_name() == "macOS":
		if not candidate.has_method("verify_read") or not candidate.has_method("read_chunk") or not result.get("size") is int or result.size < 0:
			candidate.call("close_read")
			error = "缺少受保护存档分块读取能力"
			return false
		_size = result.size
	_source = ProjectSettings.globalize_path(source)
	_backend = candidate
	identity = result.identity
	error = ""
	return true

func open_owned(root:String, path:String, owned_identity:String) -> bool:
	if owned_identity.is_empty() or not open_read(root,path): return false
	if preload("res://scripts/io/archive_delete.gd").new().identify(root,path) == owned_identity and verify_read(): return true
	close_read()
	error = "托管文件身份已变化"
	return false

func close_read() -> void:
	if _backend != null: _backend.call("close_read")
	_backend = null
	identity = ""
	_source = ""
	_size = -1

func verify_read() -> bool:
	if _backend == null or not error.is_empty(): return false
	if OS.get_name() != "macOS": return true
	var receipt:Variant = _backend.call("verify_read")
	if receipt is Dictionary and receipt.get("ok") == true and receipt.get("identity") == identity and receipt.get("size") == _size: return true
	error = "读取期间存档已变化或无法确认身份"
	return false

## 每次解析独立游标，共享租约时不重开路径。macOS 的协作锁无法阻止外部改写。
class Cursor:
	var lease
	var position:int = 0
	func get_position() -> int: return position
	func get_length() -> int: return lease._size
	func get_error() -> Error: return OK if lease.error.is_empty() else ERR_FILE_CANT_READ
	func close() -> void: lease = null
	func get_buffer(amount:int) -> PackedByteArray:
		if not lease.error.is_empty() or amount < 0 or amount > lease._size - position: return PackedByteArray()
		var bytes := PackedByteArray()
		while bytes.size() < amount:
			var count := mini(amount - bytes.size(), 8 * 1024 * 1024)
			var part:Variant = lease._backend.call("read_chunk", position, count)
			if not part is Dictionary or part.get("ok") != true or not part.get("data") is PackedByteArray or part.data.size() != count:
				lease.error = "存档分块读取失败或文件已变化"
				return PackedByteArray()
			position += count
			bytes.append_array(part.data)
		return bytes
	func get_32() -> int:
		var bytes := get_buffer(4)
		return bytes.decode_u32(0) if bytes.size() == 4 else 0

func stream(path:String) -> Object:
	if OS.get_name() != "macOS": return FileAccess.open(path, FileAccess.READ)
	var absolute := ProjectSettings.globalize_path(path)
	if _backend == null and not open_read(absolute.get_base_dir(), absolute): return null
	if absolute != _source or not verify_read(): return null
	var cursor := Cursor.new()
	cursor.lease = self
	return cursor

static func verified(input:Object) -> bool:
	return input is FileAccess or (input is Cursor and input.lease != null and input.lease.verify_read())

func sha256(path:String) -> String:
	if OS.get_name() != "macOS": return FileAccess.get_sha256(path)
	var input = stream(path)
	var hash := HashingContext.new()
	if input == null or hash.start(HashingContext.HASH_SHA256) != OK: return ""
	while input.get_position() < _size:
		var bytes:PackedByteArray = input.get_buffer(mini(_size - input.get_position(), 256 * 1024))
		if bytes.is_empty() or hash.update(bytes) != OK: return ""
	return hash.finish().hex_encode() if verify_read() else ""
