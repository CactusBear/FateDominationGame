class_name EffectDescriptorCheck
extends RefCounted

#效果声明的可执行性诊断：只读、只回答“哪里加载不了”，不判定、不拒绝、不建对象、不推消息。
#从 LoadHelper 按功能拆出；对 LoadHelper 只依赖 registered_script（查操作白名单）与 validate_source_context（核对来源）。

#读卡问题的共享描述层：只说明“哪里加载不了”，不做判定、不拒绝、不建对象、不推消息。
#判定仍是 _func_list_supported / _options_supported / registered_script 这一套，这里只按同一批谓词重跑定位。
const INTERNAL_PROBLEM_PREFIX := "程序内部错误，不是你的数据有问题："

static func describe_effects_problem(effects:Variant, source_context:Variant = null, from = null) -> Dictionary:
	var found:Dictionary = _first_unsupported_effect(effects, "effects", {"effect":"", "option":""})
	if not found.is_empty():
		found["ok"] = false
		return found
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok:
		return internal_problem("本次加载的会话来源已失效（%s）" % str(source.reason))
	if source.context != null:
		if not BaseFunc._value_source_valid(effects, source.context, []) or not BaseFunc._value_source_valid(from, source.context, []):
			return internal_problem("效果或参数里含不属于本局的来源")
	return {"ok": true}


static func internal_problem(detail:String) -> Dictionary:
	return {"ok":false, "effect":"", "option":"", "operation":"", "path":"", "reason":INTERNAL_PROBLEM_PREFIX + detail}


#内部错误既进卡牌问题列表、又要在日志里留一条：push_error 只在 report_internal_problem 里做，
#其余入口一律经它报同一条文案，保证每个内部错误恰好报一次（重复或遗漏都算错）。
static func report_internal_problem(detail:String) -> Dictionary:
	push_error(INTERNAL_PROBLEM_PREFIX + detail)
	return internal_problem(detail)


#把描述结果补上卡名与“是否挡开局”，得到统一的问题条目；大厅报告、选人界面与对局内提示共用同一结构。
static func card_problem(card_name:String, detail:Dictionary, blocking:bool = false) -> Dictionary:
	return {
		"card":card_name,
		"effect":str(detail.get("effect", "")),
		"option":str(detail.get("option", "")),
		"operation":str(detail.get("operation", "")),
		"path":str(detail.get("path", "")),
		"reason":str(detail.get("reason", "")),
		"blocking":blocking
	}


#问题条目的玩家可读文案；共享层只产文本，不回答推给谁、也不决定在哪显示。
static func problem_text(problem:Dictionary) -> String:
	var parts:Array = []
	if str(problem.get("card", "")) != "":
		parts.append("卡牌「%s」" % str(problem.card))
	if str(problem.get("effect", "")) != "":
		parts.append("效果「%s」" % str(problem.effect))
	if str(problem.get("option", "")) != "":
		parts.append("选项「%s」" % str(problem.option))
	if str(problem.get("operation", "")) != "":
		parts.append("操作「%s」" % str(problem.operation))
	return "的".join(parts) + "：" + str(problem.get("reason", ""))


static func _first_unsupported_effect(effects:Variant, path:String, ctx:Dictionary) -> Dictionary:
	if not effects is Array:
		return _problem_detail(ctx, "", path, "效果列表必须是数组")
	for index in range(effects.size()):
		var descriptor = effects[index]
		var here := "%s[%d]" % [path, index]
		if not descriptor is Dictionary:
			return _problem_detail(ctx, "", here, "效果声明格式不正确")
		var child:Dictionary = ctx.duplicate()
		var shown := str(descriptor.get("shown_effect_name", ""))
		child["effect"] = shown if shown != "" else str(descriptor.get("effect_name", ""))
		for key in descriptor:
			var child_path := here + "." + str(key)
			var hit:Dictionary
			if str(key) == "funcs":
				hit = _scan_funcs(descriptor[key], child_path, child)
			elif str(key) == "options":
				hit = _scan_options(descriptor[key], child_path, child)
			elif key is String and key == "power_query":
				hit = _scan_power_query(descriptor[key], child_path, child)
			else:
				hit = _scan_value(descriptor[key], child_path, child)
			if not hit.is_empty():
				return hit
	return {}


static func _scan_funcs(funcs:Variant, path:String, ctx:Dictionary) -> Dictionary:
	if not funcs is Array:
		return _problem_detail(ctx, "", path, "操作列表必须是数组")
	for index in range(funcs.size()):
		var descriptor = funcs[index]
		var here := "%s[%d]" % [path, index]
		if not descriptor is Dictionary:
			return _problem_detail(ctx, "", here, "操作声明格式不正确")
		if not descriptor.has("func_name"):
			return _problem_detail(ctx, "", here, "操作声明缺少 func_name")
		var key = descriptor["func_name"]
		if not key is String:
			return _problem_detail(ctx, "", here, "操作名必须是字符串")
		if LoadHelper.registered_script(key) == null or not BaseFunc.interpreter_entry_status(key).get("ok", false):
			return _problem_detail(ctx, str(key), here, _unsupported_operation_reason(str(key)))
		if not descriptor.get("parameters", []) is Array:
			return _problem_detail(ctx, str(key), here, "parameters 必须是数组")
		var hit:Dictionary = _scan_value(descriptor.get("parameters", []), here + ".parameters", ctx)
		if not hit.is_empty():
			return hit
	return {}


static func _scan_options(options:Variant, path:String, ctx:Dictionary) -> Dictionary:
	if not options is Array:
		return _problem_detail(ctx, "", path, "选项列表必须是数组")
	for index in range(options.size()):
		var option = options[index]
		var here := "%s[%d]" % [path, index]
		if not option is Dictionary:
			return _problem_detail(ctx, "", here, "选项声明格式不正确")
		var child:Dictionary = ctx.duplicate()
		child["option"] = str(option.get("shown_option_name", ""))
		var requirements = option.get("activation_requirements", [])
		if not requirements is Array:
			return _problem_detail(child, "", here, "activation_requirements 必须是数组")
		for key in option:
			var child_path := here + "." + str(key)
			var hit:Dictionary
			if str(key) == "funcs":
				hit = _scan_funcs(option[key], child_path, child)
			elif str(key) == "activation_requirements":
				hit = _scan_requirements(option[key], child_path, child)
			elif key is String and key == "power_query":
				hit = _scan_power_query(option[key], child_path, child)
			else:
				hit = _scan_value(option[key], child_path, child)
			if not hit.is_empty():
				return hit
	return {}


static func _scan_requirements(requirements:Array, path:String, ctx:Dictionary) -> Dictionary:
	for index in range(requirements.size()):
		var requirement = requirements[index]
		var here := "%s[%d]" % [path, index]
		if not requirement is Dictionary:
			return _problem_detail(ctx, "", here, "发动条件声明格式不正确")
		for key in requirement:
			var hit:Dictionary = _scan_funcs(requirement[key], here + "." + str(key), ctx) if str(key) == "funcs" else _scan_value(requirement[key], here + "." + str(key), ctx)
			if not hit.is_empty():
				return hit
	return {}


static func _scan_value(value, path:String, ctx:Dictionary) -> Dictionary:
	if value is Array:
		for index in range(value.size()):
			var hit:Dictionary = _scan_value(value[index], "%s[%d]" % [path, index], ctx)
			if not hit.is_empty():
				return hit
		return {}
	if not value is Dictionary:
		return {}
	if value.has("sub_func"):
		return _problem_detail(ctx, "", path, "不支持 sub_func")
	if value.has("power_query"):
		var power_hit:Dictionary = _scan_power_query(value["power_query"], path + ".power_query", ctx)
		if not power_hit.is_empty():
			return power_hit
	if value.has("func_name"):
		var key = value["func_name"]
		if not key is String:
			return _problem_detail(ctx, "", path, "操作名必须是字符串")
		if LoadHelper.registered_script(key) == null or not BaseFunc.interpreter_entry_status(key).get("ok", false):
			return _problem_detail(ctx, str(key), path, _unsupported_operation_reason(str(key)))
	for key in value:
		if str(key) == "power_query" or str(key) == "func_name" or str(key) == "sub_func":
			continue
		var hit:Dictionary = _scan_value(value[key], path + "." + str(key), ctx)
		if not hit.is_empty():
			return hit
	return {}


#power_query 是另一只读解释器的子树，合法性只看 BoardPowerQuery（与 room_data_validator 的 query_scope 同口径）。
static func _scan_power_query(value, path:String, ctx:Dictionary) -> Dictionary:
	if value is Array:
		for index in range(value.size()):
			var hit:Dictionary = _scan_power_query(value[index], "%s[%d]" % [path, index], ctx)
			if not hit.is_empty():
				return hit
		return {}
	if not value is Dictionary:
		return {}
	if value.has("func_name"):
		var key = value["func_name"]
		if not key is String or not BoardPowerQuery.supports_descriptor(key):
			return _problem_detail(ctx, str(key), path, "威力计算里的这个操作不认识")
	for key in value:
		if key is String and key == "func_name":
			continue
		var hit:Dictionary = _scan_power_query(value[key], path + "." + str(key), ctx)
		if not hit.is_empty():
			return hit
	return {}


static func _unsupported_operation_reason(key:String) -> String:
	if BoardPowerQuery.supports_descriptor(key):
		return "威力类操作只能写在 power_query（威力计算）里"
	return "游戏不认识这个操作"


static func _problem_detail(ctx:Dictionary, operation:String, path:String, reason:String) -> Dictionary:
	return {
		"effect":str(ctx.get("effect", "")),
		"option":str(ctx.get("option", "")),
		"operation":operation,
		"path":path,
		"reason":reason
	}


#运行期描述符合法性：判断一棵效果/操作/参数树能不能交给本解释器执行（true=可执行）。
#与上面的 _scan_* 是同一套判据的两种用途：这里只回答能不能，_scan_* 回答哪里不能；两份判据暂未合并。
static func runtime_supported(value, visited:Array) -> bool:
	if value is Callable:
		return BaseFunc._callable_capability_valid(value, visited)
	if value is BaseFunc:
		return value.execution_capability_status().get("ok", false)
	if value is Array or value is Dictionary:
		for seen in visited:
			if is_same(seen, value):
				return true
		visited.append(value)
	if value is Array:
		for item in value:
			if not runtime_supported(item, visited):
				return false
	elif value is Dictionary:
		if value.has("sub_func"):
			return false
		#power_query 是 BoardPowerQuery 的只读子树：威力类操作只在它自己的作用域里合法。
		#整棵子树交给 supports_descriptor，不能让本解释器把 power_contribution 当未登记 func_name。
		if value.has("power_query") and not _power_query_supported(value["power_query"], visited):
			return false
		if value.has("func_name"):
			var key = value["func_name"]
			if LoadHelper.registered_script(key) == null or not BaseFunc.interpreter_entry_status(key).get("ok", false):
				return false
		for key in value:
			if key is String and key == "power_query":
				continue
			if key is Callable or not runtime_supported(key, visited) or not runtime_supported(value[key], visited):
				return false
	return true


static func _power_query_supported(value, visited:Array) -> bool:
	if value is Array or value is Dictionary:
		for seen in visited:
			if is_same(seen, value):
				return true
		visited.append(value)
	if value is Array:
		for item in value:
			if not _power_query_supported(item, visited):
				return false
		return true
	if value is Dictionary:
		if value.has("func_name"):
			var key = value["func_name"]
			if not key is String or not BoardPowerQuery.supports_descriptor(key):
				return false
		for key in value:
			if key is String and key == "func_name":
				continue
			if not _power_query_supported(value[key], visited):
				return false
		return true
	return true
