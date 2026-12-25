extends RefCounted

## 输入为草稿 content 中的整张卡。命名步骤写作 {"$op":"store_value", "args":{"value":3}, "as":"n"}。
## 引用 {"$var":"n"}。保留原生数字、下标和 func_name 描述，不经积木折叠或规范化。
## 省略尾参保留省略，{"$default":true} 明写默认值，{"$item":true} 只用于循环注入位。
## as 同名复用下标，var_index 显式指定写入位置。编译出错时返回未转换的副本。
## 对齐 json_maker/ui/result_writer.gd 的 scope_nodes，玩家候选与选项正文共享结果。
const SELECTORS := {
	"select_cards":{"fields":["candidates", "mandatory_candidates"], "shared":false},
	"select_players":{"fields":["candidates"], "shared":true}
}
const MARKERS := ["$op", "$var", "$default", "$item"]
var _maker := JsonMaker.new()
var _diagnostics:Array
var _mapping:Array

func compile_card(card:Dictionary, kind:String) -> Dictionary:
	_diagnostics = []
	_mapping = []
	var copy := card.duplicate(true)
	if not _maker.types.kinds.has(kind):
		_error("unknown_kind", [], _maker.types.kinds.keys(), kind, "填写宿主卡种")
	else:
		_object(copy, _maker.kind_spec(kind), [], [])
	var ok := not _diagnostics.any(func(d): return d.severity == "error")
	return {"ok":ok, "card":copy if ok else card.duplicate(true), "diagnostics":_diagnostics, "mapping":_mapping}

func _object(obj:Dictionary, spec:Dictionary, path:Array, native:Array) -> void:
	for group in spec.get("groups", []):
		if obj.get(group.key) is Dictionary:
			_object(obj[group.key], group, path + [group.key], native + [group.key])
	for field in spec.get("fields", []):
		if field.get("control") == "faces" and obj.get(field.key) is Array:
			for i in obj[field.key].size():
				if obj[field.key][i] is Dictionary:
					_object(obj[field.key][i], spec, path + [field.key, i], native + [field.key, i])
	for slot in spec.get("lists", []):
		var items = obj.get(slot.key)
		if not items is Array: continue
		var kind:String = slot.get("inline_item", slot.item)
		for i in items.size():
			if not items[i] is Dictionary: continue
			var suffix := [slot.key, i]
			if kind == "effect": _effect(items[i], path + suffix, native + suffix)
			else: _object(items[i], _maker.item_spec(kind), path + suffix, native + suffix)

func _effect(effect:Dictionary, path:Array, native:Array) -> void:
	var options = effect.get("options", [])
	var scope := _scope([effect.get("funcs"), options])
	var spec := _maker.item_spec("effect")
	for block in spec.blocks:
		var body = effect.get(block.key)
		_script(body, path + [block.key], native + [block.key], scope if block.key == "funcs" else _scope(body))
	if options is Array: _options(options, path + ["options"], native + ["options"], scope)
	else: _reject_markers(options, path + ["options"])
	for field in spec.fields + spec.lists:
		if field.key != "options" and effect.has(field.key): _reject_markers(effect[field.key], path + [field.key])

func _options(options:Array, path:Array, native:Array, scope:Dictionary) -> void:
	for i in options.size():
		var option = options[i]
		if not option is Dictionary: continue
		var reqs = option.get("activation_requirements")
		if reqs is Array:
			for j in reqs.size():
				if not reqs[j] is Dictionary: continue
				var suffix := [i, "activation_requirements", j, "funcs"]
				var body = reqs[j].get("funcs")
				_script(body, path + suffix, native + suffix, _scope(body))
		else: _reject_markers(reqs, path + [i, "activation_requirements"])
		_reject_markers(option.get("quantity_range"), path + [i, "quantity_range"])
		for field in SELECTORS:
			if not option.get(field) is Dictionary: continue
			for key in SELECTORS[field].fields:
				var body = option[field].get(key)
				var suffix := [i, field, key]
				_script(body, path + suffix, native + suffix, scope if SELECTORS[field].shared else _scope(body))
		_script(option.get("funcs"), path + [i, "funcs"], native + [i, "funcs"], scope)

func _scope(body) -> Dictionary:
	return {"next":_max_index(body) + 1, "names":{}}

## 只预留原生结果读写。积木编码器的 max_var 也识别 s/t 等编辑器字段，
## 原生扩展数据可以有同名键，且延迟执行体的旧编号不能占用父效果的槽位。
func _max_index(value) -> int:
	var best := -1
	if value is Array:
		for child in value: best = maxi(best, _max_index(child))
		return best
	if not value is Dictionary: return best
	var named:bool = value.has("$op") and not value.has("func_name") and not value.has("sub_func")
	var name:String = str(value["$op"] if named else value.get("func_name", ""))
	if name == "" and not value.has("sub_func"):
		if value.size() == 1 and (value.get("self_var") is int or value.get("self_var") is float):
			return int(value.self_var)
		for key in value:
			if key == "activation_requirements" or (SELECTORS.has(key) and not SELECTORS[key].shared): continue
			best = maxi(best, _max_index(value[key]))
		return best
	if value.get("var_index") is int or value.get("var_index") is float: best = int(value.var_index)
	best = maxi(best, _max_index(value.get("condition")))
	var params = value.get("args" if named else "parameters")
	if not params is Dictionary and not params is Array: return best
	var spec := _maker.block_spec(name)
	var signature:Array = _maker.ops.operation_of(name).get("params", [])
	for key in params.keys() if params is Dictionary else range(params.size()):
		var arg:String = str(key) if params is Dictionary or key >= signature.size() else signature[key].name
		var kind := _maker.param_kind(name, arg)
		if kind in ["effect_data", "card_data"]: continue
		if _independent(spec, arg, kind): continue
		best = maxi(best, _max_index(params[key]))
	return best

func _independent(spec:Dictionary, arg:String, kind:String) -> bool:
	return spec.get("independent_results", false) and (arg in spec.get("script", []) or kind == "options")

func _error(code:String, path:Array, expected, actual, suggestion:String) -> void:
	_diagnostics.append({"stage":"compile", "code":code, "path":path, "expected":expected,
		"actual":actual, "suggestion":suggestion, "severity":"error"})

func _reject_markers(value, path:Array) -> void:
	if value is Array:
		for i in value.size(): _reject_markers(value[i], path + [i])
	elif value is Dictionary:
		for key in value:
			if key in MARKERS:
				_error("misplaced_marker", path + [key], "原生数据", key, "保留原生值，或将外层操作改为命名步骤")
			else: _reject_markers(value[key], path + [key])

func _script(body, path:Array, native:Array, scope:Dictionary, fill := -1) -> void:
	if not body is Array:
		_reject_markers(body, path)
		return
	for i in body.size():
		body[i] = _step(body[i], path + [i], native + [i], scope, fill)

func _step(step, path:Array, native:Array, scope:Dictionary, fill := -1):
	if not step is Dictionary:
		_reject_markers(step, path)
		return step
	if step.has("func_name") or step.has("sub_func") or not step.has("$op"):
		_reject_markers(step, path)
		_mapping.append({"path":path, "native_path":native, "var_index":step.get("var_index", -1), "preserved":true})
		return step
	var name = step["$op"]
	var op := _maker.ops.operation_of(str(name))
	if op.is_empty() or op.hidden or not op.registered:
		_error("unknown_operation", path + ["$op"], "当前公开操作", name, "按操作表选择操作名")
		return step
	var args = step.get("args", {})
	if not args is Dictionary:
		_error("invalid_args", path + ["args"], "参数名字典", args, "按操作表填写参数")
		return step
	for key in step:
		if key not in ["$op", "args", "condition", "as", "var_index"]:
			_error("unknown_step_field", path + [key], "命名步骤字段", key, "额外字段请用原生步骤保留")
	var result := {"func_name":name, "parameters":[]}
	if step.has("condition"):
		result.condition = _value(step.condition, path + ["condition"], native + ["condition"], scope)
	result.parameters = _parameters(op, args, path, native, scope, fill)
	_write_result(step, result, scope, path)
	_mapping.append({"path":path, "native_path":native, "var_index":result.get("var_index", -1)})
	return result

func _parameters(op:Dictionary, args:Dictionary, path:Array, native:Array, scope:Dictionary, fill:int) -> Array:
	var spec := _maker.block_spec(op.func_name)
	var deferred := []
	var injection := -1
	var last := -1
	var known := []
	for i in op.params.size():
		var p:Dictionary = op.params[i]
		if _maker.ops.is_internal_param(p): continue
		known.append(p.name)
		if _independent(spec, p.name, _maker.param_kind(op.func_name, p.name)): deferred.append(args.get(p.name))
		if args.has(p.name) or p.required: last = i
		if spec.get("fill") == p.name:
			var index = args.get(p.name, p.default)
			if index is Dictionary and index == {"$default":true}: index = p.default
			if (index is int or index is float) and index >= 0 and int(index) == index:
				injection = int(index)
			else:
				_error("invalid_fill", path + ["args", p.name], "非负整数", index, "指定固定注入位置或保留原生循环")
	for key in args:
		if not known.has(key):
			_error("unknown_argument", path + ["args", key], known, key, "使用操作表中的公开参数名")
	var inner := _scope(deferred) if not deferred.is_empty() else scope
	var params := []
	if fill > last:
		_error("implicit_injection", path + ["args"], fill, last, "显式填写注入位，或使用原生循环体")
	for i in range(last + 1):
		var p:Dictionary = op.params[i]
		var source := path + ["args", p.name]
		var target := native + ["parameters", i]
		var value = args.get(p.name)
		if i == fill and value is Dictionary and value == {"$item":true}:
			params.append(null)
			continue
		if not args.has(p.name) or (value is Dictionary and value == {"$default":true}):
			value = p.default
			if p.required or _maker.ops.is_internal_param(p) or (value is Dictionary and value.get("_base_number", false)):
				_error("unsafe_default", source, p.type, value, "请显式提供该参数，数字对象可用 number_index 引用")
			elif value is Array or value is Dictionary:
				value = value.duplicate(true)
		if i == fill and value == null:
			_error("implicit_injection", source, {"$item":true}, value, "循环会填入空位，请显式标记当前元素")
		var kind := _maker.param_kind(op.func_name, p.name)
		if p.name in spec.get("script", []) and value is Array:
			_script(value, source, target, inner, injection)
		elif p.name in spec.get("script", []) and value is Dictionary and (value.has("$op") or value.has("func_name")):
			value = _step(value, source, target, inner, injection)
		elif kind == "options" and value is Array:
			_options(value, source, target, inner)
		elif kind == "effect_data" and value is Dictionary and not _is_expression(value):
			_effect(value, source, target)
		elif kind == "card_data" and value is Dictionary and not _is_expression(value):
			var card_kind := _maker.custom_card_kind(str(args.get("card_type", "")))
			if card_kind == "": card_kind = _maker.schema.infer_card_kind_from_data(value)
			if card_kind == "": _reject_markers(value, source)
			else: _object(value, _maker.kind_spec(card_kind), source, target)
		else:
			value = _value(value, source, target, scope)
		params.append(value)
	return params

func _is_expression(value:Dictionary) -> bool:
	return value.has("func_name") or value.has("sub_func") or MARKERS.any(func(key): return value.has(key))

func _write_result(step:Dictionary, result:Dictionary, scope:Dictionary, path:Array) -> void:
	var alias = step.get("as")
	if step.has("as") and (not alias is String or alias.strip_edges().is_empty()):
		_error("invalid_name", path + ["as"], "非空结果名", alias, "填写结果名或省略 as")
		return
	if step.has("var_index"):
		var index = step.var_index
		if not (index is int or index is float) or index < 0 or int(index) != index:
			_error("invalid_index", path + ["var_index"], "非负整数", index, "填写结果下标或省略 var_index")
			return
		result.var_index = int(index)
	if alias != null:
		if not result.has("var_index"):
			if not scope.names.has(alias):
				scope.names[alias] = scope.next
				scope.next += 1
			result.var_index = scope.names[alias]
		scope.names[alias] = result.var_index

func _value(value, path:Array, native:Array, scope:Dictionary):
	if value is Array:
		for i in value.size(): value[i] = _value(value[i], path + [i], native + [i], scope)
		return value
	if not value is Dictionary: return value
	if value.has("func_name") or value.has("sub_func") or value.has("$op"):
		return _step(value, path, native, scope)
	if value.has("option_quantity_index") or value.has("number_index") or value.has("self_var"):
		_reject_markers(value, path)
		return value
	if value.size() == 1 and value.has("$var"):
		var key = value["$var"]
		if key is String and scope.names.has(key): return {"self_var":scope.names[key]}
		_error("unknown_variable", path, "已定义的结果名", key, "先在同一作用域用 as 命名结果")
	elif value.has("$item") or value.has("$default") or value.has("$var"):
		_error("invalid_marker", path, "有效参数", value, "仅在循环填入位置使用 $item，在可省略参数使用 $default")
	else:
		for key in value: value[key] = _value(value[key], path + [key], native + [key], scope)
	return value
