extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func begin_pending_action(time_point:String, player_id:int = -1, values:Dictionary = {}, source = null) -> Dictionary:
	var action := {"time_point": time_point, "player_id": player_id, "cancelled": false,
		"values": values, "source": source}
	var session:RefCounted = rt.mod_payment._payment_session_token()
	var subject:Dictionary = GameDataManager.find_player_data(player_id)
	rt.pub["pending_actions"].push_back(action)
	GameLog.record("time_point", player_id, -1, "", source, [time_point], {"time_points": [time_point]})
	var was_running:bool = rt.pub["is_running"]
	#同步结算期间视作在流程中：效果内部再派发的时点只收集、不重开一批
	rt.pub["is_running"] = true
	for effect in rt.pub["effect_pool"].duplicate():
		if !_listens_pending(effect, time_point, player_id, source):
			continue
		var previous = rt.pub["activating_eff"]
		rt.pub["activating_eff"] = effect
		rt.mod_effect_activation.activate_effect(effect)
		# reset 已建立新上下文，旧栈不得恢复旧字段或弹新局动作。
		if session != rt.mod_payment._payment_session_token():
			action["invalidated"] = true
			return action
		rt.pub["activating_eff"] = previous
		if not subject.is_empty() and not is_same(subject, GameDataManager.find_player_data(player_id)):
			action["invalidated"] = true
			break
	rt.pub["is_running"] = was_running
	rt.pub["pending_actions"].pop_back()
	#同步结算中收集到的后续效果交给常规流程
	if !action.get("invalidated", false) and !was_running and !rt.pub["decision_queue"].is_empty():
		rt.mod_pipeline_runner.run_pipeline()
	return action

func current_pending_action() -> Dictionary:
	return rt.pub["pending_actions"].back() if !rt.pub["pending_actions"].is_empty() else {}

func _listens_pending(effect:BaseEffect, time_point:String, player_id:int, source) -> bool:
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return false
	if effect == null or effect._trigger_player_id == -1 or effect._is_manual or !effect._is_pure_passive:
		return false
	var points:Array = [time_point]
	if player_id >= 0:
		points.append((TimePoints.SELF_PREFIX if effect._trigger_player_id == player_id else TimePoints.OTHERS_PREFIX) + time_point)
	var matched:Array = []
	for tp in effect._time_points:
		if points.has(tp):
			matched.append(tp)
	if matched.is_empty():
		return false
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	if effect._source_bound and owner != source:
		return false
	if !rt.mod_matching_filter.card_state_allows(effect, matched, source):
		return false
	effect.set_trigger_time_points(matched)
	return true

func activating_source_info() -> Dictionary:
	var effect:BaseEffect = rt.pub["activating_eff"]
	if effect == null:
		return {"source_kind": "rule", "source_name": "", "by_player": -1}
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	return {"source_kind": object_source_kind(owner), "source_name": rt.mod_announcements._effect_source_name(effect),
		"by_player": rt.mod_announcements._effect_fact_actor_id(effect)}

static func object_source_kind(owner) -> String:
	if owner is BaseSituation:
		return "situation"
	if owner is BaseEvent:
		return "event"
	if owner is BaseMaster:
		return "master"
	if owner is BaseServant:
		return "servant"
	if owner is BaseBuff:
		return "buff"
	if owner is BaseSkill:
		return "skill"
	if owner is BaseAttack:
		return "attack"
	if owner is BaseCard and LoadCommandSpell.get_command_spell(owner._name) != null:
		return "command_spell"
	return "other"

func has_player_time_point_listener(base_time_point:String) -> bool:
	if base_time_point.is_empty():
		return false
	var self_point:String = TimePoints.SELF_PREFIX + base_time_point
	var others_point:String = TimePoints.OTHERS_PREFIX + base_time_point
	for effect:BaseEffect in rt.pub["effect_pool"]:
		if effect == null or effect._trigger_player_id == -1:
			continue
		if effect._time_points.has(self_point) or effect._time_points.has(others_point):
			return true
	return false

func run_time_point(source = null, event_player_id:int = -1, context:SessionContext = null, root:BaseEffect = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context, source): return false
	if root != null and (not rt.mod_execution_origin._effect_execution_status(root, context).ok or not rt.mod_effect_registry._effect_entry_is_current(root)): return false
	if event_player_id != -1 and GameDataManager.find_player_data(event_player_id).is_empty(): return false
	if rt.pub["is_running"]:
		#结算过程中派发的时点只追加效果，交由外层流程继续处理
		collect_current_effects(source, event_player_id)
		if not RegisterObjectEffects.source_is_current(context, source): return false
		TimePointChecker.consume_transient_time_points()
		return true
	if rt.mod_choice_submissions.is_waiting_for_choice():
		root = _waiting_time_point_root(context, root)
		if root == null: return false
		if not queue_time_point_batch(source, event_player_id, context, root): return false
		TimePointChecker.consume_transient_time_points()
		return true
	rt.host.time_point_id += 1
	rt.pub["decision_queue"].clear()
	rt.pub["activation_pool"].clear()
	rt.pub["matched_time_points"].clear()
	rt.pub["resolved_effects"].clear()
	rt.pub["closed_time_points"].clear()
	rt.pub["countered_funcs"].clear()
	rt.pub["waiting_effect"] = null
	collect_current_effects(source, event_player_id)
	if not RegisterObjectEffects.source_is_current(context, source): return false
	# 匹配結果保存于效果快照后才消费瞬态；拒绝不消费等待/控制票。
	TimePointChecker.consume_transient_time_points()
	rt.mod_pipeline_runner.run_pipeline()
	return RegisterObjectEffects.source_is_current(context, source)

func _waiting_time_point_root(context:SessionContext, root:BaseEffect) -> BaseEffect:
	var original_root:BaseEffect = null
	for effect:BaseEffect in [rt.pub["waiting_effect"], rt.pub["waiting_selection"], rt.pub["waiting_players"], rt.pub["waiting_location"]]:
		if effect == null: continue
		if not rt.mod_execution_origin._waiting_source_is_current(effect): return null
		var origin:Dictionary = rt.pub["_waiting_origins"][effect]
		if not is_same(origin.get("effect"), effect): return null
		var saved_root:BaseEffect = origin.get("root")
		if not rt.mod_execution_origin._effect_execution_status(saved_root, context).ok: return null
		if original_root != null and not is_same(original_root, saved_root): return null
		original_root = saved_root
	if original_root == null or (root != null and not is_same(root, original_root)): return null
	return original_root

func queue_time_point_batch(source, event_player_id:int = -1, context:SessionContext = null, root:BaseEffect = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not SessionGeneration.validate_context(context).ok: return false
	if root == null and rt.mod_execution_origin.execution_context().ok: root = rt.function_frames.back().get("effect")
	var origin:Dictionary = rt.mod_execution_origin._capture_wait_origin(root, context)
	if origin.is_empty(): return false
	var members:Dictionary = GameData.player_data_library.duplicate()
	rt.pub["_queued_time_point_batches"].append({"source": source, "event_player_id": event_player_id, "context":context, "members":members, "origin":origin, "library":TimePointChecker.shadow_library_snapshot(), "root":root})
	# 等待会退掉 scope；按已验原 root 查原归属，不另造根/外部 checkpoint。
	var transaction = rt.transaction_scope if rt.transaction_scope != null else rt.guard_transactions.get(root)
	if transaction != null:
		rt.batch_transactions.append({"batch":rt.pub["_queued_time_point_batches"].back(), "transaction":transaction})
	return true

func _run_next_queued_time_point() -> bool:
	if rt.mod_choice_submissions.is_waiting_for_choice() or rt.pub["_queued_time_point_batches"].is_empty(): return false
	var batch:Dictionary = rt.pub["_queued_time_point_batches"].front()
	if not rt.mod_execution_origin._wait_origin_is_current(batch.get("origin", {})): return false
	if not RegisterObjectEffects.source_is_current(batch.get("context"), batch.get("source")): return false
	var members:Dictionary = batch.get("members", {})
	if members.size() != GameData.player_data_library.size(): return false
	for id in members:
		if not is_same(members[id], GameDataManager.find_player_data(id)): return false
	rt.pub["_queued_time_point_batches"].pop_front()
	var previous_scope = rt.transaction_scope
	for record in rt.batch_transactions.duplicate():
		if is_same(record.batch, batch):
			rt.transaction_scope = record.transaction
			rt.batch_transactions.erase(record)
			break
	# 新批次会清时点池；暂存原待结算成员，避免其中产生新选择时丢掉已接受分支。
	var previous_decisions:Array = rt.pub["decision_queue"].duplicate()
	var previous_activations:Array = rt.pub["activation_pool"].duplicate()
	var was_running:bool = rt.pub["is_running"]
	TimePointChecker.restore_shadow_library(batch.get("library", []))
	rt.pub["is_running"] = false
	var accepted:bool = run_time_point(batch.get("source"), int(batch.get("event_player_id", -1)), batch.get("context"), batch.get("root"))
	# 换局/成员变化后不恢复旧 scope/running/队列，更不能接到新局。
	if not rt.mod_execution_origin._wait_origin_is_current(batch.get("origin", {})): return false
	for effect in previous_decisions:
		if not rt.mod_effect_registry._effect_entry_is_current(effect): return false
	for effect in previous_activations:
		if not rt.mod_effect_registry._effect_entry_is_current(effect): return false
	for effect in previous_decisions:
		if not rt.pub["decision_queue"].has(effect): rt.pub["decision_queue"].append(effect)
	for effect in previous_activations:
		if not rt.pub["activation_pool"].has(effect): rt.pub["activation_pool"].append(effect)
	rt.mod_matching_filter.sort_by_turn_order(rt.pub["decision_queue"])
	rt.mod_matching_filter.sort_by_priority(rt.pub["activation_pool"])
	rt.pub["is_running"] = was_running
	rt.transaction_scope = previous_scope
	return accepted

func collect_current_effects(source = null, event_player_id:int = -1):
	var newly_matched:Array = []
	# 到期注销会修改效果池，遍历快照避免跳过相邻效果。
	for effect:BaseEffect in rt.pub["effect_pool"].duplicate():
		if not rt.mod_effect_registry._effect_entry_is_current(effect): continue
		if effect._trigger_player_id == -1:
			continue
		#手动发动类效果(如令咒)不进自动询问队列：它只在玩家主动点击发动时才被询问，
		#否则会在每个命中时点自动弹窗问玩家用不用
		if effect._is_manual:
			continue
		if rt.pub["resolved_effects"].has(effect):
			continue
		if rt.pub["decision_queue"].has(effect) or rt.pub["activation_pool"].has(effect):
			continue
		var matched = rt.mod_matching_filter.get_matched_time_points(effect)
		var expired: bool = false
		if not effect._expire_time_points.is_empty():
			# 到期判断同样按效果主人视角查库（不再读玩家旧表）
			var current_points:Array = TimePointChecker.shadow_visible_time_points(effect._trigger_player_id)
			for expire_point in effect._expire_time_points:
				if current_points.has(expire_point):
					expired = true
					break
		# 目标与到期同帧时目标优先；只有目标未命中才注销。
		if matched.is_empty() and expired:
			rt.mod_effect_registry.unregister_effect(effect)
			continue
		if source != null:
			var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
			#卡牌亮出时的三个来源语义：任意不筛选，自身只保留同一张卡，
			#其他只保留不同卡。非卡牌来源的效果仍可使用任意时点监听。
			if owner == source:
				matched.erase(TimePoints.OTHERS_CARD_REVEALED)
			else:
				matched.erase(TimePoints.SELF_CARD_REVEALED)
			if effect._source_bound and owner != source:
				continue
		if matched.is_empty():
			continue
		#规则书149：隐藏牌的纯「被动：」满足条件即结算，展示放到执行后按真实局面变化决定
		#（见 _finish_effect）；收集阶段就展示会把条件不满足/无变化的技能区牌提前亮给所有人。
		if !rt.mod_matching_filter.card_state_allows(effect, matched, source):
			continue
		#持续阶段窗口（self_action_phase / self_battle_phase / self_climax …）派发后会一直留在
		#玩家的时点表里，直到阶段轮转才被 clear_player_scope_time_points 清掉。同一阶段内
		#后续每个批次（战力结算、事件进场、战后选择…）都会再命中它，纯被动效果因此被反复执行
		#——实测言峰"战斗阶段：总威力+2"在同一个战斗阶段里叠到 8 点。这里按"窗口内只结算一次"过滤，
		#瞬时时点（PLAYED_CARD、MAGIC_ADD…）不受影响，仍然每次命中都算
		matched = rt.mod_matching_filter._first_settlement_of_phase_windows(effect, matched)
		if matched.is_empty():
			continue
		rt.pub["matched_time_points"][effect] = matched
		#快照触发上下文。start_effect会清空动态时点，所以要在结算前记下来，供When判断分支
		effect.set_trigger_time_points(matched.duplicate())
		effect.set_event_player_id(event_player_id)
		newly_matched.append(effect)
		if not rt.mod_guard_transactions._inherit_guard_transaction(effect): return
	rt.pub["decision_queue"].append_array(newly_matched)
	rt.mod_matching_filter.sort_by_turn_order(rt.pub["decision_queue"])

func close_time_point(time_point:String, player_id:int = -1):
	if rt.pub["activating_eff"] != null and not rt.mod_effect_registry._effect_entry_is_current(rt.pub["activating_eff"]): return
	if player_id != -1 and GameDataManager.find_player_data(player_id).is_empty(): return
	var ids:Array = []
	if player_id != -1:
		ids.append(player_id)
	else:
		ids = rt.mod_option_rules.get_all_players_id()
	for id in ids:
		var closed = rt.pub["closed_time_points"].get(id, []) as Array
		if !closed.has(time_point):
			closed.append(time_point)
		rt.pub["closed_time_points"][id] = closed
	TimePointChecker.shadow_close_time_point(time_point, ids)
	prune_closed()

func is_time_point_closed(time_point:String, player_id:int) -> bool:
	var closed = rt.pub["closed_time_points"].get(player_id, []) as Array
	return closed.has(time_point)

func erase_all(arr:Array, value):
	var i = arr.find(value)
	while i != -1:
		arr.remove_at(i)
		i = arr.find(value)

func prune_closed():
	for effect in rt.pub["matched_time_points"].keys():
		var matched = rt.pub["matched_time_points"][effect] as Array
		var closed = rt.pub["closed_time_points"].get(effect._trigger_player_id, []) as Array
		for tp in closed:
			erase_all(matched, tp)
		if matched.is_empty():
			rt.pub["decision_queue"].erase(effect)
			rt.pub["activation_pool"].erase(effect)
			#正在等待答复或等待挑牌的效果也一并打断
			if rt.pub["waiting_effect"] == effect:
				rt.pub["waiting_effect"] = null
			if rt.pub["waiting_selection"] == effect:
				rt.pub["waiting_selection"] = null
				rt.pub["_waiting_selection_option"] = -1
				rt.pub["_pending_selection_choice"].erase(effect)

func is_pruned(effect:BaseEffect) -> bool:
	if !rt.pub["matched_time_points"].has(effect):
		return false
	return (rt.pub["matched_time_points"][effect] as Array).is_empty()

func counter_effect(effect:BaseEffect, countered_func:BaseFunc = null):
	if effect == null:
		return
	if countered_func == null:
		rt.pub["decision_queue"].erase(effect)
		rt.pub["activation_pool"].erase(effect)
		if rt.pub["waiting_effect"] == effect:
			rt.pub["waiting_effect"] = null
		if rt.pub["waiting_selection"] == effect:
			rt.pub["waiting_selection"] = null
			rt.pub["_waiting_selection_option"] = -1
			rt.pub["_pending_selection_choice"].erase(effect)
		return
	var funcs = rt.pub["countered_funcs"].get(effect, []) as Array
	if !funcs.has(countered_func):
		funcs.append(countered_func)
	rt.pub["countered_funcs"][effect] = funcs

func is_func_countered(effect:BaseEffect, _func:BaseFunc) -> bool:
	if !rt.pub["countered_funcs"].has(effect):
		return false
	return (rt.pub["countered_funcs"][effect] as Array).has(_func)
