extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func can_manual_activate(effect:BaseEffect, player_id:int) -> bool:
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return false
	if effect == null or !effect._is_manual:
		return false
	if player_id < 0 or effect._trigger_player_id != player_id:
		return false
	if rt.pub["waiting_effect"] != null or rt.pub["waiting_selection"] != null or rt.pub["waiting_location"] != null or rt.pub["waiting_players"] != null:
		return false
	if !rt.mod_matching_filter.card_state_allows(effect):
		return false
	# 选项全都不可用（前置条件不满足/次数耗尽）时不询问：这条能力此刻没有可做的事，
	# 进入询问只会让玩家点开一个什么都选不了的窗口
	if effect.has_options() and !rt.mod_option_rules.has_available_options(effect):
		return false
	if !rt.mod_payment.can_pay_effect_cost(effect):
		return false
	return !rt.mod_matching_filter.get_matched_time_points(effect).is_empty()

func has_manual_activation(player_id:int) -> bool:
	return not manual_activations(player_id).is_empty()

func manual_activations(player_id:int) -> Array:
	var result:Array = []
	if player_id < 0:
		return result
	for effect in rt.pub["effect_pool"]:
		if not (effect is BaseEffect) or not effect._is_manual:
			continue
		if can_manual_activate(effect, player_id):
			result.append(effect)
	return result

func request_manual_activation(effect:BaseEffect, player_id:int) -> bool:
	var origin:Dictionary = rt.mod_execution_origin._capture_wait_origin(effect, effect.runtime_context() if effect != null else null)
	if origin.is_empty(): return false
	if !can_manual_activate(effect, player_id):
		return false
	if not rt.mod_guard_transactions._begin_guard_transaction(effect): return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	rt.pub["_waiting_origins"][effect] = origin
	rt.pub["matched_time_points"][effect] = rt.mod_matching_filter.get_matched_time_points(effect)
	effect.set_trigger_time_points(rt.pub["matched_time_points"][effect].duplicate())
	#新的一次主动请求不是同一批次里的自动重触发。
	rt.pub["resolved_effects"].erase(effect)
	if !rt.pub["decision_queue"].has(effect):
		rt.pub["decision_queue"].append(effect)
		rt.mod_matching_filter.sort_by_turn_order(rt.pub["decision_queue"])
	if !rt.pub["is_running"]:
		rt.mod_pipeline_runner.run_pipeline()
	return rt.mod_execution_origin._wait_origin_is_current(origin) and rt.mod_guard_transactions._guard_audit_confirmed(effect) and rt.mod_execution_origin._wait_origin_is_current(origin)

func submit_active_choice(effect:BaseEffect, should_activate:bool) -> bool:
	if not rt.mod_execution_origin._waiting_source_is_current(effect):
		rt.mod_execution_origin._discard_exact_wait(effect)
		return false
	var origin:Dictionary = rt.pub["_waiting_origins"][effect]
	if effect == null or rt.pub["waiting_effect"] != effect:
		return false
	if !should_activate and !rt.mod_choice_submissions.choice_allows_cancel(effect):
		return false
	if should_activate and effect.has_options() and !rt.mod_choice_submissions.choice_allows_cancel(effect) and effect._chosen_selection.is_empty() and rt.pub["_pending_selection_choice"].get(effect, {}).is_empty():
		return false
	var session:RefCounted = rt.mod_payment._payment_session_token()
	if should_activate:
		if not rt.mod_guard_transactions._begin_guard_transaction(effect): return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	# 支付前必须摘等待；成功路径的队列/等待/支付/入池顺序保持不变。
	rt.pub["decision_queue"].erase(effect)
	rt.pub["waiting_effect"] = null
	if !should_activate:
		if !ActivateEffect.reject_registration(effect):
			rt.mod_choice_submissions._pause_choice_restore_conflict(effect)
			return false
		#拒绝在本窗口内即放弃：这里必须记一笔，否则 run_pipeline 会立刻把同一个自动效果
		#重新收进决策队列，"拒绝→重问"无限循环，整局卡死（实测：一个没有效果体的空壳效果
		#在战斗阶段能把对局永久卡在第2回合）。窗口轮转由 reset_phase_window_settlements 统一清理，
		#与纯被动效果"窗口内只结算一次"同一口径；玩家之后主动请求会 erase 掉这笔记录（见
		#request_manual_activation），所以拒绝不封死再次发动的机会
		rt.pub["resolved_effects"][effect] = "declined"
	if should_activate:
		# 只有付款完成才发动；待续不推进，拒绝取消本次（包括必须答复的选择）。
		var payment:Dictionary = rt.mod_payment.pay_effect_cost_result(effect)
		if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
		if payment.status != rt.mod_payment.PAYMENT_COMPLETED:
			if payment.status == rt.mod_payment.PAYMENT_PENDING: return false
			if session != rt.mod_payment._payment_session_token(): return false
			if !ActivateEffect.reject_registration(effect):
				rt.mod_choice_submissions._pause_choice_restore_conflict(effect)
				return false
			rt.pub["_pending_selection_choice"].erase(effect)
			rt.pub["resolved_effects"][effect] = "declined"
			if !rt.pub["is_running"]: rt.mod_pipeline_runner.run_pipeline()
			return false
		var paid_selection:Dictionary = rt.pub["_pending_selection_choice"].get(effect, {})
		if not paid_selection.is_empty(): rt.mod_option_rules.record_selection_usage(effect, paid_selection)
		rt.pub["_pending_selection_choice"].erase(effect)
		ActivateEffect.accept_registration(effect)
		#主动发动成功后按效果声明决定是否暴露来源牌。
		#这里是主动发动的唯一确认入口：手动效果（紫框/令咒）与阶段能力弹窗询问
		#（drain_decision_queue 设 waiting_effect）都经它确认；在弹窗里选不发动不暴露。
		#只是展示：不改明暗、不加威力（用户 2026-10-18 定），暗置牌发动后仍是暗置。
		var active_source = effect.from.get_ref() if effect.from is WeakRef else effect.from
		if active_source is BaseCard:
			if effect._reveal_source_on_effect:
				active_source.mark_revealed()
			#使用卡牌（含发动【被动/XX阶段】等主动/可选能力）时，若牌面带【真名解放】等词条须同步结算；
			#纯被动效果不经本入口确认，不视为使用卡牌（规则主参考：docs/rules/FAQ.md《使用卡牌与打出卡牌》）。
			if not (active_source as BaseCard)._keywords.is_empty():
				var keyword_applied = preload("res://scripts/system/operation_router.gd").exec_registered(
					"apply_card_keywords", [active_source, effect._trigger_player_id, origin.get("context")], origin.get("context")
				)
				if typeof(keyword_applied) != TYPE_BOOL or not keyword_applied:
					return false
				if not rt.mod_execution_origin._wait_origin_is_current(origin):
					return false
		rt.mod_pipeline_runner.add_to_activation_pool(effect)
	if !rt.pub["is_running"]:
		rt.mod_pipeline_runner.run_pipeline()
	return rt.mod_execution_origin._wait_origin_is_current(origin) and rt.mod_guard_transactions._guard_audit_confirmed(effect) and rt.mod_execution_origin._wait_origin_is_current(origin)

func submit_option_choice(effect:BaseEffect, selection) -> bool:
	if not rt.mod_execution_origin._waiting_source_is_current(effect):
		rt.mod_execution_origin._discard_exact_wait(effect)
		return false
	var origin:Dictionary = rt.pub["_waiting_origins"][effect]
	if effect == null or rt.pub["waiting_effect"] != effect:
		return false
	var selection_dict:Dictionary = {}
	if selection is Array:
		for idx in selection:
			selection_dict[idx] = selection_dict.get(idx, 0) + 1
	elif selection is Dictionary:
		selection_dict = selection
	else:
		return submit_active_choice(effect, false)
	if selection_dict.is_empty() and !rt.mod_choice_submissions.choice_allows_cancel(effect):
		return false
	if !rt.mod_option_rules.validate_selection(effect, selection_dict):
		return submit_active_choice(effect, false)
	#发动条件先于任何延迟选择、用量记录和资源支付；失败按放弃处理，提示由数据声明。
	if !rt.mod_option_rules._option_activation_requirements_met(effect, selection_dict):
		return submit_active_choice(effect, false)
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	if not rt.mod_guard_transactions._begin_guard_transaction(effect): return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	#选玩家必须排在选牌之前：同一个选项可以声明"选玩家 + 选那名玩家的牌"，
	#选牌要拿 _selected_player 去定位来源区，顺序反了会先停下等选牌却没有目标。
	#只声明其中一项时另一项判为 -1，顺序调整对既有卡没有影响
	var player_option = rt.mod_choice_queries._option_requiring_player_selection(effect, selection_dict)
	if player_option != -1:
		var candidates:Array = rt.mod_choice_queries.get_player_selection_candidates(effect._options[player_option].get("select_players", {}), effect)
		if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
		rt.pub["decision_queue"].erase(effect)
		rt.pub["waiting_effect"] = null
		rt.pub["waiting_players"] = effect
		rt.pub["_pending_player_choice"][effect] = {"selection": selection_dict.duplicate(), "option": player_option, "candidates":candidates, "origin":origin}
		return true
	#选中的选项还要求玩家挑具体牌张时，先停下等挑牌：
	#此刻刻意不记用量也不扣来源资源，玩家取消挑牌时等于"这个效果没发动"，不会白扣
	var selection_option = rt.mod_choice_queries._option_requiring_card_selection(effect, selection_dict)
	if selection_option != -1:
		rt.pub["decision_queue"].erase(effect)
		rt.pub["waiting_effect"] = null
		rt.pub["waiting_selection"] = effect
		rt.pub["_waiting_selection_option"] = selection_option
		rt.pub["_pending_selection_choice"][effect] = selection_dict
		return true
	var location_option = rt.mod_choice_queries._option_requiring_location_selection(effect, selection_dict)
	if location_option != -1:
		rt.pub["decision_queue"].erase(effect)
		rt.pub["waiting_effect"] = null
		rt.pub["waiting_location"] = effect
		rt.pub["_pending_location_choice"][effect] = {"selection": selection_dict.duplicate(), "option": location_option, "origin":origin}
		return true
	# 选择先暂存；支付完成之前不扣来源层数、不记用量/option_used。
	rt.pub["_pending_selection_choice"][effect] = selection_dict.duplicate()
	return submit_active_choice(effect, true)
