class_name JsonMakerReflectionOps
extends RefCounted

## 负责操作脚本目录扫描、形参与返回值反射（统一用 _load_op_script）、
## 非字面量默认值解析、内部运行期形参/操作隐藏、单一真值 result_of/has_result、
## 泛型数组与父类向下收窄类型门禁及 BoardPowerQuery 白名单判定。

const OPS_DIR := "res://scripts/system/operations/"
const ALL_OPS_PATH := "res://scripts/system/global/all_operations.gd"
const UNREGISTERED := "未登记"

var _maker_ref:WeakRef
var _maker:
	get: return _maker_ref.get_ref()
var operations:Array = []
var _op_mtimes := {}
var _class_parents = null


func _init(maker) -> void:
	_maker_ref = weakref(maker)


func load_operations() -> void:
	operations.clear()
	var table:Dictionary = AllOperations.TABLE
	var category_shown:Dictionary = AllOperations.CATEGORY_SHOWN
	var cur_mtime := FileAccess.get_modified_time(ALL_OPS_PATH)
	if _op_mtimes.has(ALL_OPS_PATH) and int(_op_mtimes[ALL_OPS_PATH]) != cur_mtime:
		var fresh = ResourceLoader.load(ALL_OPS_PATH, "", ResourceLoader.CACHE_MODE_IGNORE)
		if fresh is Script:
			var consts:Dictionary = fresh.get_script_constant_map()
			table = consts.get("TABLE", table)
			category_shown = consts.get("CATEGORY_SHOWN", category_shown)
	_op_mtimes[ALL_OPS_PATH] = cur_mtime
	var by_class := {}
	for func_name in table:
		by_class[str(table[func_name].get("class", ""))] = str(func_name)
	for file_name in op_files():
		var class_text:String = str(file_name).get_basename()
		var func_name := str(by_class.get(class_text, _snake(class_text)))
		if LoadHelper.func_name_to_class_name(func_name) != class_text:
			continue
		var path:String = OPS_DIR + str(file_name)
		var reflected:Dictionary = _reflect_exec(class_text)
		if reflected.is_empty():
			continue
		var row:Dictionary = table.get(func_name, {})
		var registered := not row.is_empty()
		var null_labels:Dictionary = block_spec(func_name).get("null_labels", {})
		for param in reflected.params:
			if null_labels.has(param.name):
				param["null_label"] = str(null_labels[param.name])
		var summary := str(row.get("summary", "")) if registered else _script_comment(path)
		var item := {
			"func_name": func_name,
			"shown": str(block_spec(func_name).get("say", summary if summary != "" else func_name)),
			"category": str(category_shown.get(row.get("category", ""), row.get("category", ""))) if registered else UNREGISTERED,
			"params": reflected.params,
			"variadic": reflected.variadic,
			"returns": str(reflected.returns),
			"registered": registered,
			"hidden": RuleConventions.HIDDEN_INTERNAL_OPS.has(func_name),
			"power_only": false,
			"help": str(block_spec(func_name).get("help", summary))
		}
		operations.append(item)
	for item in _power_blocks():
		item.shown = str(block_spec(item.func_name).get("say", item.shown))
		item["help"] = str(block_spec(item.func_name).get("help", ""))
		operations.append(item)
	for item in operations:
		item["say"] = _say_of(item)
	operations.sort_custom(func(a, b): return str(a.category) + a.shown < str(b.category) + b.shown)


func block_spec(func_name:String) -> Dictionary:
	return _maker.types.get("blocks", {}).get(func_name, {})


func operation_of(func_name:String) -> Dictionary:
	for item in operations:
		if item.func_name == func_name:
			return item
	for item in _power_blocks():
		if item.func_name == func_name:
			return item
	return {}


func is_hidden_op(func_name:String) -> bool:
	return RuleConventions.HIDDEN_INTERNAL_OPS.has(func_name)


func is_power_only_op(func_name:String) -> bool:
	return bool(operation_of(func_name).get("power_only", false))


func is_power_query_op(func_name:String) -> bool:
	return BoardPowerQuery.supports_descriptor(func_name)


func is_internal_param(param:Dictionary) -> bool:
	return bool(param.get("internal", false))


func visible_params(func_name:String) -> Array:
	var out:Array = []
	for p in operation_of(func_name).get("params", []):
		if not is_internal_param(p):
			out.append(p)
	return out


func categories() -> Array:
	var out:Array = _maker.types.get("categories", []).duplicate()
	var known := {}
	for item in out:
		known[str(item.id)] = true
	for op in operations:
		if bool(op.get("hidden", false)):
			continue
		var cat := str(op.category)
		if known.has(cat):
			continue
		known[cat] = true
		out.append({"id": cat, "shown": "新操作" if cat == UNREGISTERED else cat, "color": "#8C8C8C", "reporter": false})
	return out


func category_of(category_shown:String) -> Dictionary:
	for item in categories():
		if str(item.id) == category_shown:
			return item
	return {}


func container_params() -> Dictionary:
	var out := {}
	for item in operations:
		var names:Array = block_spec(item.func_name).get("script", [])
		if names.is_empty():
			continue
		var positions:Array = []
		for i in item.params.size():
			if names.has(item.params[i].name):
				positions.append(i)
		out[item.func_name] = positions
	return out


func option_params() -> Dictionary:
	var out := {}
	for item in operations:
		var kinds:Dictionary = block_spec(item.func_name).get("kinds", {})
		var positions:Array = []
		for i in item.params.size():
			if str(kinds.get(item.params[i].name, "")) == "options":
				positions.append(i)
		if not positions.is_empty():
			out[item.func_name] = positions
	return out


func param_kind(func_name:String, param_name:String) -> String:
	var own:Dictionary = block_spec(func_name).get("kinds", {})
	if own.has(param_name):
		return str(own[param_name])
	return str(_maker.types.get("param_kinds", {}).get(param_name, ""))


func param_shown(name:String) -> String:
	var table:Dictionary = _maker.types.get("param_names", {})
	return str(table[name]) if table.has(name) else name


func param_accept(func_name:String, param_name:String, type_name:String) -> String:
	var own:Dictionary = block_spec(func_name).get("accepts", {})
	if own.has(param_name):
		return str(own[param_name])
	var table:Dictionary = _maker.types.get("param_accepts", {})
	if table.has(param_name) and param_name != "note":
		return str(table[param_name])
	return type_name


## 单一真值：blocks[x].result 优先，否则取反射到的 exec 返回类型。
func result_of(func_name:String) -> String:
	var spec := block_spec(func_name)
	if spec.has("result"):
		return str(spec.result)
	return str(operation_of(func_name).get("returns", ""))


## 废弃独立 no_result.funcs，以 result_of != "none" && != "void" 为唯一真值。
func has_result(func_name:String) -> bool:
	var r := result_of(func_name)
	return r != "none" and r != "void"


func type_fits(accept:String, result:String) -> bool:
	if result == "none" or result == "void":
		return false
	if _unknown_type(accept) or _unknown_type(result):
		return true
	for want in accept.split("|"):
		for got in result.split("|"):
			if _one_type_fits(want.strip_edges(), got.strip_edges()):
				return true
	return false


func say_of(func_name:String) -> String:
	var op := operation_of(func_name)
	return str(op.get("say", block_spec(func_name).get("say", func_name)))


func help_of(func_name:String) -> String:
	return str(operation_of(func_name).get("help", block_spec(func_name).get("help", "")))


func op_files() -> Array:
	var out:Array = []
	var dir := DirAccess.open(OPS_DIR)
	if dir == null:
		return out
	for file_name in dir.get_files():
		var name := file_name.trim_suffix(".remap")
		if name.ends_with(".gd"):
			out.append(name)
	out.sort()
	return out


func catalog_signature() -> String:
	var parts:Array = []
	for file_name in op_files():
		parts.append(file_name + ":" + str(FileAccess.get_modified_time(OPS_DIR + file_name)))
	parts.append(str(FileAccess.get_modified_time(ALL_OPS_PATH)))
	parts.append(str(FileAccess.get_modified_time(JsonMakerSchemaRegistry.TYPES_PATH)))
	return "|".join(PackedStringArray(parts))


func _unknown_type(type_name:String) -> bool:
	return type_name in ["", "Variant", "Nil"]


func _one_type_fits(want:String, got:String) -> bool:
	if _unknown_type(want) or _unknown_type(got) or want == got:
		return true
	var want_elem = _array_elem(want)
	var got_elem = _array_elem(got)
	if want_elem != null or got_elem != null:
		if want_elem == null:
			return want == "Array"
		if got_elem == null:
			return got == "Array"
		return _one_type_fits(want_elem, got_elem)
	var families:Dictionary = _maker.types.get("type_families", {})
	for family in families:
		if family == "note":
			continue
		var members:Array = families[family]
		var want_in:bool = want == family or members.has(want)
		var got_in:bool = got == family or members.has(got)
		if want_in and got_in:
			return true
	if got == "player":
		return want == "int" or want == "number"
	if want == "player":
		return got == "int" or got == "number"
	# 允许子类填父类，也允许运行时动态向下收窄（父类 BaseCard/BaseObject 填入 BaseHandCard/BaseSkill 空位）
	return _is_subclass(got, want) or _is_subclass(want, got)


func _array_elem(type_name:String):
	if type_name.begins_with("Array[") and type_name.ends_with("]"):
		return type_name.substr(6, type_name.length() - 7)
	return null


func _is_subclass(child:String, parent:String) -> bool:
	if not _class_parents is Dictionary:
		_class_parents = {}
		for info in ProjectSettings.get_global_class_list():
			_class_parents[str(info["class"])] = str(info["base"])
	var at := child
	var guard := 0
	while _class_parents.has(at) and guard < 32:
		at = str(_class_parents[at])
		if at == parent:
			return true
		guard += 1
	return false


func _power_blocks() -> Array:
	return [
		{"func_name": "area_benefit_factor", "shown": "战场地利倍率", "category": "威力计算", "returns": "none", "registered": true, "hidden": false, "power_only": true, "params": [
			{"name": "factor", "type": "BaseNumber", "required": true, "default": null}
		]},
		{"func_name": "power_contribution", "shown": "给这名玩家加上合计威力", "category": "威力计算", "returns": "none", "registered": true, "hidden": false, "power_only": true, "params": [
			{"name": "unused", "type": "Variant", "required": false, "default": null},
			{"name": "amount", "type": "BaseNumber", "required": true, "default": null},
			{"name": "player_id", "type": "int", "required": true, "default": null},
			{"name": "set_value", "type": "BaseNumber", "required": false, "default": null}
		]},
		{"func_name": "attack_power_contribution", "shown": "按攻击牌条件加上合计威力", "category": "威力计算", "returns": "none", "registered": true, "hidden": false, "power_only": true, "params": [
			{"name": "attributes", "type": "Array", "required": false, "default": []},
			{"name": "amount", "type": "BaseNumber", "required": true, "default": null},
			{"name": "player_id", "type": "int", "required": true, "default": null},
			{"name": "only_card", "type": "Variant", "required": false, "default": null},
			{"name": "except_card", "type": "Variant", "required": false, "default": null},
			{"name": "category", "type": "String", "required": false, "default": ""},
			{"name": "min_power", "type": "int", "required": false, "default": -1}
		]},
		{"func_name": "card_power_contribution", "shown": "把这张牌的威力加减", "category": "威力计算", "returns": "none", "registered": true, "hidden": false, "power_only": true, "params": [
			{"name": "card", "type": "BaseCard", "required": true, "default": null},
			{"name": "vary", "type": "BaseNumber", "required": true, "default": null},
			{"name": "set_value", "type": "BaseNumber", "required": false, "default": null},
			{"name": "player_id", "type": "int", "required": true, "default": null},
			{"name": "allowed", "type": "Array", "required": false, "default": []}
		]}
	]


func _say_of(item:Dictionary) -> String:
	var spec := block_spec(str(item.func_name))
	if spec.has("say"):
		return str(spec.say)
	var parts:Array = [str(item.shown)]
	for p in item.get("params", []):
		if not is_internal_param(p):
			parts.append("{" + str(p.name) + "}")
	return " ".join(PackedStringArray(parts))


func _load_op_script(path:String):
	var mtime := FileAccess.get_modified_time(path)
	var changed:bool = _op_mtimes.has(path) and int(_op_mtimes[path]) != mtime
	_op_mtimes[path] = mtime
	if changed:
		return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	return load(path)


func _reflect_exec(class_name_text:String) -> Dictionary:
	var path := OPS_DIR + class_name_text + ".gd"
	if not ResourceLoader.exists(path):
		return {}
	var script = _load_op_script(path)
	if not script is GDScript or not script.can_instantiate():
		return {}
	var consts:Dictionary = script.get_script_constant_map()
	var inst = script.new()
	var source := FileAccess.get_file_as_string(path)
	for method in inst.get_method_list():
		if method.name != "exec":
			continue
		var args:Array = method.args
		var defaults:Array = method.default_args
		var required := args.size() - defaults.size()
		var params:Array = []
		for i in args.size():
			var arg:Dictionary = args[i]
			var pname := str(arg.name)
			var type_name := str(arg.class_name) if arg.class_name != &"" else type_string(arg.type)
			var default_value = null if i < required else defaults[i - required]
			default_value = _resolve_source_default(pname, default_value, source, consts)
			var entry := {
				"name": pname,
				"type": type_name,
				"required": i < required,
				"default": default_value,
				"internal": RuleConventions.HIDDEN_INTERNAL_PARAMS.has(pname)
			}
			if default_value is Array and default_value.size() == 1 and str(default_value[0]) == "":
				entry["sentinel_empty_array_str"] = true
			params.append(entry)
		var ret_type := _extract_return_type(method.get("return", {}))
		return {"params": params, "returns": ret_type, "variadic": (int(method.flags) & METHOD_FLAG_VARARG) != 0}
	return {}


func _resolve_source_default(pname:String, default_value, source:String, consts:Dictionary):
	var num_rx := RegEx.create_from_string(pname + "\\s*:\\s*BaseNumber\\s*=\\s*BaseNumber\\.new\\(\\s*(-?[0-9.]+)\\s*\\)")
	var num_hit := num_rx.search(source)
	if num_hit != null:
		return {"_base_number": true, "number": num_hit.get_string(1).to_float()}
	var const_rx := RegEx.create_from_string(pname + "\\s*(?::[^=,)]+)?\\s*=\\s*([A-Z][A-Z0-9_]*)")
	var const_hit := const_rx.search(source)
	if const_hit != null and consts.has(const_hit.get_string(1)):
		var cv = consts[const_hit.get_string(1)]
		return cv.duplicate(true) if (cv is Array or cv is Dictionary) else cv
	if default_value is BaseNumber:
		return {"_base_number": true, "number": default_value.number}
	if default_value is Object:
		return null
	if default_value is Array or default_value is Dictionary:
		return default_value.duplicate(true)
	return default_value


func _extract_return_type(ret:Dictionary) -> String:
	if str(ret.get("class_name", "")) != "":
		return str(ret.class_name)
	match int(ret.get("type", TYPE_NIL)):
		TYPE_BOOL, TYPE_ARRAY, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_DICTIONARY:
			return type_string(int(ret.type))
	return ""


func _snake(class_text:String) -> String:
	var out := ""
	for i in class_text.length():
		var ch := class_text[i]
		if ch != ch.to_lower() and i > 0:
			out += "_"
		out += ch.to_lower()
	return out


func _script_comment(path:String) -> String:
	var lines:Array = []
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var text := line.strip_edges()
		if text.begins_with("func "):
			break
		if text.begins_with("#"):
			lines.append(text.trim_prefix("#").strip_edges())
	return " ".join(PackedStringArray(lines)).left(120)
