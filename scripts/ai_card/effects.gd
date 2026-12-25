extends RefCounted

## 对整张宿主做静态检查，不读取输入中声明的资源。动态结果交由加载或对局核验。
const Compiler = preload("res://scripts/ai_card/compile.gd")
var _compiler := Compiler.new()
var _maker := JsonMaker.new()
var _scripts := _maker.container_params()
var _options := _maker.option_params()
var _issues:Array

func validate(card:Dictionary, kind:String) -> Dictionary:
	var result := _compiler.compile_card(card, kind)
	if not result.ok: return result
	_issues = result.diagnostics
	var native:Dictionary = result.card
	_object(native, kind, [])
	var check := _maker.validator.validate_structure(native, kind)
	_maker.validator.check_rules(native, kind + ".json", check.errors, check.warnings)
	for error in check.errors:
		if str(error).ends_with(JsonMakerEffectValidator.BODY_CONFLICT) and _issues.any(func(d): return d.code == "conflicting_bodies"): continue
		_report("precheck", [], "通过结构和规则预检", error, "按字段和步骤提示修正", "error", "structure")
	for warning in check.warnings:
		_report("precheck_warning", [], "核实历史声明", warning, "检查外部引用，保留既有下标", "warning", "structure")
	result.ok = not _issues.any(func(d): return d.severity == "error")
	return result

func _report(code:String, path:Array, expected, actual, suggestion:String, severity := "error", stage := "effects") -> void:
	_issues.append({"stage":stage, "code":code, "path":path, "expected":expected, "actual":actual,
		"suggestion":suggestion, "severity":severity})

func _object(card:Dictionary, kind:String, path:Array) -> void:
	var spec := _maker.item_spec(kind)
	for group in [spec] + spec.get("groups", []):
		var obj = card.get(group.key) if group.has("key") else card
		if not obj is Dictionary: continue
		for slot in group.get("lists", []):
			var values = obj.get(slot.key)
			if not values is Array: continue
			var child:String = slot.get("inline_item", slot.item)
			for i in values.size():
				if not values[i] is Dictionary: continue
				var at := path + ([group.key] if group.has("key") else []) + [slot.key, i]
				if child == "effect": _effect(values[i], kind, at)
				else: _object(values[i], child, at)
	if card.get("faces") is Array:
		for i in card.faces.size():
			if card.faces[i] is Dictionary: _object(card.faces[i], kind, path + ["faces", i])

func _effect(effect:Dictionary, kind:String, path:Array) -> void:
	var choices = effect.get("options", [])
	var body = effect.get("funcs", [])
	if JsonMakerEffectValidator.conflicting_bodies(effect):
		_report("conflicting_bodies", path + ["funcs"], [], body.size(), "请将执行步骤移到对应选项")
	var context := {"kind":kind, "power":false, "numbers":effect.effect_numbers.size() if effect.get("effect_numbers") is Array else 0,
		"choices":choices.size() if choices is Array else 0}
	var main := {}
	for block in _maker.item_spec("effect").blocks:
		var steps = effect.get(block.key)
		if not steps is Array or steps.is_empty(): continue
		if block.has("only_kinds") and kind not in block.only_kinds:
			_report("invalid_position", path + [block.key], block.only_kinds, kind, "移到支持该执行位置的卡种")
		var local := context.duplicate()
		local.power = block.key == "power_query"
		_script(steps, path + [block.key], {} if local.power else main, local, -1, true)
	if choices is Array: _choices(choices, path + ["options"], main, context)

func _choices(options:Array, path:Array, scope:Dictionary, context:Dictionary) -> void:
	var local := context.duplicate()
	local.choices = options.size()
	for i in options.size():
		var option = options[i]
		if not option is Dictionary: continue
		var at := path + [i]
		var requirements = option.get("activation_requirements")
		if requirements is Array:
			for j in requirements.size():
				if requirements[j] is Dictionary:
					_script(requirements[j].get("funcs"), at + ["activation_requirements", j, "funcs"], {}, local)
		var branch := scope.duplicate(true)
		for field in Compiler.SELECTORS:
			if not option.get(field) is Dictionary: continue
			var selector:Dictionary = Compiler.SELECTORS[field]
			for key in selector.fields:
				_script(option[field].get(key), at + [field, key], branch if selector.shared else {}, local)
		_script(option.get("funcs"), at + ["funcs"], branch, local)
		_merge_possible(scope, branch)

## 条件不成立、选项未选中或循环零次时，旧值仍然有效，新变量只能视为可能赋值。
func _merge_possible(scope:Dictionary, branch:Dictionary, guard := -1) -> void:
	for index in branch:
		if not scope.has(index):
			scope[index] = {"type":branch[index].type, "maybe":true, "guard":-1 if branch[index].maybe else guard}
		elif scope[index].type != branch[index].type:
			scope[index].type = "Variant"
		if branch[index].get("writer") != scope[index].get("writer"):
			_invalidate_guard(scope, index)

func _invalidate_guard(scope:Dictionary, index:int) -> void:
	for slot in scope.values():
		if slot.get("guard") == index: slot.guard = -1

func _script(body, path:Array, scope:Dictionary, context:Dictionary, fill := -1, root := false) -> void:
	if body is Dictionary: _step(body, path, scope, context, fill, root)
	elif body is Array:
		for i in body.size():
			if body[i] is Dictionary: _step(body[i], path + [i], scope, context, fill, root)

func _step(step:Dictionary, path:Array, scope:Dictionary, context:Dictionary, fill:int, root:bool) -> String:
	var name := str(step.get("func_name", ""))
	var op := _maker.operation_of(name)
	var spec := _maker.block_spec(name)
	var event_root:bool = root and context.kind == "event" and not step.has("condition")
	if op.is_empty() or op.hidden or not op.registered or (context.power and not _maker.is_power_query_op(name)) or (not context.power and op.power_only) or (spec.get("event_root_only", false) and not event_root):
		_report("operation_scope", path + ["func_name"], "当前位置已登记的公开操作", name, "按宿主与位置重新查询操作")
		return "Variant"
	if not step.get("parameters", []) is Array:
		_report("invalid_parameters", path + ["parameters"], "Array", typeof(step.parameters), "按顺序提供参数数组")
		return "Variant"
	var args:Array = step.get("parameters", [])
	var local := scope
	var guard := -1
	if step.has("condition"):
		_value(step.condition, path + ["condition"], scope, context)
		local = scope.duplicate(true)
		if step.condition is Dictionary and _index(step.condition.get("self_var")):
			guard = int(step.condition.self_var)
			for slot in local.values():
				if slot.get("guard") == guard: slot.maybe = false
	var types := _arguments(op, spec, args, path + ["parameters"], local, context, fill)
	var result := _maker.result_of(name)
	if spec.has("result_from"): result = types.get(spec.result_from, result)
	var index = step.get("var_index", -1)
	if not _index(index) and not ((index is int or index is float) and index == -1):
		_report("invalid_result", path + ["var_index"], "非负整数或 -1", index, "使用有效结果编号")
	elif index >= 0:
		if not _maker.has_result(name):
			_report("no_result", path + ["var_index"], "有返回值的操作", name, "删除结果写入并改用查询操作")
		else:
			_invalidate_guard(local, int(index))
			local[int(index)] = {"type":result, "maybe":false, "writer":path}
	if step.has("condition"): _merge_possible(scope, local, guard if guard != index else -1)
	return result

func _arguments(op:Dictionary, spec:Dictionary, args:Array, path:Array, scope:Dictionary, context:Dictionary, fill:int) -> Dictionary:
	var name:String = op.func_name
	var types := {}
	var injection := -1
	for i in op.params.size():
		var param:Dictionary = op.params[i]
		if i >= args.size() and param.required and not _maker.ops.is_internal_param(param) and i != fill:
			_report("missing_argument", path + [i], param.name, "省略", "补齐必填参数")
		if param.name == spec.get("fill"):
			var value = args[i] if i < args.size() else param.default
			if _index(value): injection = int(value)
			else: _report("dynamic_fill", path + [i], "注入位置", value, "在对局验证注入位置", "unknown")
	var deferred:Array = AllOperations.TABLE.get(name, {}).get("deferred", [])
	var independent:bool = spec.get("independent_results", false)
	var inner := {} if independent else scope.duplicate(true)
	var delayed := context.merged({"choices":0}, true) if independent else context
	for i in args.size():
		var at := path + [i]
		var arg = args[i]
		var param:Dictionary = op.params[i] if i < op.params.size() else {}
		if param.is_empty() and not op.get("variadic", false):
			_report("extra_argument", at, op.params.size(), args.size(), "按当前签名删除多余参数")
			continue
		var kind := _maker.param_kind(name, param.get("name", ""))
		if JsonMakerEffectValidator.missing_slot(op, i, arg, fill) and not _maker.ops.is_internal_param(param):
			_report("empty_slot", at, param.name, null, "填写必填槽或指定循环注入")
		var got:String
		if arg is Dictionary and arg.size() == 1 and (arg.has("self_var") or arg.has("number_index") or arg.has("option_quantity_index")):
			got = _value(arg, at, scope, context)
		elif i in _scripts.get(name, []):
			if not arg is Array and not (arg is Dictionary and arg.has("func_name")):
				_report("invalid_script", at, "操作或操作列表", arg, "填写延迟执行的步骤")
				continue
			_script(arg, at, inner, delayed, injection)
			got = type_string(typeof(arg))
		elif i in _options.get(name, []) and arg is Array:
			_choices(arg, at, inner, context)
			continue
		elif kind == "effect_data" and arg is Dictionary:
			_effect(arg, "", at)
			continue
		elif kind == "card_data" and arg is Dictionary:
			_object(arg, _maker.schema.infer_card_kind_from_data(arg), at)
			continue
		elif i in deferred and not (arg is Dictionary and arg.has("func_name")):
			if arg is Array or arg is Dictionary:
				_report("deferred_value", at, "执行时的变量环境", "延迟构造", "核验实际调用时的参数与引用", "unknown")
			got = type_string(typeof(arg))
		else: got = _value(arg, at, scope, context)
		if param.is_empty() or arg == null: continue
		if param.name == spec.get("loop_condition") and arg and not (arg is Dictionary and arg.has("func_name")):
			_report("loop_risk", at, "逐轮重新求值", arg, "使用条件查询并核实循环上限", "warning")
		types[param.name] = got
		var want := _maker.param_accept(name, param.name, param.type)
		if got in ["", "Variant", "Nil"] and want not in ["", "Variant", "Nil"]:
			_report("dynamic_type", at, want, got, "核验运行时产生的值", "unknown")
		elif not _maker.type_fits(want, got):
			_report("argument_type", at, want, got, "为参数 %s 提供匹配值" % param.name)
	if not independent: _merge_possible(scope, inner)
	return types

func _index(value) -> bool:
	return (value is int or (value is float and is_finite(value) and value == floor(value))) and value >= 0

func _value(value, path:Array, scope:Dictionary, context:Dictionary) -> String:
	if value is Dictionary:
		if value.has("func_name"): return _step(value, path, scope, context, -1, false)
		if value.size() == 1 and value.has("self_var"):
			var index = value.self_var
			if not _index(index) or not scope.has(int(index)):
				_report("undefined_variable", path + ["self_var"], "同一作用域先前写入的结果", index, "先写入再引用")
				return "Variant"
			var slot:Dictionary = scope[int(index)]
			if slot.maybe:
				_report("conditional_variable", path + ["self_var"], "所有分支都有值", index, "在条件或循环前初始化结果", "warning")
			return slot.type
		for key in ["number_index", "option_quantity_index"]:
			if value.size() != 1 or not value.has(key): continue
			var size:int = context.numbers if key == "number_index" else context.choices
			if not _index(value[key]) or value[key] >= size:
				_report(key, path + [key], "0 ≤ 下标 < %d" % size, value[key], "核对当前效果的数字或选项")
			return "BaseNumber" if key == "number_index" else "int"
		for key in value: _value(value[key], path + [key], scope, context)
	elif value is Array:
		for i in value.size(): _value(value[i], path + [i], scope, context)
	if value is float and is_finite(value) and value == floor(value): return "int"
	return type_string(typeof(value))
