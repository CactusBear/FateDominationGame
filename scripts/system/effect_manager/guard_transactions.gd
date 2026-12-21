extends RefCounted

const RootRollbackFact = preload("res://scripts/match/root_rollback_fact.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func _settle_idle_guard_transactions() -> void:
	var busy:Array = []
	var candidates:Array = rt.pub["decision_queue"] + rt.pub["activation_pool"] + rt.pub["_pending_choices"] + rt.pub["_paused_runs"].keys()
	candidates.append_array([rt.pub["waiting_effect"], rt.pub["waiting_selection"], rt.pub["waiting_location"], rt.pub["waiting_players"]])
	for active in rt.active_runs: candidates.append(active.run.effect)
	for effect in candidates:
		var owner = rt.guard_transactions.get(effect)
		if owner != null and not busy.has(owner): busy.append(owner)
	for owner in rt.continuation_transactions.values():
		if not busy.has(owner): busy.append(owner)
	for batch in rt.batch_transactions:
		if not busy.has(batch.transaction): busy.append(batch.transaction)
	if rt.transaction_scope != null and not busy.has(rt.transaction_scope): busy.append(rt.transaction_scope)
	var idle:Array = []
	for owner in rt.guard_transactions.values():
		if not busy.has(owner) and not idle.has(owner): idle.append(owner)
	for owner in idle:
		if not owner.settled and not owner.audit("commit"):
			rt.runtime_guard.paused = true
			rt.runtime_guard.reason = "audit_write_failed"
			rt.guard_run = {"effect":owner.root}
			return
		owner.settled = true
		owner.release()
		GameLog.commit_fact_transaction(owner.transaction_id)
		for effect in rt.guard_transactions.keys():
			if rt.guard_transactions[effect] == owner: rt.guard_transactions.erase(effect)

func mark_guard_audit_failed(effect:BaseEffect) -> bool:
	return _guard_audit_failed(effect)

func _guard_audit_failed(effect:BaseEffect) -> bool:
	rt.runtime_guard.paused = true
	rt.runtime_guard.reason = "audit_write_failed"
	if rt.guard_run.is_empty(): rt.guard_run = {"effect":effect}
	return false

func _guard_audit_confirmed(effect:BaseEffect) -> bool:
	if not MatchJournal.flush_audit(): return _guard_audit_failed(effect)
	return true

func _begin_guard_transaction(effect:BaseEffect) -> bool:
	rt.mod_payment._remember_payment_subject(effect)
	if not MatchJournal.audit_error.is_empty(): return _guard_audit_failed(effect)
	# 四模式强制录制（D90.19-46）：每次结算一律建检查点，不再看「有没有在录」。
	if effect == null or rt.guard_transactions.has(effect):
		return true
	if rt.transaction_scope != null:
		return _inherit_guard_transaction(effect)
	_settle_idle_guard_transactions()
	if not MatchJournal.audit_error.is_empty(): return _guard_audit_failed(effect)
	# 效果串行结算（用户 2026-11-09）：任一时刻最多一个「真忙」的独立根。真忙 = 正在等玩家/被暂停/正在执行。
	# 只排在待结算池、决策队列里的根不算忙：开局一个时点命中很多被动时它们逐个 resolve_one，
	# 前一个的事务要等管线空了才统一提交，后一个开始时前一个必然还在表里——这是结算串行，不是交错。
	# 新根遇到真忙的根在此被拒、不建事务；各调用点被拒都保留效果在队里（出队在门之后），等忙根结束后重来。
	if _has_busy_guard_root():
		push_error("独立根事务交错被拒绝：已有正在等待/暂停/执行的根事务，新根须等其结束后再开始")
		return false
	var checkpoint = preload("res://scripts/match/effect_checkpoint.gd").new(effect, rt.runtime_guard.enabled, effect.runtime_context())
	# 来源无效（没有事务编号）不登记事务、不开始游戏事实；这里不创建执行帧或等待上下文。
	if checkpoint.transaction_id == 0: return false
	# 保护开着却打不了撤回标记：具名拒绝该根效果开始（效果留在队里，不执行、不建事务）。保护没开时本来就不能跳过，不要求标记。
	if rt.runtime_guard.enabled and not checkpoint.ready:
		push_error("根效果事务被拒绝：" + checkpoint.error)
		return false
	rt.guard_transactions[effect] = checkpoint
	GameLog.begin_fact_transaction(checkpoint.transaction_id)
	if not checkpoint.audit("start", effect, checkpoint.error): return _guard_audit_failed(effect)
	return true

func _has_busy_guard_root() -> bool:
	var busy:Array = [rt.pub["waiting_effect"], rt.pub["waiting_selection"], rt.pub["waiting_location"], rt.pub["waiting_players"]]
	if rt.runtime_guard.paused and rt.guard_run.get("effect") != null: busy.append(rt.guard_run.get("effect"))
	for active in rt.active_runs: busy.append(active.run.effect)
	for effect in busy:
		var owner = rt.guard_transactions.get(effect)
		if owner != null and not owner.settled: return true
	return false

func _inherit_guard_transaction(effect:BaseEffect) -> bool:
	if not MatchJournal.audit_error.is_empty(): return _guard_audit_failed(effect)
	if rt.transaction_scope != null and not rt.guard_transactions.has(effect):
		rt.guard_transactions[effect] = rt.transaction_scope
		var parent:BaseEffect = rt.active_runs.back().run.effect if not rt.active_runs.is_empty() else rt.pub["activating_eff"]
		if not rt.transaction_scope.audit("child", effect, "", parent): return _guard_audit_failed(effect)
	return true

func _release_guard_transactions() -> void:
	if rt.transaction_scope == null and not rt.draining_guard_continuations and not rt.mod_choice_submissions.is_waiting_for_choice() and rt.active_runs.is_empty() and rt.pub["activation_pool"].is_empty() and rt.pub["decision_queue"].is_empty() and rt.pub["_queued_time_point_batches"].is_empty() and rt.guard_continuations.is_empty():
		var roots:Array = []
		for checkpoint in rt.guard_transactions.values():
			if not roots.has(checkpoint): roots.append(checkpoint)
		for checkpoint in roots:
			if not checkpoint.settled:
				if not checkpoint.audit("commit"):
					rt.runtime_guard.paused = true
					rt.runtime_guard.reason = "audit_write_failed"
					rt.guard_run = {"effect":checkpoint.root}
					return
				checkpoint.settled = true
			checkpoint.release()
			GameLog.commit_fact_transaction(checkpoint.transaction_id)
		rt.guard_transactions.clear()
		rt.continuation_transactions.clear()
		rt.batch_transactions.clear()

func can_rollback_runtime_guard() -> bool:
	if not rt.mod_execution_origin._effect_execution_status(rt.guard_run.get("effect"), rt.guard_run.get("context")).ok: return false
	var checkpoint = rt.guard_transactions.get(runtime_guard_effect())
	return checkpoint != null and checkpoint.ready and MatchJournal.audit_error.is_empty()

func runtime_guard_effect():
	return rt.guard_run.get("effect") if rt.runtime_guard.paused else null

func runtime_guard_root_effect():
	var effect = runtime_guard_effect()
	var checkpoint = rt.guard_transactions.get(effect)
	return checkpoint.root if checkpoint != null else effect

func rollback_root(root_effect:BaseEffect, reason:String) -> bool:
	if root_effect == null or not rt.active_runs.is_empty(): return false
	var checkpoint = rt.guard_transactions.get(root_effect)
	if checkpoint == null or checkpoint.settled or not checkpoint.ready or not MatchJournal.audit_error.is_empty(): return false
	if checkpoint.root != root_effect: return false
	if not rt.mod_execution_origin._effect_execution_status(checkpoint.root, checkpoint.root.runtime_context()).ok: return false
	var external:Array = []
	var external_owners:Dictionary = {}
	for registration in rt.guard_continuations:
		var owner = rt.continuation_transactions.get(registration)
		if owner != checkpoint:
			external.append(registration)
			if owner != null: external_owners[registration] = owner
	if not checkpoint.audit("rollback_intent", null, reason) or not checkpoint.rollback():
		return false
	# 只划掉被回退这一个根的事务条目、续行票据和批次归属；别的事务不动
	# （依赖「同一时刻最多一个真忙的根」，由 _has_busy_guard_root 兜底；通知序号 _message_serial 不碰，只增不减）。
	var owned_effects:Array = [checkpoint.root]
	for effect in rt.guard_transactions.keys():
		if rt.guard_transactions[effect] == checkpoint:
			if not owned_effects.has(effect): owned_effects.append(effect)
			rt.guard_transactions.erase(effect)
	for registration in rt.continuation_transactions.keys():
		if rt.continuation_transactions[registration] == checkpoint: rt.continuation_transactions.erase(registration)
	rt.guard_continuations = rt.guard_continuations.filter(func(registration): return external.has(registration))
	for index in range(rt.batch_transactions.size() - 1, -1, -1):
		if is_same(rt.batch_transactions[index].get("transaction"), checkpoint): rt.batch_transactions.remove_at(index)
	# 恢复已撤销规则事实，即使完成回执写盘失败，也不能再广播旧事实。
	GameLog.abort_fact_transaction(checkpoint.transaction_id)
	if not checkpoint.audit("rollback", null, reason):
		return false
	checkpoint.settled = true
	var root:BaseEffect = checkpoint.root
	# 恢复等待与队列后，只移除事务根及其子效果的等待/暂停/队列现场，不派发成功完成时点。
	for owned_effect in owned_effects:
		if owned_effect is BaseEffect:
			rt.mod_execution_origin._discard_exact_wait(owned_effect)
	rt.pub["resolved_effects"][root] = "skipped"
	rt.guard_run = {}
	rt.guard_frames.clear()
	rt.resume_frames.clear()
	# 其他根事务和批次归属保持原样，不能整表清空。
	rt.transaction_scope = null
	# 外部（别的事务持有的）续行票据原样保留；被回退事务的票据已在上面摘掉，同一票据不会重播。
	for registration in external:
		if not rt.guard_continuations.has(registration): rt.guard_continuations.append(registration)
		if external_owners.has(registration): rt.continuation_transactions[registration] = external_owners[registration]
	# 倒写成功之后才写事实：撤回会收回标记之后追加的事实，先写会被一起倒掉。
	RootRollbackFact.record(reason, checkpoint.transaction_id, root._name, root._trigger_player_id)
	return true

func skip_runtime_guard() -> bool:
	if not can_rollback_runtime_guard() or not rt.active_runs.is_empty():
		return false
	var root:BaseEffect = rt.guard_transactions[runtime_guard_effect()].root
	if not rollback_root(root, "host_skip"):
		return false
	rt.pub["is_running"] = false
	rt.runtime_guard.begin_slice()
	rt.mod_pipeline_runner.run_pipeline(true)
	if not MatchJournal.flush_audit(): return _guard_audit_failed(root)
	return true

func request_rollback_after_run(reason:String, after:Callable, context:Variant = null) -> bool:
	if reason.is_empty() or not after.is_valid(): return false
	if rt.function_frames.is_empty():
		push_error("请求整根回退被拒绝：当前不在效果函数里")
		return false
	var frame:Dictionary = rt.function_frames.back()
	if not rt.mod_execution_origin._effect_execution_status(frame.get("effect"), context if context != null else frame.get("context")).ok:
		return false
	var checkpoint = rt.guard_transactions.get(frame.get("effect"))
	if checkpoint == null or checkpoint.settled or not checkpoint.ready:
		push_error("请求整根回退被拒绝：该根没有可退的事务（运行时保护没开，或没有撤回标记）")
		return false
	rt.rollback_requests.append({"root": checkpoint.root, "owner": checkpoint, "reason": reason, "after": after})
	return true

func _rollback_owner_still_working(owner) -> bool:
	var live:Array = [rt.pub["waiting_effect"], rt.pub["waiting_selection"], rt.pub["waiting_location"], rt.pub["waiting_players"]]
	live.append_array(rt.pub["_paused_runs"].keys())
	for paused in rt.pub["_paused_runs"].values():
		if paused is Dictionary and paused.get("run") is Dictionary: live.append(paused.run.get("effect"))
	live.append_array(rt.pub["decision_queue"])
	live.append_array(rt.pub["activation_pool"])
	if rt.runtime_guard.paused: live.append(rt.guard_run.get("effect"))
	for effect in live:
		if effect != null and is_same(rt.guard_transactions.get(effect), owner): return true
	return false

func _consume_rollback_requests() -> void:
	if rt.rollback_requests.is_empty() or not rt.active_runs.is_empty(): return
	var kept:Array = []
	for request in rt.rollback_requests:
		var owner = request.owner
		if owner.settled or not is_same(rt.guard_transactions.get(request.root), owner): continue
		if _rollback_owner_still_working(owner):
			kept.append(request)
			continue
		if rollback_root(request.root, request.reason):
			rt.after_rollback_actions.append(request.after)
		else:
			push_error("整根回退被拒绝：" + request.reason)
	rt.rollback_requests = kept

func _drain_after_rollback_actions() -> void:
	while not rt.after_rollback_actions.is_empty() and not rt.pub["is_running"] and not rt.mod_choice_submissions.is_waiting_for_choice() and rt.active_runs.is_empty() and not rt.runtime_guard.paused:
		var action:Callable = rt.after_rollback_actions.pop_front()
		if action.is_valid(): action.call()
