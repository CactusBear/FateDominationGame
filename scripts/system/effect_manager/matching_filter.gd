extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func _first_settlement_of_phase_windows(effect:BaseEffect, matched:Array) -> Array:
	var result:Array = []
	var settled:Array = rt.pub["settled_phase_windows"].get(effect, [])
	for tp in matched:
		var point := str(tp)
		if !TimePointChecker.is_persistent_player_window(point):
			result.append(tp)
			continue
		if settled.has(point):
			continue
		settled.append(point)
		result.append(tp)
	if !settled.is_empty():
		rt.pub["settled_phase_windows"][effect] = settled
	return result

func reset_phase_window_settlements() -> void:
	rt.pub["settled_phase_windows"].clear()

func ability_is_disabled(effect:BaseEffect) -> bool:
	if AbilityRestrictions.is_disabled(effect):
		return true
	if effect == null:
		return true
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	if not (owner is BaseHandCard):
		return false
	if not owner._attributes.has(Attributes.NOBLE_PHANTASM):
		return false
	var has_phase_window:bool = false
	for phase in GameProgress.phases:
		for prefix in [TimePoints.SELF_PREFIX, TimePoints.OTHERS_PREFIX, ""]:
			if effect._time_points.has(prefix + str(phase["mid"])):
				has_phase_window = true
	if not has_phase_window:
		return false
	return BoardHasEffect.new().exec(ForbidNoblePhantasmEffect.EFFECT_NAME)

func _hidden_passive_source(effect:BaseEffect):
	if effect == null or effect._is_manual or effect._need_activate or not effect._is_pure_passive:
		return null
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	if not owner is BaseCard:
		return null
	var card:BaseCard = owner
	if card._is_revealed:
		return null
	var hidden:bool = card._is_concealed or card is BaseSkill
	if not hidden:
		#手牌与牌库里的牌对他人不可见，与明暗无关；按真实区判定，不按名字猜
		var owner_id:int = CardZones.owner_of(card)
		if owner_id >= 0:
			var pl:Dictionary = GameData.player_data_library.get(owner_id, {})
			hidden = (pl.get("hand_cards", []) as Array).has(card) or (pl.get("deck", []) as Array).has(card)
	if not hidden:
		return null
	return card

func _show_changed_hidden_passive(effect:BaseEffect) -> void:
	var card = _hidden_passive_source(effect)
	if card == null:
		return
	ShowCards.new().exec([card], [], "展示")
	card.mark_revealed()

func card_state_allows(effect:BaseEffect) -> bool:
	if ability_is_disabled(effect):
		return false
	#声明了每局限一次的效果，本局已经触发过就不再进决断队列
	if effect._once_per_game and rt.mod_payment.is_effect_used_once(effect):
		return false
	#被禁用的效果、以及所属卡牌已失去文字时，效果不结算（效果本身保留，恢复后照常生效）
	if effect._disabled:
		return false
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	if owner is BaseCard and (owner as BaseCard)._text_disabled:
		return false
	#buff 的激活状态是它自身声明的（is_active:false 表示"条件满足才点亮"），
	#未激活时它身上的效果不结算。口径与 PlayerBuffsHaveEffect / BoardHasEffect /
	#MapAreaHasEffect 这几个查询入口一致：效果仍留在池里，点亮后照常参与结算。
	#缺这一条时"执行者""天之衣""黑泥""被污染的圣杯"在未激活状态下就已经生效
	if owner is BaseSkill and not owner._is_awakened:
		return false
	if owner is BaseBuff and !(owner as BaseBuff)._is_active:
		return false
	if owner is BaseBuff and owner._values.has("bound_upgrade_skill"):
		var master = GameDataManager.get_player_data(effect._trigger_player_id).get("master")
		var unlocked:bool = false
		if master is BaseMaster:
			for skill in master._upgrade_skill:
				if skill._name == str(owner._values.bound_upgrade_skill) and skill._is_awakened:
					unlocked = true
		if not unlocked:
			return false
	# 事件没有激活概念：正面允许，暗置须由效果显式声明；前述门仍优先。
	if owner is BaseEvent:
		#规则书149：隐藏事件/局势的纯被动满足条件即结算（展示于执行后按真实变化决定，见 _finish_effect）
		if effect._is_pure_passive and not effect._is_manual and not effect._need_activate:
			return true
		return not owner._is_concealed or effect._allow_while_concealed
	if !effect._need_activate:
		return true
	if owner is BaseHandCard:
		return (owner as BaseHandCard)._is_activating
	return true

func get_matched_time_points(effect:BaseEffect) -> Array:
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return []
	var pl_data:Dictionary = GameDataManager.find_player_data(effect._trigger_player_id)
	if pl_data.is_empty(): return []
	# 效果可见时点一律按效果主人视角查全局时点库；旧表仍在写，但读侧不再用它
	var current_tps:Array = TimePointChecker.shadow_visible_time_points(effect._trigger_player_id)
	if effect._is_manual:
		#事件时点会被 start_effect 消耗；持续窗口按当前阶段/行动者重建，
		#只用于手动查询，不重派自动效果，也不恢复已消耗的事件时点。
		current_tps = current_tps.duplicate()
		var phase = GameProgress.get_current_phase()
		for phase_data in GameProgress.phases:
			for prefix in [TimePoints.SELF_PREFIX, TimePoints.OTHERS_PREFIX]:
				rt.mod_time_point_dispatch.erase_all(current_tps, prefix + str(phase_data["mid"]))
		for tp in [TimePoints.CLIMAX, TimePoints.NON_CLIMAX]:
			for prefix in [TimePoints.SELF_PREFIX, TimePoints.OTHERS_PREFIX]:
				rt.mod_time_point_dispatch.erase_all(current_tps, prefix + str(tp))
		if not phase.is_empty() and GameProgress.current_player_id >= 0:
			var is_self:bool = effect._trigger_player_id == GameProgress.current_player_id
			var prefix = TimePoints.SELF_PREFIX if is_self else TimePoints.OTHERS_PREFIX
			#行动者视为处于的阶段（phase_as）决定窗口：与 next_player_in_phase 派发的窗口同一口径。
			#全局阶段时点表（库内阶段条目）只含实际阶段，所以被映射出来的阶段不再要求在其中
			var mids:Array = GameProgress.effective_phase_mids(GameProgress.current_player_id)
			for tp in mids:
				current_tps.append(prefix + str(tp))
			var round_tp = TimePoints.CLIMAX if GameProgress.is_climax_round() else TimePoints.NON_CLIMAX
			if TimePointChecker.phase_point_names().has(round_tp):
				current_tps.append(prefix + str(round_tp))
	var closed = rt.pub["closed_time_points"].get(effect._trigger_player_id, []) as Array
	var matched:Array = []
	for tp in effect._time_points:
		if closed.has(tp):
			if effect._time_points_require_all:
				return []
			continue
		if current_tps.has(tp):
			if !matched.has(tp):
				matched.append(tp)
		elif effect._time_points_require_all:
			return []
	return matched

func sort_by_turn_order(effects:Array):
	var order = rt.mod_option_rules.get_player_order_ids()
	effects.sort_custom(func(a:BaseEffect, b:BaseEffect):
		var a_index = order.find(a._trigger_player_id)
		var b_index = order.find(b._trigger_player_id)
		if a_index != b_index:
			return a_index < b_index
		if a._priority != b._priority:
			return a._priority < b._priority
		return rt.pub["effect_pool"].find(a) < rt.pub["effect_pool"].find(b)
	)

func sort_by_priority(effects:Array):
	var order = rt.mod_option_rules.get_player_order_ids()
	effects.sort_custom(func(a:BaseEffect, b:BaseEffect):
		if a._priority != b._priority:
			return a._priority < b._priority
		var a_index = order.find(a._trigger_player_id)
		var b_index = order.find(b._trigger_player_id)
		if a_index != b_index:
			return a_index < b_index
		return rt.pub["effect_pool"].find(a) < rt.pub["effect_pool"].find(b)
	)
