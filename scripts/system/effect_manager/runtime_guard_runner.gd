extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")
const Types = preload("res://scripts/system/effect_manager/types.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func configure_runtime_guard(config:Dictionary) -> bool:
	if rt.runtime_guard.paused or not rt.active_runs.is_empty():
		return false
	return rt.runtime_guard.configure(config)

func runtime_guard_status() -> Dictionary:
	var status:Dictionary = rt.runtime_guard.status()
	# 旧循环用 paused 作为立即退栈信号；不把来源拒绝写入可恢复预算状态。
	# A1-17 可消费 source_rejected，不能把它送到 resume 当一次合法暂停。
	if not rt.function_frames.is_empty():
		var frame:Dictionary = rt.function_frames.back()
		var source:Dictionary = rt.mod_execution_origin._function_origin_status(frame.get("function"), frame.get("effect"), frame.get("context"))
		if frame.get("source_rejected", false) or not source.ok:
			status["paused"] = true
			status["source_rejected"] = true
			status["reason"] = frame.get("source_reason", source.reason)
	return status

func defer_until_runtime_guard_complete(continuation:Callable, context:SessionContext = null) -> bool:
	context = rt.mod_execution_origin._captured_function_context(context)
	if not SessionGeneration.validate_context(context).ok: return false
	var root:BaseEffect = rt.guard_run.get("effect")
	var origin:Dictionary = rt.guard_run.get("wait_origin", {})
	if not rt.mod_execution_origin._effect_execution_status(root, context).ok or not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	if not rt.runtime_guard.paused or not continuation.is_valid():
		return false
	# Refill 的旧主体/牌区尾部必须在票据和审计登记之前拒绝。
	if continuation.get_object() == preload("res://scripts/system/operations/RefillHand.gd") and continuation.get_method() == &"_resume_refill":
		if continuation.get_bound_arguments_count() != 1 or continuation.get_unbound_arguments_count() != 0:
			return false
		var arguments:Array = continuation.get_bound_arguments()
		if not arguments[0] is Dictionary: return false
		var state:Dictionary = arguments[0]
		if not state.get("player") is int or not state.get("data") is Dictionary: return false
		if not state.get("hand") is Array or not state.get("deck") is Array or not state.get("discard") is Array: return false
		if not state.get("completed") is bool: return false
		if not RefillHand.continuation_is_current(state): return false
	var native_frame:Dictionary = {}
	if not rt.function_frames.is_empty():
		var frame:Dictionary = rt.function_frames.back()
		if rt.mod_native_guard_adapter._native_guard_adapter(frame) == &"event_entered" and continuation.get_object() == preload("res://scripts/system/operations/AddEventFromDeck.gd") and continuation.get_method() == &"_resume_add":
			var args:Array = continuation.get_bound_arguments()
			if args.size() == 1 and is_same(args[0], frame.get("loop")):
				native_frame = frame
				# 尾部属于原生父，不属于可在结算后注销的当前子监听。
				origin = rt.mod_execution_origin._capture_wait_origin(frame.effect, frame.context)
				if origin.is_empty(): return false
	var registration := Types.GuardContinuation.new(continuation, origin)
	if not MatchJournal.audit_event("tail_registered", {"ticket_id":registration.ticket_id, "root_id":rt.transaction_scope.transaction_id if rt.transaction_scope != null else 0}):
		# true 只表示调用方不能同步执行尾部，不是审计成功回执。
		# 保留尾部并失败关闭；consume_tail 会拒绝审计故障下的执行。
		rt.mod_guard_transactions._guard_audit_failed(rt.mod_guard_transactions.runtime_guard_effect())
	rt.guard_continuations.append(registration)
	if not native_frame.is_empty(): native_frame["native_tail"] = registration
	if rt.transaction_scope != null:
		rt.continuation_transactions[registration] = rt.transaction_scope
	return true

func _drain_guard_continuations() -> void:
	if rt.draining_guard_continuations or rt.pub["is_running"] or not rt.active_runs.is_empty():
		return
	rt.draining_guard_continuations = true
	while not rt.guard_continuations.is_empty() and not rt.mod_choice_submissions.is_waiting_for_choice():
		var pending:Array = rt.guard_continuations
		rt.guard_continuations = []
		var registration:Types.GuardContinuation = pending.pop_front()
		if not rt.mod_execution_origin._wait_origin_is_current(registration.origin):
			rt.continuation_transactions.erase(registration)
			rt.guard_continuations.append_array(pending)
			continue
		var continuation:Callable = registration.continuation
		if not continuation.is_valid():
			rt.guard_continuations.append(registration)
			rt.guard_continuations.append_array(pending)
			push_error("规则外层续行目标已失效")
			break
		var previous_scope = rt.transaction_scope
		rt.transaction_scope = rt.continuation_transactions.get(registration)
		if not MatchJournal.consume_tail(registration.ticket_id, rt.transaction_scope.transaction_id if rt.transaction_scope != null else 0):
			rt.transaction_scope = previous_scope
			rt.guard_continuations.append(registration)
			rt.guard_continuations.append_array(pending)
			rt.mod_guard_transactions._guard_audit_failed(rt.mod_guard_transactions.runtime_guard_effect())
			break
		rt.continuation_transactions.erase(registration)
		var executing_scope = rt.transaction_scope
		continuation.call()
		if not rt.mod_execution_origin._wait_origin_is_current(registration.origin):
			if rt.transaction_scope == executing_scope: rt.transaction_scope = null
			rt.draining_guard_continuations = false
			return
		if not rt.draining_guard_continuations:
			# 回调已重置会话，旧执行片的其余尾部不可写回新会话。
			break
		rt.transaction_scope = previous_scope
		# 新登记的内层尾部先完成，才轮到原队列的剩余外层动作。
		rt.guard_continuations.append_array(pending)
	rt.draining_guard_continuations = false

func resume_runtime_guard() -> bool:
	# 档案效果层镜像没有外层进度或撤回现场，不能当作可执行暂停。
	if rt.guard_run.get("archive_read_only", false): return false
	if not rt.mod_execution_origin._wait_origin_is_current(rt.guard_run.get("wait_origin", {})): return false
	if rt.guard_run.get("source_rejected", false) or not rt.mod_execution_origin._effect_execution_status(rt.guard_run.get("effect"), rt.guard_run.get("context")).ok: return false
	if not rt.mod_execution_origin._saved_frames_are_current(rt.guard_frames) or not rt.mod_execution_origin._saved_frames_are_current(rt.resume_frames): return false
	if not rt.runtime_guard.paused or rt.guard_run.is_empty():
		return false
	var checkpoint = rt.guard_transactions.get(rt.mod_guard_transactions.runtime_guard_effect())
	if not MatchJournal.audit_error.is_empty() or (checkpoint != null and not checkpoint.audit("resume")):
		return false
	var run:Dictionary = rt.guard_run
	rt.resume_frames = rt.guard_frames
	rt.guard_frames = []
	rt.guard_run = {}
	rt.runtime_guard.begin_slice()
	#恢复仍属于原结算批次；结束时点不能清空本次新排入的真人待答。
	var was_running:bool = rt.pub["is_running"]
	rt.pub["is_running"] = true
	rt.mod_effect_activation._continue_run(run)
	rt.pub["is_running"] = was_running
	if not rt.mod_execution_origin._effect_execution_status(run.get("effect"), run.get("context")).ok: return false
	rt.resume_frames.clear()
	if not rt.runtime_guard.paused and not rt.pub["is_running"]:
		rt.mod_pipeline_runner.run_pipeline(true)
	if not rt.mod_execution_origin._effect_execution_status(run.get("effect"), run.get("context")).ok: return false
	if not MatchJournal.flush_audit(): return rt.mod_guard_transactions._guard_audit_failed(run.effect)
	return rt.mod_execution_origin._effect_execution_status(run.get("effect"), run.get("context")).ok

func runtime_guard_checkpoint(loop_state:Dictionary = {}) -> bool:
	if not rt.function_frames.is_empty():
		var frame:Dictionary = rt.function_frames.back()
		if not rt.mod_execution_origin._accept_function_source(frame.get("function"), frame.get("effect"), frame.get("context")): return false
	if not loop_state.is_empty():
		var valid:Dictionary = SessionGeneration.validate_context(loop_state.get("context"))
		if not valid.ok:
			rt.mod_execution_origin._reject_execution_source(loop_state.get("context"), valid.reason)
			return false
	if not rt.runtime_guard.enabled:
		return true
	if rt.active_runs.size() != 1 and not rt.mod_native_guard_adapter._native_guard_stack_is_resumable():
		return true
	if not loop_state.is_empty() and (rt.function_frames.is_empty() or not is_same(rt.function_frames.back().get("loop"), loop_state)):
		# 未拥有独立续行帧的辅助循环只能同步完成，不能借外层游标暂停。
		return true
	#before_* 的取消与改写必须同步返回，动作栈没有可恢复调用边界。
	#遵循原生区间策略：不在其中中断，在外侧可恢复边界检查预算。
	if not rt.pub["pending_actions"].is_empty():
		return true
	# 保存的子调用已经跨过本层入口；重建它不是新的规则步骤。
	var depth := rt.function_frames.size()
	if depth < rt.resume_frames.size() and rt.resume_frames[depth] != null:
		return true
	# 不在未显式记录续行状态的原生方法内部暂停。
	for frame in rt.function_frames:
		if not frame.has("loop") or frame.get("loop_owner") != rt.mod_execution_origin._loop_frame_owner(frame):
			if rt.mod_native_guard_adapter._native_guard_adapter(frame) != &"magic_after":
				return true
	if not MatchJournal.audit_error.is_empty():
		rt.runtime_guard.paused = true
		rt.runtime_guard.reason = "audit_write_failed"
	elif rt.runtime_guard.checkpoint():
		return true
	rt.guard_frames = rt.function_frames.duplicate()
	for index in range(rt.guard_frames.size(), rt.resume_frames.size()):
		if rt.resume_frames[index] != null:
			rt.guard_frames.append(rt.resume_frames[index])
	return false
