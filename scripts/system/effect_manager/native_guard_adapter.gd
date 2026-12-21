extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")
const Types = preload("res://scripts/system/effect_manager/types.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func _native_guard_adapter(frame:Dictionary) -> StringName:
	var f:BaseFunc = frame.get("function")
	if f == null or f._instance == null or frame.get("stage") not in ["call", "native_pending"]: return &""
	var captured = frame.get("callable", Callable()).get_object()
	if not captured is BaseFunc.RuntimeCallable: return &""
	if captured.callback.get_object() != f._instance or LoadHelper.registered_callable_script(captured.callback) != f._instance.get_script(): return &""
	if f._instance.get_script() == preload("res://scripts/system/operations/EditMagic.gd"):
		return &"magic_after"
	if f._instance.get_script() == preload("res://scripts/system/operations/AddEventFromDeck.gd"):
		if frame.has("loop") and frame.get("loop_owner") == rt.mod_execution_origin._loop_frame_owner(frame): return &"event_entered"
	if f._instance.get_script() == preload("res://scripts/system/operations/QueueOptionalEffectForPlayers.gd"):
		if frame.has("queue_origin") and frame.has("loop") and frame.get("loop_owner") == rt.mod_execution_origin._loop_frame_owner(frame): return &"queue_registration"
	return &""

func _native_guard_stack_is_resumable() -> bool:
	if rt.active_runs.size() < 2: return false
	# 每个父 run 必须有自己的真实原生函数帧；不能拿一个父游标替所有祖先背书。
	for index in range(rt.active_runs.size() - 1):
		var represented:bool = false
		for frame in rt.function_frames:
			if is_same(frame.get("effect"), rt.active_runs[index].run.effect) and _native_guard_adapter(frame) != &"":
				represented = true
				break
		if not represented: return false
	return true

func _set_native_guard_outcome(frame:Dictionary, status:String, reason:String = "") -> void:
	var identity:RefCounted = null
	if status == "PENDING":
		var previous:Dictionary = frame.get("control", {})
		if previous.get("status") == "PENDING": identity = previous.get("continuation")
		if identity == null: identity = RefCounted.new()
	frame["control"] = {"status":status, "original_context":frame.context, "reason":reason,
		"continuation":identity}

func _retain_native_guard_tail(frame:Dictionary, scope) -> void:
	var adapter:StringName = _native_guard_adapter(frame)
	if adapter not in [&"event_entered", &"queue_registration"] or frame.has("native_tail"): return
	# 原事件循环自己的检查点可能直接退栈，尚未走到 operation 的 defer。
	# 每次重挂都生成独立票据，不复用已经消费的票。
	var origin:Dictionary = frame.queue_origin if adapter == &"queue_registration" else rt.mod_execution_origin._capture_wait_origin(frame.effect, frame.context)
	if origin.is_empty():
		_set_native_guard_outcome(frame, "REJECTED", "stale_tail_source")
		return
	var callback:Callable = Callable(frame.function._instance, "_resume_queue") if adapter == &"queue_registration" else Callable(AddEventFromDeck, "_resume_add")
	var registration := Types.GuardContinuation.new(callback.bind(frame.loop), origin)
	if not MatchJournal.audit_event("tail_registered", {"ticket_id":registration.ticket_id,"root_id":scope.transaction_id if scope != null else 0}):
		rt.mod_guard_transactions._guard_audit_failed(frame.effect)
	rt.guard_continuations.append(registration)
	if scope != null: rt.continuation_transactions[registration] = scope
	frame["native_tail"] = registration

func _resume_native_guard_frame(frame:Dictionary) -> Variant:
	var control:Dictionary = frame.get("control", {})
	if control.get("status") != "PENDING" or control.get("continuation") == null:
		_set_native_guard_outcome(frame, "REJECTED", "consumed_continuation")
		return null
	# 先消费当前 identity；状态仍待续，实际子工作与尾部完成后才标 COMPLETED。
	control["continuation"] = null
	var child:Dictionary = frame.get("child_run", {})
	if not child.is_empty():
		rt.mod_effect_activation._continue_run(child)
		if not rt.mod_execution_origin._accept_run_source(child):
			_set_native_guard_outcome(frame, "REJECTED", "stale_child_source")
			return null
		if rt.runtime_guard.paused:
			_set_native_guard_outcome(frame, "PENDING", rt.runtime_guard.reason)
			return null
		frame.erase("child_run")
		# 原同步派发未 drain 的同批监听必须先完成，不能让原生尾部抢先。
		var was_running:bool = rt.pub["is_running"]
		rt.mod_pipeline_runner.run_pipeline(true)
		rt.pub["is_running"] = was_running
		if rt.runtime_guard.paused:
			_set_native_guard_outcome(frame, "PENDING", rt.runtime_guard.reason)
			return null
	var registration:Types.GuardContinuation = frame.get("native_tail")
	if registration != null:
		if not rt.mod_execution_origin._wait_origin_is_current(registration.origin):
			_set_native_guard_outcome(frame, "REJECTED", "stale_tail_source")
			return null
		var scope = rt.continuation_transactions.get(registration)
		# 初次审计故障可能同时挡住 tail_registered；重试同票幂等审计，不能跳过登记。
		if _native_guard_adapter(frame) == &"queue_registration":
			if not rt.mod_effect_registry._queue_registration_is_current(frame) or not is_same(scope, frame.queue_scope):
				_set_native_guard_outcome(frame, "REJECTED", "stale_queue_owner")
				return null
			if not MatchJournal.audit_event("tail_registered", {"ticket_id":registration.ticket_id,"root_id":scope.transaction_id}):
				rt.mod_guard_transactions._guard_audit_failed(rt.mod_guard_transactions.runtime_guard_effect())
				_set_native_guard_outcome(frame, "PENDING", "audit_write_failed")
				return null
		if not MatchJournal.consume_tail(registration.ticket_id, scope.transaction_id if scope != null else 0):
			rt.mod_guard_transactions._guard_audit_failed(rt.mod_guard_transactions.runtime_guard_effect())
			_set_native_guard_outcome(frame, "PENDING", "audit_write_failed")
			return null
		rt.guard_continuations.erase(registration)
		rt.continuation_transactions.erase(registration)
		frame.erase("native_tail")
		var previous_scope = rt.transaction_scope
		var was_running:bool = rt.pub["is_running"]
		rt.transaction_scope = scope
		# 重建原派发阶段；恢复器的 running=true 不能把同步子监听悄悄改成延后队列。
		rt.pub["is_running"] = frame.get("native_running", false)
		var tail_result = registration.continuation.call()
		if _native_guard_adapter(frame) == &"queue_registration": frame["result"] = tail_result
		if not rt.mod_execution_origin._accept_function_source(frame.function, frame.effect, frame.context):
			_set_native_guard_outcome(frame, "REJECTED", "stale_tail_source")
			return null
		rt.pub["is_running"] = was_running
		rt.transaction_scope = previous_scope
		if rt.runtime_guard.paused:
			_set_native_guard_outcome(frame, "PENDING", rt.runtime_guard.reason)
			_retain_native_guard_tail(frame, scope)
			return null
	if _native_guard_adapter(frame) in [&"event_entered", &"queue_registration"]:
		if not frame.loop.get("completed", false):
			_set_native_guard_outcome(frame, "REJECTED", "incomplete_native_tail")
			return null
		return frame.loop.placed if _native_guard_adapter(frame) == &"event_entered" else frame.loop.queued
	# EditMagic 已从 AFTER 派发返回，原业务 null/false 保留，绝不再 set/扣款/记事实。
	return frame.get("result")
