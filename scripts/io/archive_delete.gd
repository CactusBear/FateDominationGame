extends RefCounted

## 单个存档文件的原生身份登记与独占删除。
## 只做两件事：identify 登记“卷+文件号”（不占用文件），delete_owned 在写入已关闭后按同一身份删除。
## 不授权、不枚举、不解析存档；缺后端、接口不全一律拒绝，绝不退回 DirAccess.remove。
const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const BACKEND:StringName = &"FateArchiveDelete"
var error:String = ""

func _backend() -> Object:
	if not ClassDB.class_exists(BACKEND) or not ClassDB.can_instantiate(BACKEND):
		error = "缺少受保护存档删除组件，拒绝删除"
		return null
	var candidate:Object = ClassDB.instantiate(BACKEND)
	if candidate == null or not candidate.has_method("identify") or not candidate.has_method("delete_owned"):
		error = "受保护存档删除接口不完整"
		return null
	return candidate

## 返回登记的身份串；失败返回空串并写 error。
func identify(approved_root:String, target:String) -> String:
	var backend:Object = _backend()
	if backend == null: return ""
	var resolved_root:String = Paths.resolve_trusted_user_root(approved_root)
	var resolved_target:String = Paths.resolve_trusted_user_root(target)
	var result:Variant = backend.call("identify", resolved_root if not resolved_root.is_empty() else ProjectSettings.globalize_path(approved_root), resolved_target if not resolved_target.is_empty() else ProjectSettings.globalize_path(target))
	if not result is Dictionary or result.get("ok") != true or not result.get("identity") is String or result.identity.is_empty():
		error = "存档身份登记被拒绝：" + str(result.get("stage", "invalid_result") if result is Dictionary else "invalid_result")
		if result is Dictionary and result.get("stage") == "linked_ancestor":
			error = "存档目录经过链接，不能安全删除"
		return ""
	error = ""
	return result.identity

## 回执原样带回 stage/native_error/recovery_required，由调用方决定如何报告。
func delete_owned(approved_root:String, target:String, expected_identity:String) -> Dictionary:
	var backend:Object = _backend()
	if backend == null: return {"ok":false, "stage":"backend_missing", "recovery_required":false, "reason":error}
	var resolved_root:String = Paths.resolve_trusted_user_root(approved_root)
	var resolved_target:String = Paths.resolve_trusted_user_root(target)
	var result:Variant = backend.call("delete_owned", resolved_root if not resolved_root.is_empty() else ProjectSettings.globalize_path(approved_root), resolved_target if not resolved_target.is_empty() else ProjectSettings.globalize_path(target), expected_identity)
	if not result is Dictionary or not result.get("ok") is bool or not result.get("stage") is String or not result.get("recovery_required") is bool:
		return {"ok":false, "stage":"invalid_result", "recovery_required":false, "reason":"受保护存档删除回执无效"}
	var receipt:Dictionary = result.duplicate(true)
	receipt["reason"] = "" if receipt.ok else "存档删除被拒绝：" + str(receipt.stage)
	return receipt
