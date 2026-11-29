extends RefCounted

## 只处理在效果自身列表两项之间暂停的独立根。只读读取不恢复撤回窗口或开放继续。
const Domain = preload("res://scripts/system/atomic_execution_domain.gd")
const Budget = preload("res://scripts/match/rule_budget.gd")
const Checkpoint = preload("res://scripts/match/effect_checkpoint.gd")
const ChoiceContinuation = preload("res://scripts/system/effect_choice_continuation.gd")

static func _clear_boundary(rt) -> bool:
	if not Thread.is_main_thread() or Domain.current_frame().status == "COMPLETED" or Domain.publication_is_open(): return false
	if not rt.function_frames.is_empty() or not rt.active_runs.is_empty() or not rt.guard_frames.is_empty() or not rt.resume_frames.is_empty(): return false
	if rt.transaction_scope != null or rt.draining_guard_continuations or not rt.guard_continuations.is_empty() or not rt.continuation_transactions.is_empty(): return false
	if not rt.batch_transactions.is_empty() or not rt.rollback_requests.is_empty() or not rt.after_rollback_actions.is_empty(): return false
	for key in ["is_running", "activating_eff", "waiting_effect", "waiting_selection", "waiting_players", "waiting_location"]:
		if rt.pub[key]: return false
	for key in ["_pending_selection_choice", "_pending_player_choice", "_pending_location_choice", "_pending_choices", "_paused_runs", "decision_queue", "activation_pool", "pending_actions", "_queued_time_point_batches"]:
		if not rt.pub[key].is_empty(): return false
	return true

static func valid_budget(value) -> bool:
	return value is Dictionary and value.size() == 6 and value.get("enabled") is bool and value.enabled \
		and value.get("paused") is bool and value.paused and value.get("reason") is String and value.reason == "step_budget" \
		and value.get("steps") is int and value.steps > 0 and value.get("completed") is int and value.completed == value.steps \
		and value.get("seconds") is float and is_finite(value.seconds) and value.seconds >= 0.0

static func capture(rt) -> Dictionary:
	if not _clear_boundary(rt): return {}
	var budget:Dictionary = rt.runtime_guard.status()
	if not valid_budget(budget) or not MatchJournal.audit_error.is_empty(): return {}
	var run:Dictionary = rt.guard_run
	if run.get("archive_read_only", false) or run.get("source_rejected", true) or not ChoiceContinuation.valid(run) or ChoiceContinuation.pending(run): return {}
	if not run.get("state_before", {}).is_empty() or not run.get("effect") is BaseEffect: return {}
	var effect:BaseEffect = run.effect
	if not is_same(run.get("funcs"), effect._funcs) or effect.has_options() or effect._is_manual or rt.mod_matching_filter._hidden_passive_source(effect) != null: return {}
	if not run.get("index") is int or run.index <= 0 or run.index >= effect._funcs.size() or not run.get("applied") is bool: return {}
	var origin:Dictionary = run.get("wait_origin", {})
	if not is_same(origin.get("effect"), effect) or not is_same(origin.get("root"), effect) or not rt.mod_execution_origin._wait_origin_is_current(origin): return {}
	var owner = rt.guard_transactions.get(effect)
	if owner == null or owner.get_script() != Checkpoint or not is_same(owner.root, effect) or owner.settled or not owner._source_is_current(): return {}
	if owner.parent_conflict or not owner.member_parents.is_empty() or owner.members.size() != 1 or not owner.members.has(effect): return {}
	for member in rt.guard_transactions:
		if is_same(rt.guard_transactions[member], owner) and not is_same(member, effect): return {}
	for f in effect._funcs:
		if not f is BaseFunc or not rt.mod_execution_origin._function_origin_status(f, effect, run.context).ok: return {}
	if not owner.ready or owner.undo_token < 0: return {}
	if GameLog.fact_transaction_status(owner.transaction_id).get("status") != GameLog.FactTransactionStatus.PENDING: return {}
	return {"effect":effect, "funcs":effect._funcs, "next_index":run.index, "applied":run.applied, "budget":budget, "undo_token":owner.undo_token}

static func install(rt, effect:BaseEffect, index:int, applied:bool, status:Dictionary, context:SessionContext, authoritative:bool, adopt:Callable = Callable()) -> String:
	if authoritative != adopt.is_valid(): return "缺少权威撤回接管入口，或只读入口收到写能力"
	if not _clear_boundary(rt) or rt.runtime_guard.paused or not rt.guard_run.is_empty() or not rt.guard_transactions.is_empty(): return "目标有活动现场"
	if effect == null or effect.has_options() or effect._is_manual or rt.mod_matching_filter._hidden_passive_source(effect) != null: return "目标不是独立效果列表"
	if index <= 0 or index >= effect._funcs.size() or not valid_budget(status): return "游标或预算无效"
	var origin:Dictionary = rt.mod_execution_origin._capture_wait_origin(effect, context)
	if origin.is_empty() or not rt.mod_execution_origin._wait_origin_is_current(origin): return "无法重绑定本局根效果来源"
	for f in effect._funcs:
		if not f is BaseFunc or not rt.mod_execution_origin._function_origin_status(f, effect, context).ok: return "无法重绑定本局函数来源"
	var budget := Budget.new()
	if not budget.configure({"enabled":status.enabled, "steps":status.steps, "seconds":status.seconds}): return "无法安装预算"
	budget.paused = status.paused
	budget.reason = status.reason
	budget.completed = status.completed
	# 只读分支绝不进入事务；权威分支借新录制器校验并接管原撤回窗口。
	if authoritative:
		var checkpoint := Checkpoint.new(effect, false, context)
		var token:int = adopt.call()
		if token < 0: return "无法接管原撤回窗口"
		if not checkpoint.adopt_archive_undo(token) or not checkpoint.audit("start", effect, "archive_guard_root"):
			return "无法建立本进程根效果事务"
		rt.guard_transactions[effect] = checkpoint
		GameLog.begin_fact_transaction(checkpoint.transaction_id)
	rt.guard_run = {"effect":effect, "funcs":effect._funcs, "index":index, "applied":applied,
		"context":context, "wait_origin":origin, "source_rejected":false, "state_before":{}, "archive_read_only":not authoritative}
	rt.runtime_guard = budget
	return ""
