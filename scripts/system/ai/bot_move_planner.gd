extends RefCounted

## AI 常规移动候选与规划：复用到目标的稳定最短路报价，只产出可经权威复核的完整移动意图。
const Route = preload("res://scripts/system/move_route.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")

## 廉价初筛后参与“剩余可支付牌组”保守估算的最大目的地数量（不含“留在原地”基线）。
const MAX_MOVE_EVAL_DESTINATIONS := 2
const STAY_AREA_ID := "__stay__"

# 每次行动机会最多尝试一次主动常规移动，避免失败后反复重试。
static var _move_attempt_scope: String = ""

static func clear_attempts() -> void:
	_move_attempt_scope = ""

static func action_opportunity_seq(player_id: int) -> int:
	var phase: Dictionary = GameProgress.get_current_phase()
	var phase_name: String = str(phase.get("name", ""))
	if phase_name.is_empty():
		return 0
	var phase_mid: String = str(phase.get("mid", ""))
	var seq: int = 0
	for entry in GameLog.query({"phase": phase_name, "actor": player_id}, 0):
		var etype: String = str(entry.get("type", ""))
		if etype == "extra_action":
			seq += 1
			continue
		var tags = entry.get("tags", [])
		if tags is Array and tags.has("extra_action"):
			seq += 1
			continue
		if etype == "time_point" and not phase_mid.is_empty() and entry.get("object") == null:
			var tps = entry.get("data", {}).get("time_points", [])
			if tps is Array and tps.has(phase_mid):
				seq += 1
	return seq

static func opportunity_scope(player_id: int) -> String:
	return "%d:%d:%d:%d:%d" % [GameProgress.current_round, GameProgress.current_phase_index, GameProgress.current_phase_player_index, action_opportunity_seq(player_id), player_id]

static func get_attempt_scope() -> String:
	return _move_attempt_scope

static func set_attempt_scope(scope: String) -> void:
	_move_attempt_scope = scope

static func mark_attempted(player_id: int) -> void:
	_move_attempt_scope = opportunity_scope(player_id)

static func has_attempted(player_id: int) -> bool:
	return _move_attempt_scope == opportunity_scope(player_id)

## 列出当前座位所有可支付、可落位的目标及对应最优路线（已按总费用、步数、稳定边 ID 决胜）。
static func available_moves(player_id: int, context: Variant) -> Array:
	var data: Dictionary = GameDataManager.find_player_data(player_id)
	if data.is_empty() or bool(data.get("is_out", false)): return []
	var start := AreaActionRules.current_area(data)
	if start == null or not SetLocation.current_map_location(data.get("location")): return []
	var graph := Route.build_graph(data, start)
	var best := Route.shortest_paths(graph, start._area_id, {}, false)
	var result := []
	for area in MapData.areas:
		if area == start or not best.has(area._area_id): continue
		var quote := AreaActionRules.move_quote(player_id, area, context, best[area._area_id].edges)
		if not quote.ok: continue
		result.append({
			"origin": quote.origin,
			"target": quote.target,
			"landing": quote.seat,
			"edges": quote.edges.duplicate(),
			"cost": quote.cost,
		})
	return result


## 战术评估是否移动：仅在目标区域综合效用明显优于当前站位且留足出牌余量时返回合法移动意图；
## 无可行路线或留在原地更优时返回空字典，确保 AI 绝不卡死在移动决策。
static func choose_move(player_id: int, context: Variant, max_destinations: int = MAX_MOVE_EVAL_DESTINATIONS) -> Dictionary:
	if has_attempted(player_id): return {}
	var evaluated: Array = evaluate_moves(player_id, context, max_destinations)
	if evaluated.is_empty(): return {}
	var best: Dictionary = evaluated[0]
	if bool(best.get("stay", true)):
		return {}
	return best.get("intent", {})


## 只读评估“留在原地”与最多 max_destinations 个经廉价初筛的高价值目的地。
## 禁止临时改写玩家真实位置：假设落点下仅基于剩余魔力与目标区公开属性做保守的可支付牌组估算。
static func evaluate_moves(player_id: int, context: Variant, max_destinations: int = MAX_MOVE_EVAL_DESTINATIONS) -> Array:
	var candidates := available_moves(player_id, context)
	var data: Dictionary = GameDataManager.find_player_data(player_id)
	if data.is_empty() or bool(data.get("is_out", false)): return []
	var current_area := AreaActionRules.current_area(data)
	if current_area == null: return []
	# 已交战或常规出牌已完成时不主动常规移动；非有效行动阶段也由 move_quote 拒绝。
	if RegularPlay.completed(player_id): return []
	# 当前站位若由部署获得有效席位地利，离开会失去该地利；常规移动落点按规则不提供席位地利。
	var current_benefit: int = GetEffectiveLocationBenefit.new().exec(player_id)
	var magic_num: float = float(data.magic.number) if data.get("magic") is BaseNumber else 0.0
	var immune: bool = bool(data.get("is_magic_immune", false))
	var my_base_power: int = int(data.power.number) + int(data.total_power_bonus.number) if data.get("power") is BaseNumber and data.get("total_power_bonus") is BaseNumber else 0
	var stay_hand := _estimate_affordable_play_summary(player_id, data, magic_num, immune, bool(current_area._score_need_win))
	var stay_units: int = _area_score_units(player_id, current_area, current_benefit) + int(stay_hand.play_bonus_units)
	var stay_entry := {
		"stay": true,
		"area_id": str(current_area._area_id),
		"intent": {},
		"cost": 0,
		"after_magic": magic_num,
		"lost_benefit": 0,
		"score_units": stay_units,
		"gain_units": 0,
		"hand_summary": stay_hand,
	}
	if candidates.is_empty():
		return [stay_entry]

	# 第一步：廉价初筛，按粗略收益降序挑选前 max_destinations 个目的地。
	var base_stay_area_units: int = _area_score_units(player_id, current_area, current_benefit)
	var rough: Array = []
	for intent in candidates:
		var eff_cost: int = 0 if immune else int(intent.cost)
		var rough_gain: int = _area_score_units(player_id, intent.target, 0) - base_stay_area_units - eff_cost * 85
		rough.append({"intent": intent, "eff_cost": eff_cost, "rough_gain": rough_gain})
	rough.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.rough_gain) != int(b.rough_gain):
			return int(a.rough_gain) > int(b.rough_gain)
		return _better_intent(a.intent, b.intent)
	)
	var keep_n: int = maxi(0, mini(max_destinations, rough.size()))
	var options: Array = [stay_entry]
	for i in range(keep_n):
		var item: Dictionary = rough[i]
		var intent: Dictionary = item.intent
		var cost: int = int(intent.cost)
		var eff_cost: int = int(item.eff_cost)
		var after_magic: float = magic_num if immune else magic_num - float(cost)
		var target_area: BaseMapArea = intent.target
		var hand_est := _estimate_affordable_play_summary(player_id, data, after_magic, immune, bool(target_area._score_need_win))
		# 扣费后若将在目的地交战却无法明置，计入展示手牌的惩罚；
		# 免费移动（eff_cost == 0）不扣魔力代价，仅比较地利丢失与区域收益。
		var target_area_units: int = _area_score_units(player_id, target_area, 0)
		var penalty_units: int = eff_cost * 85
		if target_area._score_need_win and not bool(hand_est.can_play_faceup) and not immune and Evaluator.rival_count_in_area(player_id, target_area) > 0:
			penalty_units += 160
		var target_units: int = target_area_units + int(hand_est.play_bonus_units) - penalty_units
		var gain: int = target_units - stay_units
		options.append({
			"stay": false,
			"area_id": str(target_area._area_id),
			"intent": intent,
			"cost": cost,
			"after_magic": after_magic,
			"lost_benefit": current_benefit,
			"score_units": target_units,
			"gain_units": gain,
			"hand_summary": hand_est,
			"base_power": my_base_power,
		})

	options.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.score_units) != int(b.score_units):
			return int(a.score_units) > int(b.score_units)
		# 同分优先留在原地，避免局面未变时无意义往返
		if bool(a.stay) != bool(b.stay):
			return bool(a.stay)
		if not bool(a.stay) and not bool(b.stay):
			return _better_intent(a.intent, b.intent)
		return str(a.area_id) < str(b.area_id)
	)
	return options


## 只读估算某魔力预算下，当前可见候选牌中可支付的最强 2 张组合威力（不改变真实位置/手牌）。
static func _estimate_affordable_play_summary(player_id: int, data: Dictionary, magic_budget: float, immune: bool, target_needs_win: bool) -> Dictionary:
	var cands: Array = RegularPlay.candidates(player_id)
	var affordable_faceup: Array = []
	var can_play_faceup := false
	var skill_limit: float = float(GameData.skill_zone_magic_limit.number) if GameData.skill_zone_magic_limit is BaseNumber else 8.0
	var ignore_skill_limit: bool = immune or bool(data.get("ignore_skill_zone_magic_limit", false)) or magic_budget >= skill_limit
	for card in cands:
		if not (card is BaseHandCard):
			continue
		var in_play: bool = RegularPlay.in_play_zone(data, card)
		if not in_play and not ignore_skill_limit and not (card is BaseSkill and card._ignore_limit):
			continue
		if card is BaseSkill and not card._is_awakened:
			continue
		var cost: float = 0.0 if immune else RegularPlay.cost(card, data)
		if cost <= magic_budget:
			can_play_faceup = true
			affordable_faceup.append({"cost": cost, "power": maxi(0, int(card._power.number))})
	# 贪心选取费用可行且威力最高的至多 2 张（保守估算，不触发效果/真名）
	affordable_faceup.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.power) != int(b.power):
			return int(a.power) > int(b.power)
		return float(a.cost) < float(b.cost)
	)
	var rem: float = magic_budget
	var best_power: int = 0
	var picked: int = 0
	for item in affordable_faceup:
		if picked >= 2:
			break
		var c: float = float(item.cost)
		if immune or c <= rem:
			best_power += int(item.power)
			if not immune:
				rem -= c
			picked += 1
	# 争胜区放大可用手牌战力的折算系数，非争胜区系数较低（反映“扣费后打不出关键牌”的机会成本）
	var weight: int = 12 if target_needs_win else 2
	return {
		"can_play_faceup": can_play_faceup,
		"affordable_count": affordable_faceup.size(),
		"best_power": best_power,
		"play_bonus_units": best_power * weight,
	}


# 用百分位整数（1 战果 = 100 单位）计算精确全序收益，避免浮点容差破坏传递性。
static func relocation_value(player_id: int, location: BaseLocation) -> int:
	var target := location.get_from() as BaseMapArea
	if target == null:
		return 0
	var data := GameDataManager.find_player_data(player_id)
	var area := AreaActionRules.current_area(data)
	if area == null or area == target:
		return 0
	var benefit: int = GetEffectiveLocationBenefit.new().exec(player_id)
	return _area_score_units(player_id, target, 0) - _area_score_units(player_id, area, benefit)


static func _area_score_units(player_id: int, area: BaseMapArea, effective_benefit: int) -> int:
	var event_score: int = 0
	for ev in area._events:
		if ev is BaseEvent and not ev._is_concealed and ev._score is BaseNumber:
			event_score += int(round(float(ev._score.number) * 100.0))
	var rivals: int = Evaluator.rival_count_in_area(player_id, area)
	var base_score: int = int(round(float(area._score.number) * 100.0)) if area._score is BaseNumber else 0
	var value: int = event_score
	if area._score_need_win:
		# 需争胜区域：有对手时计竞争战果，无对手时计基本驻防期望
		value += int(base_score * (75 if rivals > 0 else 35) / 100)
	else:
		# 非争胜区域：直接按战区印刷/当前战果估值
		value += base_score
	value += effective_benefit * 25
	return value


static func _better_intent(a: Dictionary, b: Dictionary) -> bool:
	if Route.better_record({"cost":a.cost, "steps":a.edges.size(), "edges":a.edges}, {"cost":b.cost, "steps":b.edges.size(), "edges":b.edges}):
		return true
	if a.cost == b.cost and a.edges == b.edges:
		return str(a.target._area_id) < str(b.target._area_id)
	return false


static func move_succeeded(outcome: Variant, data: Dictionary, intent: Dictionary) -> bool:
	var landed: BaseLocation = data.get("location") as BaseLocation
	return outcome == true or (outcome == null and landed != intent.origin and landed == intent.landing)


static func execute_move(player_id: int, context: Variant) -> bool:
	var intent: Dictionary = choose_move(player_id, context)
	if intent.is_empty(): return false
	mark_attempted(player_id)
	var data: Dictionary = GameDataManager.find_player_data(player_id)
	return move_succeeded(MatchCommands.new().move(intent, player_id, context), data, intent)
