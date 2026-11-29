extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func run_pipeline(preserve_budget:bool = false):
	var pipeline_context:SessionContext = null
	var sources:Array = rt.pub["decision_queue"] + rt.pub["activation_pool"]
	if not sources.is_empty() and sources[0] is BaseEffect: pipeline_context = sources[0].runtime_context()
	elif not rt.active_runs.is_empty(): pipeline_context = rt.active_runs.back().run.get("context")
	elif not rt.guard_continuations.is_empty(): pipeline_context = rt.guard_continuations.front().origin.get("context")
	# 外部可直接填公开队列；先预检，不能先清预算/改 running 再把拒绝当没命中。
	for effect in rt.pub["decision_queue"] + rt.pub["activation_pool"]:
		if not effect is BaseEffect or not rt.mod_effect_registry._effect_entry_is_current(effect): return
	if not preserve_budget and not rt.pub["is_running"] and rt.active_runs.is_empty() and not rt.runtime_guard.paused:
		rt.runtime_guard.begin_slice()
	rt.pub["is_running"] = true
	while true:
		if pipeline_context != null and not SessionGeneration.validate_context(pipeline_context).ok: return
		# 回调换局后不消费旧队列，也不执行公告/续行尾部；等待来源归 A1-15。
		for effect in rt.pub["decision_queue"] + rt.pub["activation_pool"]:
			if not effect is BaseEffect or not rt.mod_effect_registry._effect_entry_is_current(effect):
				rt.pub["is_running"] = false
				return
		#等玩家答复或被要求挑牌，由 submit_active_choice / submit_card_selection 继续跑
		if rt.runtime_guard.paused or rt.pub["waiting_effect"] != null or rt.pub["waiting_selection"] != null or rt.pub["waiting_location"] != null or rt.pub["waiting_players"] != null:
			break
		if !rt.pub["decision_queue"].is_empty():
			var head = rt.pub["decision_queue"][0]
			var queued:int = rt.pub["decision_queue"].size()
			drain_decision_queue()
			# 被拒入口既没出队也没开始等待：再转一圈结果相同，停下而不是空转卡死整个进程。
			if not rt.mod_choice_submissions.is_waiting_for_choice() and rt.pub["decision_queue"].size() == queued and not rt.pub["decision_queue"].is_empty() and is_same(rt.pub["decision_queue"][0], head):
				break
			continue
		if !rt.pub["activation_pool"].is_empty():
			# 已接受的原等待根先释放其旧 FIFO；批次内新选择须先完成自身分支。
			if not rt.pub["_queued_time_point_batches"].is_empty() and is_same(rt.pub["_queued_time_point_batches"].front().get("root"), rt.pub["activation_pool"].front()):
				if not rt.mod_time_point_dispatch._run_next_queued_time_point():
					if pipeline_context != null and not SessionGeneration.validate_context(pipeline_context).ok: return
					rt.pub["is_running"] = false
					return
				continue
			var pool_head = rt.pub["activation_pool"][0]
			var pool_size:int = rt.pub["activation_pool"].size()
			resolve_one()
			# 根效果开始被拒（如没有撤回标记）时队首原封不动：再转一圈结果相同，停下而不是空转。
			if not rt.pub["activation_pool"].is_empty() and rt.pub["activation_pool"].size() == pool_size and is_same(rt.pub["activation_pool"][0], pool_head) and not rt.runtime_guard.paused and rt.pub["waiting_effect"] == null and rt.pub["waiting_selection"] == null and rt.pub["waiting_location"] == null and rt.pub["waiting_players"] == null:
				break
			continue
		#执行到一半提出的选择被放弃、取消或付不起时不会再结算，
		#它挂着的那条效果要从下一步接着做，而不是停在半路
		if _resume_abandoned_choice():
			continue
		break
	rt.pub["is_running"] = false
	#本时点的效果都结算完了：把攒下的效果提示合并成一条推给玩家。
	#放在这里而不是每个效果各推一条——同一时点连续触发的一批效果只弹一次
	rt.mod_announcements._flush_announcements()
	if not rt.mod_choice_submissions.is_waiting_for_choice():
		rt.mod_time_point_dispatch._run_next_queued_time_point()
		rt.mod_runtime_guard_runner._drain_guard_continuations()
	rt.mod_guard_transactions._release_guard_transactions()
	rt.mod_guard_transactions._drain_after_rollback_actions()

func _resume_abandoned_choice() -> bool:
	for choice in rt.pub["_paused_runs"].keys():
		if rt.pub["decision_queue"].has(choice) or rt.pub["activation_pool"].has(choice):
			continue
		if choice == rt.pub["waiting_effect"] or choice == rt.pub["waiting_selection"] or choice == rt.pub["waiting_location"] or choice == rt.pub["waiting_players"]:
			continue
		rt.mod_effect_activation._resume_after_choice(choice)
		return true
	return false

func drain_decision_queue():
	while !rt.pub["decision_queue"].is_empty():
		var effect = rt.pub["decision_queue"][0] as BaseEffect
		if not rt.mod_effect_registry._effect_entry_is_current(effect): return
		if not effect._is_pure_passive and not rt.mod_guard_transactions._begin_guard_transaction(effect): return
		if rt.mod_time_point_dispatch.is_pruned(effect):
			rt.pub["decision_queue"].pop_front()
			continue
		if effect._is_pure_passive:
			rt.pub["decision_queue"].pop_front()
			add_to_activation_pool(effect)
			continue
		#选项类效果所有选项都已耗尽用量：没有可选的分支，直接视为放弃，不打扰玩家
		if effect.has_options() and !rt.mod_option_rules.has_available_options(effect):
			rt.pub["decision_queue"].pop_front()
			continue
		# 上一次等待（如已取消的手动请求）留下的旧前态不代表这次新入队；过期就按此刻重新捕获，
		# 否则下方来源校验永远不过，本函数原地返回，run_pipeline 会无限重入。
		if not rt.pub["_waiting_origins"].has(effect) or not rt.mod_execution_origin._waiting_source_is_current(effect):
			var origin:Dictionary = rt.mod_execution_origin._capture_wait_origin(effect, effect.runtime_context())
			if origin.is_empty(): return
			rt.pub["_waiting_origins"][effect] = origin
		if not rt.mod_execution_origin._waiting_source_is_current(effect): return
		rt.pub["waiting_effect"] = effect
		var checkpoint = rt.guard_transactions.get(effect)
		if checkpoint != null and not checkpoint.audit("pause", effect, "player_choice"):
			rt.mod_guard_transactions._guard_audit_failed(effect)
		return

func get_pending_active_effect() -> BaseEffect:
	return rt.pub["waiting_effect"] if rt.mod_execution_origin._waiting_source_is_current(rt.pub["waiting_effect"]) else null

func add_to_activation_pool(effect:BaseEffect):
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return
	if effect == null or rt.pub["activation_pool"].has(effect):
		return
	if not rt.mod_guard_transactions._inherit_guard_transaction(effect): return
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return
	rt.pub["activation_pool"].append(effect)
	rt.mod_matching_filter.sort_by_priority(rt.pub["activation_pool"])

func resolve_one():
	while !rt.pub["activation_pool"].is_empty():
		# 必须在 pop/guard/已结算标记之前独立拒绝绕过入池门的旧对象。
		if not rt.mod_effect_registry._effect_entry_is_current(rt.pub["activation_pool"][0] as BaseEffect): return
		if not rt.mod_guard_transactions._begin_guard_transaction(rt.pub["activation_pool"][0] as BaseEffect): return
		if not rt.mod_effect_registry._effect_entry_is_current(rt.pub["activation_pool"][0] as BaseEffect): return
		var effect = rt.pub["activation_pool"].pop_front() as BaseEffect
		if rt.mod_time_point_dispatch.is_pruned(effect):
			continue
		if rt.pub["resolved_effects"].has(effect):
			continue
		#优先级为-1是未填写的占位符，跳过不结算
		if effect._priority < 0:
			continue
		if not rt.mod_guard_transactions._begin_guard_transaction(effect): return
		rt.pub["resolved_effects"][effect] = rt.host.time_point_id
		rt.pub["activating_eff"] = effect
		rt.mod_effect_activation.activate_effect(effect)
		if not rt.mod_effect_registry._effect_origin_is_current(effect): return
		rt.pub["activating_eff"] = null
		return
