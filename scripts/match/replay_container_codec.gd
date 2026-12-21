extends RefCounted

## 容器声明编码的唯一实现：初始表与变化流共用，避免两套 typed 容器声明。
## 返回 [builtin, native_class_name, script_name]；脚本类型未声明时返回空数组。
const Schema = preload("res://scripts/match/replay_state_schema.gd")

static func declaration(value) -> Array:
	if not (value is Array or value is Dictionary):
		return []
	return declaration_for(value.get_typed_builtin(), value.get_typed_class_name(), value.get_typed_script())

static func declaration_for(builtin:int, native_name:StringName, script) -> Array:
	var name: String = Schema.script_name(script) if script != null else ""
	if script != null and name.is_empty():
		return []
	return [builtin, str(native_name), name]

static func type_name(value) -> String:
	return "Array" if value is Array else "Dictionary"
