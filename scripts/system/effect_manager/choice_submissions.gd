extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func submit_player_selection(effect:BaseEffect, players:Array) -> bool:
	if not rt.mod_execution_origin._waiting_source_is_current(effect):
		rt.mod_execution_origin._discard_exact_wait(effect)
		return false
	var origin:Dictionary = rt.pub["_waiting_origins"][effect]
	var session:RefCounted = rt.mod_payment._payment_session_token()
	if effect == null or rt.pub["waiting_players"] != effect:
		return false
	var pending:Dictionary = rt.pub["_pending_player_choice"].get(effect, {})
	var option_index:int = int(pending.get("option", -1))
	var selection:Dictionary = pending.get("selection", {})
	rt.pub["waiting_players"] = null
	rt.pub["_pending_player_choice"].erase(effect)
	if option_index < 0 or option_index >= effect._options.size() or selection.is_empty():
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	var spec:Dictionary = effect._options[option_index].get("select_players", {})
	var candidates:Array = pending.get("candidates", [])
	var min_count:int = int(spec.get("min", 1))
	var max_count:int = int(spec.get("max", min_count))
	var picked:Array = []
	for raw_id in players:
		var id:int = int(raw_id)
		if !candidates.has(id) or picked.has(id):
			if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
			return false
		picked.append(id)
	if picked.size() < min_count or (max_count != -1 and picked.size() > max_count):
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	origin["targets"] = picked.duplicate()
	origin["target"] = int(picked[0]) if picked.size() == 1 else -1
	effect._selected_players = picked
	effect._selected_player = int(picked[0]) if picked.size() == 1 else -1
	#同一个选项可以同时要求"选玩家"和"选这名玩家的牌"（如"关闭一名交战玩家至多一张基础攻击"）：
	#先记下目标，再转成等待选牌；支付与用量留到挑完牌，语义与只声明 select_cards 时一致
	#（挑完才扣资源、取消或提交不合法等于这个效果没发动）
	if effect._options[option_index].get("select_cards", null) is Dictionary:
		rt.pub["waiting_selection"] = effect
		rt.pub["_waiting_selection_option"] = option_index
		rt.pub["_pending_selection_choice"][effect] = selection
		return true
	var payment:Dictionary = rt.mod_payment.pay_effect_cost_result(effect)
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	if payment.status != rt.mod_payment.PAYMENT_COMPLETED:
		if payment.status == rt.mod_payment.PAYMENT_PENDING: return false
		if session != rt.mod_payment._payment_session_token(): return false
		effect._selected_players = []
		effect._selected_player = -1
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	rt.mod_option_rules.record_selection_usage(effect, selection)
	rt.mod_pipeline_runner.add_to_activation_pool(effect)
	if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
	return rt.mod_execution_origin._wait_origin_is_current(origin) and rt.mod_guard_transactions._guard_audit_confirmed(effect) and rt.mod_execution_origin._wait_origin_is_current(origin)

func submit_location_selection(effect:BaseEffect, location:BaseLocation) -> bool:
	if not rt.mod_execution_origin._waiting_source_is_current(effect):
		rt.mod_execution_origin._discard_exact_wait(effect)
		return false
	var session:RefCounted = rt.mod_payment._payment_session_token()
	if effect == null or rt.pub["waiting_location"] != effect:
		return false
	var pending:Dictionary = rt.pub["_pending_location_choice"].get(effect, {})
	var option_index:int = int(pending.get("option", -1))
	var selection:Dictionary = pending.get("selection", {})
	if option_index < 0 or option_index >= effect._options.size() or selection.is_empty():
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	var spec:Dictionary = effect._options[option_index].get("select_location", {})
	if not rt.mod_choice_queries._location_selection_is_eligible(effect, spec, location):
		return false
	var origin:Dictionary = rt.pub["_waiting_origins"][effect]
	rt.pub["waiting_location"] = null
	rt.pub["_pending_location_choice"].erase(effect)
	var start_location:BaseLocation = GetLocation.new().exec(effect._trigger_player_id)
	var origin_area:BaseMapArea = start_location.get_from() as BaseMapArea if start_location != null else null
	var allowed:Array = spec.get("allowed_origin_areas", []) as Array
	if origin_area == null or !(location.get_from() is BaseMapArea):
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	if !allowed.is_empty() and !allowed.has(str(origin_area._area_name)):
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	#目标区域的排除同样由数据声明（卡面「移动至除魔术工房外的任意地点」这类限定），
	#与 allowed_origin_areas 对称：范围由数据算，引擎不认识具体区域名
	var target_area:BaseMapArea = location.get_from() as BaseMapArea
	var forbidden:Array = spec.get("forbidden_target_areas", []) as Array
	if target_area != null and forbidden.has(str(target_area._area_name)):
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	#出发地或目标战区被锁：在支付令咒/魔力与记录用量之前拒绝，等同于没发动
	if SetLocation.locked_area_for_move(effect._trigger_player_id, target_area) != null:
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	origin["location"] = location
	effect._selected_location = location
	var payment:Dictionary = rt.mod_payment.pay_effect_cost_result(effect)
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	if payment.status != rt.mod_payment.PAYMENT_COMPLETED:
		if payment.status == rt.mod_payment.PAYMENT_PENDING: return false
		if session != rt.mod_payment._payment_session_token(): return false
		effect._selected_location = null
		if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
		return false
	rt.mod_option_rules.record_selection_usage(effect, selection)
	rt.mod_pipeline_runner.add_to_activation_pool(effect)
	if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
	return rt.mod_execution_origin._wait_origin_is_current(origin) and rt.mod_guard_transactions._guard_audit_confirmed(effect) and rt.mod_execution_origin._wait_origin_is_current(origin)

func submit_card_selection(effect:BaseEffect, cards:Array) -> bool:
	if not rt.mod_execution_origin._waiting_source_is_current(effect):
		rt.mod_execution_origin._discard_exact_wait(effect)
		return false
	var origin:Dictionary = rt.pub["_waiting_origins"][effect]
	var session:RefCounted = rt.mod_payment._payment_session_token()
	if effect == null or rt.pub["waiting_selection"] != effect:
		return false
	#声明与来源必须在清掉等待状态之前取好：card_selection_spec 依赖 _waiting_selection_option，
	#先清状态再校验会取到空声明、让合法提交也被判非法
	var spec = rt.mod_choice_queries.card_selection_spec(effect)
	var source = rt.mod_choice_queries.card_selection_source(effect)
	var required = rt.mod_choice_queries.card_selection_required(effect)
	var pending:Dictionary = rt.pub["_pending_selection_choice"].get(effect, {})
	var selected_players_for_option:bool = rt.pub["_waiting_selection_option"] >= 0 and rt.pub["_waiting_selection_option"] < effect._options.size() and effect._options[rt.pub["_waiting_selection_option"]].get("select_players", null) is Dictionary
	if !rt.mod_choice_queries._is_card_selection_valid(spec, source, cards, required) and !choice_allows_cancel(effect, rt.pub["_waiting_selection_option"]):
		return false
	rt.pub["waiting_selection"] = null
	rt.pub["_waiting_selection_option"] = -1
	rt.pub["_pending_selection_choice"].erase(effect)
	if spec.is_empty() or !rt.mod_choice_queries._is_card_selection_valid(spec, source, cards, required):
		effect._selected_cards = []
		if selected_players_for_option:
			effect._selected_players = []
			effect._selected_player = -1
		if !rt.pub["is_running"]:
			rt.mod_pipeline_runner.run_pipeline()
		return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	origin["cards"] = cards.duplicate()
	effect._selected_cards = cards.duplicate()
	#挑完牌才真正记用量/扣来源资源，然后把效果交给结算
	var payment:Dictionary = rt.mod_payment.pay_effect_cost_result(effect)
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	if payment.status != rt.mod_payment.PAYMENT_COMPLETED:
		if payment.status == rt.mod_payment.PAYMENT_PENDING: return false
		if session != rt.mod_payment._payment_session_token(): return false
		effect._selected_cards = []
		if selected_players_for_option:
			effect._selected_players = []
			effect._selected_player = -1
		if !rt.pub["is_running"]:
			rt.mod_pipeline_runner.run_pipeline()
		return false
	rt.mod_option_rules.record_selection_usage(effect, pending)
	rt.pub["decision_queue"].erase(effect)
	rt.mod_pipeline_runner.add_to_activation_pool(effect)
	if !rt.pub["is_running"]:
		rt.mod_pipeline_runner.run_pipeline()
	return rt.mod_execution_origin._wait_origin_is_current(origin) and rt.mod_guard_transactions._guard_audit_confirmed(effect) and rt.mod_execution_origin._wait_origin_is_current(origin)

func cancel_pending_choice(effect: BaseEffect) -> bool:
	if effect != null and not rt.mod_execution_origin._waiting_source_is_current(effect): return rt.mod_execution_origin._discard_exact_wait(effect)
	if effect == null:
		return false
	if rt.pub["waiting_effect"] == effect:
		return rt.mod_active_choice_and_manual.submit_active_choice(effect, false)
	var option_index := -1
	if rt.pub["waiting_selection"] == effect:
		option_index = rt.pub["_waiting_selection_option"]
	elif rt.pub["waiting_players"] == effect:
		option_index = int(rt.pub["_pending_player_choice"].get(effect, {}).get("option", -1))
	elif rt.pub["waiting_location"] == effect:
		option_index = int(rt.pub["_pending_location_choice"].get(effect, {}).get("option", -1))
	else:
		return false
	if not choice_allows_cancel(effect, option_index):
		return false
	if rt.pub["waiting_selection"] == effect:
		rt.pub["waiting_selection"] = null
		rt.pub["_waiting_selection_option"] = -1
		rt.pub["_pending_selection_choice"].erase(effect)
	if rt.pub["waiting_players"] == effect:
		rt.pub["waiting_players"] = null
		rt.pub["_pending_player_choice"].erase(effect)
	if rt.pub["waiting_location"] == effect:
		rt.pub["waiting_location"] = null
		rt.pub["_pending_location_choice"].erase(effect)
	effect._selected_cards = []
	effect._selected_players = []
	effect._selected_player = -1
	effect._selected_location = null
	rt.pub["decision_queue"].erase(effect)
	rt.pub["resolved_effects"][effect] = "declined"
	if not rt.pub["is_running"]:
		rt.mod_pipeline_runner.run_pipeline()
	return rt.mod_guard_transactions._guard_audit_confirmed(effect)

func is_waiting_for_choice() -> bool:
	return rt.runtime_guard.paused or rt.pub["waiting_effect"] != null or rt.pub["waiting_selection"] != null or rt.pub["waiting_location"] != null or rt.pub["waiting_players"] != null

func choice_allows_cancel(effect:BaseEffect, option_index:int = -1) -> bool:
	if effect == null:
		return true
	if option_index >= 0 and option_index < effect._options.size():
		return bool(effect._options[option_index].get("allow_cancel", true))
	# 任一选项声明必须答复时，不能跳过整个选择；不按效果名称推断。
	for option in effect._options:
		if not bool(option.get("allow_cancel", true)):
			return false
	return true

func _pause_choice_restore_conflict(effect:BaseEffect) -> void:
	# 付款监听若重入了别的等待/队列，不能用旧快照覆盖新工作；保持暂停交给真实恢复门。
	rt.runtime_guard.paused = true
	rt.runtime_guard.reason = "choice_restore_conflict"
	rt.guard_run = {"effect":effect}

func _restore_required_choice_wait(effect:BaseEffect, queue_before:Array, queue_index:int) -> bool:
	if not rt.mod_execution_origin._waiting_source_is_current(effect): return false
	if rt.runtime_guard.paused or rt.pub["waiting_selection"] != null or rt.pub["waiting_location"] != null or rt.pub["waiting_players"] != null:
		_pause_choice_restore_conflict(effect)
		return false
	var queue_without_effect:Array = queue_before.duplicate()
	queue_without_effect.erase(effect)
	# 只有付款期间没有改动其它队列成员时才恢复；不抹掉监听产生的新队列工作。
	if rt.pub["decision_queue"] != queue_without_effect:
		_pause_choice_restore_conflict(effect)
		return false
	var restored_index:int = clampi(queue_index, 0, rt.pub["decision_queue"].size())
	rt.pub["decision_queue"].insert(restored_index, effect)
	rt.pub["waiting_effect"] = effect
	return true
