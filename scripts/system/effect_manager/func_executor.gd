extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")
const ParameterResolver = preload("res://scripts/system/parameter_resolver.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func start_effect():
	TimePointChecker.consume_transient_time_points()

func end_effect():
	TimePointChecker.time_point_check()

func resolve_placeholder(para, effect:BaseEffect, context:SessionContext = null) -> Array:
	context = rt.mod_execution_origin._captured_function_context(context)
	var status:Dictionary = rt.mod_execution_origin._effect_execution_status(effect, context)
	if not status.ok:
		rt.mod_execution_origin._reject_execution_source(context, status.reason)
		return [false, null]
	if !(para is Dictionary):
		return [true, para]

	if para.has("number_index"):
		var i = para["number_index"] as int
		if i < 0 or i >= effect._using_numbers.size():
			return [false, null]
		return [true, effect._using_numbers[i]]

	if para.has("option_quantity_index"):
		var oi = para["option_quantity_index"] as int
		if oi < 0 or oi >= effect._options.size():
			return [false, null]
		if not effect.has_option_quantity(oi):
			return [false, null]
		return [true, effect.get_option_quantity(oi)]

	if para.has("self_var"):
		var i = para["self_var"] as int
		if i < 0 or i >= effect._self_vars.size():
			return [false, null]
		return [true, effect._self_vars[i]]

	return [true, para]

func check_condition(_func:BaseFunc, effect:BaseEffect, context:SessionContext = null) -> bool:
	context = rt.mod_execution_origin._captured_function_context(context)
	if not rt.mod_execution_origin._accept_function_source(_func, effect, context): return false
	if _func._condition == null:
		return true
	var resolved = resolve_placeholder(_func._condition, effect, context)
	if !resolved[0]:
		return false
	var value = resolved[1]
	#跳过的生产者可能留下已解析的空槽；它不是无条件声明，也不能传给 bool 构造器。
	if value == null:
		return false
	if value is BaseNumber:
		return value.number != 0
	return bool(value)

func run_base_func(f:BaseFunc, effect:BaseEffect, context:SessionContext = null) -> Array:
	context = rt.mod_execution_origin._captured_function_context(context)
	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
	var frame := {"function": f, "effect": effect, "context":context, "stage": "condition", "parameters": []}
	var depth := rt.function_frames.size()
	if depth < rt.resume_frames.size() and rt.resume_frames[depth] != null:
		var saved:Dictionary = rt.resume_frames[depth]
		if not rt.mod_execution_origin._accept_function_source(saved.get("function"), saved.get("effect"), saved.get("context")): return [false, null]
		if not is_same(saved.get("effect"), effect) or not is_same(saved.get("function"), f):
			rt.mod_execution_origin._reject_execution_source(context, &"stale_session")
			return [false, null]
		frame = saved
		rt.resume_frames[depth] = null
		frame["resuming"] = true
		f = frame.function
	rt.function_frames.append(frame)
	var outcome: Array = _run_base_func(f, effect, frame)
	rt.function_frames.pop_back()
	return outcome

func _run_base_func(f:BaseFunc, effect:BaseEffect, frame:Dictionary) -> Array:
	var context:SessionContext = frame.get("context")
	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
	if frame.get("resuming", false):
		return _invoke_function_frame(f, effect, frame)
	var raw_params:Array = f._parameters.duplicate()
	#没真正调用的失败也留一条记录，否则分不清"JSON 没执行"与"条件没满足"。
	#先落记录再立刻结束，call_id 才连续、父子关系也不断
	if rt.mod_time_point_dispatch.is_func_countered(effect, f):
		GameLog.end_func_call(GameLog.begin_func_call(effect, f._name, raw_params, []), null, "countered")
		return [false, null]
	if !check_condition(f, effect, context):
		if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
		GameLog.end_func_call(GameLog.begin_func_call(effect, f._name, raw_params, []), null, "condition_false")
		return [false, null]

	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
	var callable:Callable = f.runtime_callable(effect, context)
	#延迟绑定的方法调用，目标对象此刻才从变量表里取出
	if f._self_var_index != -1:
		if f._self_var_index >= effect._self_vars.size():
			GameLog.end_func_call(GameLog.begin_func_call(effect, f._name, raw_params, []), null, "invalid_target")
			return [false, null]
		var target = effect._self_vars[f._self_var_index]
		if target == null or !target.has_method(f._method_name):
			GameLog.end_func_call(GameLog.begin_func_call(effect, f._name, raw_params, []), null, "invalid_target")
			return [false, null]
		callable = Callable(target, f._method_name)
	if !callable.is_valid():
		GameLog.end_func_call(GameLog.begin_func_call(effect, f._name, raw_params, []), null, "invalid_callable")
		return [false, null]

	var paras = f._parameters.duplicate()
	frame.stage = "parameters"
	var paras_ready:bool = true
	var lookup := resolve_placeholder.bind(effect, context)
	for i in paras.size():
		var resolved := ParameterResolver.resolve(paras[i], f._name, i, lookup)
		if !resolved[0]:
			paras_ready = false
			break
		paras[i] = resolved[1]
	#参数解析不出来就跳过这个func，但效果里后续的func照常处理
	if !paras_ready:
		if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
		GameLog.end_func_call(GameLog.begin_func_call(effect, f._name, raw_params, []), null, "invalid_parameter")
		return [false, null]

	#先落记录再调用：嵌套进来的 func 才会排在本条之后、parent 指向本条
	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
	var call_id:int = GameLog.begin_func_call(effect, f._name, raw_params, paras)
	frame.parameters = paras
	frame["callable"] = callable
	frame["call_id"] = call_id
	frame.stage = "call"
	return _invoke_function_frame(f, effect, frame)

func _invoke_function_frame(f:BaseFunc, effect:BaseEffect, frame:Dictionary) -> Array:
	var context:SessionContext = frame.get("context")
	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
	if frame.get("resuming", false):
		frame.call_id = GameLog.begin_func_call(effect, f._name, f._parameters, frame.parameters)
	var result
	if frame.get("stage") == "native_pending":
		result = rt.mod_native_guard_adapter._resume_native_guard_frame(frame)
	else:
		if rt.mod_native_guard_adapter._native_guard_adapter(frame) != &"": frame["native_running"] = rt.pub["is_running"]
		result = frame.callable.callv(frame.parameters)
		if rt.runtime_guard.paused and rt.mod_native_guard_adapter._native_guard_adapter(frame) != &"":
			frame["result"] = result
			frame.stage = "native_pending"
			rt.mod_native_guard_adapter._set_native_guard_outcome(frame, "PENDING", rt.runtime_guard.reason)
			rt.mod_native_guard_adapter._retain_native_guard_tail(frame, rt.transaction_scope)
	if rt.runtime_guard.paused and rt.mod_native_guard_adapter._native_guard_adapter(frame) == &"queue_registration":
		rt.guard_frames = rt.function_frames.duplicate()
	# 同步 BEFORE/方法回调返回后，先原源复验，再碰结果、自变量或日志。
	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return [false, null]
	if frame.get("control", {}).get("status") == "REJECTED":
		rt.mod_execution_origin._reject_execution_source(context, StringName(frame.control.reason))
		return [false, null]
	if rt.runtime_guard.paused:
		GameLog.end_func_call(frame.call_id, null, "runtime_paused")
		return [false, null]
	if rt.mod_execution_origin.loop_choice_pending():
		GameLog.end_func_call(frame.call_id, null, "choice_paused")
		return [false, null]
	if frame.has("control"): rt.mod_native_guard_adapter._set_native_guard_outcome(frame, "COMPLETED")
	frame.stage = "result"
	frame["result"] = result
	if f._var_index != -1:
		while effect._self_vars.size() <= f._var_index:
			effect._self_vars.append(null)
		effect._self_vars[f._var_index] = result
		ReplayChanges.track_container(effect._self_vars)
	GameLog.end_func_call(frame.call_id, result, "executed")
	return [true, result]

func run_func_descriptor(desc, effect:BaseEffect, context:SessionContext = null) -> Array:
	# 二参只供已有循环继承已验帧；无帧直接入口缺 context 必拒绝。
	context = rt.mod_execution_origin._captured_function_context(context)
	var status:Dictionary = rt.mod_execution_origin._effect_execution_status(effect, context)
	if not status.ok:
		rt.mod_execution_origin._reject_execution_source(context, status.reason)
		return [false, null]
	if desc is BaseFunc:
		return run_base_func(desc, effect, context)
	if not desc is Dictionary: return [false, null]
	var depth:int = rt.function_frames.size()
	if depth < rt.resume_frames.size() and rt.resume_frames[depth] != null:
		var saved:Dictionary = rt.resume_frames[depth]
		if not _matches_resuming_descriptor(desc, effect, context, saved):
			rt.mod_execution_origin._reject_execution_source(context, &"stale_session")
			return [false, null]
		return run_base_func(saved.function, effect, context)
	# 可信工厂独占构造/能力审查/绑定；消费口不 new 无来源函数，不取 current。
	var funcs:Array = LoadHelper.load_funcs([desc], effect, context)
	status = rt.mod_execution_origin._effect_execution_status(effect, context)
	if not status.ok:
		rt.mod_execution_origin._reject_execution_source(context, status.reason)
		return [false, null]
	if funcs.size() != 1: return [false, null]
	return run_base_func(funcs[0], effect, context)

func _matches_resuming_descriptor(desc:Dictionary, effect:BaseEffect, context:SessionContext, saved:Dictionary) -> bool:
	if rt.function_frames.is_empty(): return false
	var parent:Dictionary = rt.function_frames.back()
	if not parent.get("resuming", false) or not parent.has("loop") or not is_same(parent.get("loop_owner"), rt.mod_execution_origin._loop_frame_owner(parent)): return false
	if not is_same(parent.get("effect"), effect) or not is_same(parent.get("context"), context): return false
	if not is_same(saved.get("effect"), effect) or not is_same(saved.get("context"), context): return false
	var f:BaseFunc = saved.get("function")
	if not rt.mod_execution_origin._accept_function_source(f, effect, context): return false
	if not LoadHelper._func_list_supported([desc]) or not BaseFunc._value_source_valid([desc], effect.runtime_context(), []): return false
	var slot = desc.get("var_index", -1)
	if typeof(slot) not in [TYPE_INT, TYPE_FLOAT, TYPE_BOOL] or not is_finite(float(slot)) or int(slot) != f._var_index: return false
	if str(desc.get("func_name")) != f._name or not is_same(desc.get("condition"), f._condition): return false
	var parameters:Array = desc.get("parameters", [])
	if parameters.size() != f._parameters.size(): return false
	# Foreach 只复制外层参数数组；对象、容器和占位符仍须是原引用，数值按原值。
	for index in parameters.size():
		if not is_same(parameters[index], f._parameters[index]): return false
	return true
