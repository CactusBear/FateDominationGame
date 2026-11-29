extends RefCounted

## 一次读取的原生租约；调用方须持有到读取/复制及校验全部完成。
## 不赋予路径权限，不解析存档，不创建额外锁文件；无后端时明确拒绝。
const BACKEND:StringName = &"FateArchiveReadGuard"
var _backend:Object
var identity:String = ""
var error:String = ""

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
	var result:Variant = candidate.call("open_read", ProjectSettings.globalize_path(approved_root), ProjectSettings.globalize_path(source), expected_identity)
	if not result is Dictionary or result.get("ok") != true or not result.get("identity") is String or result.identity.is_empty():
		candidate.call("close_read")
		error = "存档读取被拒绝：" + str(result.get("code", "invalid_result") if result is Dictionary else "invalid_result")
		return false
	_backend = candidate
	identity = result.identity
	error = ""
	return true

func open_owned(root:String, path:String, owned_identity:String) -> bool:
	if owned_identity.is_empty() or not open_read(root,path): return false
	if preload("res://scripts/io/archive_delete.gd").new().identify(root,path) == owned_identity: return true
	close_read()
	error = "托管文件身份已变化"
	return false

func close_read() -> void:
	if _backend != null: _backend.call("close_read")
	_backend = null
	identity = ""
