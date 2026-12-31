extends RefCounted

## AI 前哨阶段部署选区规划（E01，纯只读）：
## 仅根据规则允许选择的区域粒度与公开/本方可见信息评估合法部署区域；
## 不偷看对手隐藏手牌、暗置事件分值或未来部署顺序，不消耗正式规则 RNG。

const EVALUATOR = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")

## 从宿主提供的合法战区列表中选出最优部署区域；只有一个合法选项时直接返回。
## 同分按区域稳定 ID（_area_id）决胜，保证确定性且不依赖随机洗牌。
static func pick_deploy_area(bot_id: int, areas: Array) -> BaseMapArea:
	if areas.is_empty():
		return null
	if areas.size() == 1:
		return areas[0] as BaseMapArea
	var data: Dictionary = GameDataManager.find_player_data(bot_id)
	var evaluated: Array = evaluate_areas(bot_id, data, areas)
	if evaluated.is_empty():
		return areas[0] as BaseMapArea
	return evaluated[0].area as BaseMapArea


## 返回按评分降序（同分按 area_id 升序）排列的候选评估列表，供测试与调试检查分项。
static func evaluate_areas(bot_id: int, data: Dictionary, areas: Array) -> Array:
	var my_magic: float = EVALUATOR._num(data.get("magic"), 0.0)
	var my_limit: float = EVALUATOR._num(GameData.player_magic_limit(bot_id), 99.0)
	var my_power: int = int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))
	var skill_limit: float = EVALUATOR._num(GameData.skill_zone_magic_limit, 8.0)
	var undeployed_rivals: int = _count_undeployed_rivals(bot_id)
	var can_afford_faceup: bool = EVALUATOR.has_affordable_hand_faceup(data, my_magic)
	var hand_power: int = _visible_hand_power_hint(data, my_magic)
	var my_est_power: int = my_power + hand_power

	var results: Array = []
	for raw in areas:
		var area := raw as BaseMapArea
		if area == null:
			continue
		var loc: BaseLocation = DeployRules.pick_location(area)
		if loc == null:
			continue
		var benefit: int = int((loc._benefit as BaseNumber).number) if loc._benefit is BaseNumber else 0
		var magic_gain: int = int((loc._magic as BaseNumber).number) if loc._magic is BaseNumber else 0
		var effective_gain: int = maxi(0, mini(magic_gain, int(floor(my_limit - my_magic)))) if is_finite(my_limit) else maxi(0, magic_gain)

		var public_event_score: int = 0
		var concealed_events: int = 0
		for ev in area._events:
			if ev is BaseEvent:
				if ev._is_concealed:
					concealed_events += 1
				elif ev._score is BaseNumber:
					public_event_score += int(round(float(ev._score.number) * 100.0))

		var base_score: int = int(round(float(area._score.number) * 100.0)) if area._score is BaseNumber else 0
		var rival_info: Dictionary = _observe_area_rivals(bot_id, area)
		var rival_count: int = int(rival_info.count)
		var max_rival_power: int = int(rival_info.max_power)
		var total_units: int = 0

		if area._score_need_win:
			# 争胜战场：评估战区奖池 + 公开事件 + 确定地利 - 对手威胁 - 未部署者风险
			var win_margin: int = (my_est_power + benefit) - max_rival_power
			if rival_count == 0:
				# 空战场：可稳妥占得高地利/奖池，但仍需注意仍有未部署对手的风险标记
				total_units += base_score + public_event_score + benefit * 35
				total_units -= undeployed_rivals * 10
			elif win_margin >= 0:
				# 面对可见对手有能力一战或反超
				total_units += int(base_score * 80 / 100) + public_event_score + benefit * 40 + win_margin * 12
			else:
				# 已有强敌且当前可见战力落后：大幅下调争胜预期，避免白送高战果战场
				total_units += int(base_score * 25 / 100) + public_event_score + benefit * 20 + win_margin * 20
			# 只有交战且无法明置时才需要展示手牌。
			if rival_count > 0 and not can_afford_faceup and not bool(data.get("is_magic_immune", false)):
				total_units -= 120
		else:
			# 非争胜区（魔术工房/侦察等）：保底收益稳定
			total_units += base_score + public_event_score + benefit * 20

		# 即刻魔力补给估值（考虑魔力上限截断与当前是否缺魔力）
		var mana_weight: int = 35
		if my_magic < skill_limit * 0.5 or not can_afford_faceup:
			mana_weight = 60
		elif my_magic >= skill_limit:
			mana_weight = 18
		total_units += effective_gain * mana_weight

		# 暗置事件只标不确定性，不猜测其正负分值，仅作轻微保守处理
		results.append({
			"area": area,
			"area_id": str(area._area_id),
			"score_units": total_units,
			"needs_win": bool(area._score_need_win),
			"benefit": benefit,
			"magic_gain": effective_gain,
			"rival_count": rival_count,
			"max_rival_power": max_rival_power,
			"undeployed_risk": undeployed_rivals,
			"concealed_events": concealed_events,
		})

	results.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.score_units) != int(b.score_units):
			return int(a.score_units) > int(b.score_units)
		return str(a.area_id) < str(b.area_id)
	)
	return results


static func _observe_area_rivals(bot_id: int, area: BaseMapArea) -> Dictionary:
	var count := 0
	var max_power := 0
	var public_seats: Array = EffectManager.get_player_order_ids()
	var self_rep: int = GameDataManager.represented_id(bot_id)
	for other in GameDataManager.get_board_player_ids():
		var other_id: int = int(other)
		if other_id == bot_id or GameDataManager.represented_id(other_id) == self_rep:
			continue
		var od: Dictionary = GameDataManager.get_player_data_readonly(other_id)
		if od.is_empty() or bool(od.get("is_out", false)):
			continue
		var oloc = od.get("location")
		if oloc != null and oloc.get_from() == area:
			count += 1
			if public_seats.has(other_id):
				var opwr: int = int(GetPlayerTotalPower.breakdown(other_id).get("total", 0))
				if opwr > max_power:
					max_power = opwr
	return {"count": count, "max_power": max_power}


static func _count_undeployed_rivals(bot_id: int) -> int:
	var count := 0
	var self_rep: int = GameDataManager.represented_id(bot_id)
	for pid in GameDataManager.get_active_player_ids():
		var other_id: int = int(pid)
		if other_id == bot_id or GameDataManager.represented_id(other_id) == self_rep:
			continue
		var od: Dictionary = GameDataManager.get_player_data_readonly(other_id)
		if od.is_empty() or bool(od.get("is_out", false)):
			continue
		if od.get("location") == null:
			count += 1
	return count


static func _visible_hand_power_hint(data: Dictionary, my_magic: float) -> int:
	var powers: Array[int] = []
	var immune: bool = bool(data.get("is_magic_immune", false))
	for card in RegularPlay.play_zone_cards(data):
		if card is BaseHandCard:
			var cost: float = RegularPlay.cost(card, data)
			if immune or cost <= my_magic:
				powers.append(int(card._power.number))
	powers.sort()
	powers.reverse()
	var total := 0
	for i in range(mini(2, powers.size())):
		total += powers[i]
	return total
