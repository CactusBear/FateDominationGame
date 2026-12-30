extends RefCounted

## AI 战术效用评估器（纯只读启发层，不改写任何规则状态、不写死具体角色或卡名）：
## 1. 基于交战、争胜区域与当局高潮日程识别当前争夺态势；
## 2. 为常规出牌组合计入战力边际收益、魔力消耗、一次性技能区底牌消耗与早期首次真名解放暴露代价；
## 3. 提供与 evaluate_group 严格数学可采纳（Admissible）的分支定界上界，保证 GroupSearch 剪枝既快又不丢最优解；
## 4. 为令咒主动充魔与可选阶段主动能力提供态势门控，避免第 1 回合无脑全员烧令咒+裸开真名。

const MANA_UNIT_COST := 0.30
const SKILL_ZONE_CARD_COST := 1.6
const HIGH_COST_NOBLE_EXTRA := 2.2
const HIGH_COST_THRESHOLD := 6.0
const ScoreEstimator = preload("res://scripts/system/ai/bot_score_estimator.gd")
const BattleScoring = preload("res://scripts/system/global/battle_scoring.gd")
const Gate = preload("res://scripts/system/ai/bot_action_gate.gd")
const EvalContext = preload("res://scripts/system/ai/bot_eval_context.gd")




## 公开局面观察与上下文构建委托给 bot_eval_context.gd，保持原调用接口不变。
static func build_context(bot_id: int, pl_data: Dictionary, round_id: int, baseline_power: int) -> Dictionary:
	return EvalContext.build_context(bot_id, pl_data, round_id, baseline_power)


## 轻量评估输入签名委托给 bot_eval_context.gd。
static func eval_input_signature(bot_id: int, pl_data: Dictionary, round_id: int, baseline_power: int) -> Array:
	return EvalContext.eval_input_signature(bot_id, pl_data, round_id, baseline_power)


static func capture_candidate(card: BaseHandCard, data: Dictionary) -> Dictionary:
	return {
		"cost": RegularPlay.cost(card, data),
		"raw_cost": float(card._cost.number),
		"is_hand_card": true,
		"in_play_zone": RegularPlay.in_play_zone(data, card),
		"reveals_true_name": card_reveals_true_name(card),
	}

static func _card_penalty(is_hand_card: bool, cost: float, in_play_zone: bool, raw_cost: float, immune: bool) -> float:
	var penalty: float = 0.0
	if not immune and is_hand_card:
		penalty += cost * MANA_UNIT_COST
	if not in_play_zone:
		penalty += SKILL_ZONE_CARD_COST
		if raw_cost >= HIGH_COST_THRESHOLD:
			penalty += HIGH_COST_NOBLE_EXTRA
	return penalty

static func evaluate_group_plain(ctx: Dictionary, total_power: float, indices: Array, flags: Array, card_info: Array) -> float:
	if total_power <= -1e15:
		return -INF
	if bool(ctx.get("use_score_core", false)):
		var area_spec: Dictionary = ctx.get("area_spec", {})
		var base_powers: Dictionary = ctx.get("baseline_powers", {}).duplicate()
		var bot_id: int = int(ctx.get("bot_id", -1))
		base_powers[bot_id] = int(round(total_power))
		var rules: Dictionary = ctx.get("battle_scoring", BattleScoring.STANDARD)
		var outcome: Dictionary = ScoreEstimator.estimate_area_outcome(area_spec, base_powers, rules, bot_id)
		if bool(outcome.get("ok", false)):
			var delta: Dictionary = _resource_delta_plain(ctx, indices, flags, card_info)
			var cost_bd: Dictionary = ScoreEstimator.compute_resource_cost(delta, _strategy_weights())
			# 保留微弱战力 tiebreak（不超过 0.01/点）使同分胜负且同代价时倾向合理威力，但不破坏净战果量纲。
			var score_val: float = float(outcome.get("my_gain", 0)) - float(cost_bd.get("total_cost", 0.0))
			var margin_bonus: float = clampf(total_power, 0.0, 200.0) * 0.001
			return score_val + margin_bonus
	return _power_utility(ctx, total_power) - prefix_penalty_plain(ctx, indices, flags, card_info)

static func evaluate_upper_bound_plain(ctx: Dictionary, max_possible_power: float, indices: Array, flags: Array, card_info: Array) -> float:
	if max_possible_power == INF:
		return INF
	if bool(ctx.get("use_score_core", false)):
		var area_spec: Dictionary = ctx.get("area_spec", {})
		var override_mode: String = str(area_spec.get("override_mode", ""))
		var excluded: Array = area_spec.get("excluded_ids", [])
		var bot_id: int = int(ctx.get("bot_id", -1))
		# 若存在特殊判胜覆盖或自身被排除，战果对威力可能非单调，保守返回 INF 不剪枝。
		if override_mode != "" or excluded.has(bot_id):
			return INF
		var max_powers: Dictionary = ctx.get("baseline_powers", {}).duplicate()
		max_powers[bot_id] = int(round(max_possible_power))
		var rules: Dictionary = ctx.get("battle_scoring", BattleScoring.STANDARD)
		var outcome: Dictionary = ScoreEstimator.estimate_area_outcome(area_spec, max_powers, rules, bot_id)
		if not bool(outcome.get("ok", false)):
			return INF
		var delta: Dictionary = _resource_delta_plain(ctx, indices, flags, card_info)
		var cost_bd: Dictionary = ScoreEstimator.compute_resource_cost(delta, _strategy_weights())
		var max_bonus: float = clampf(max_possible_power, 0.0, 200.0) * 0.001
		return float(outcome.get("my_gain", 0)) - float(cost_bd.get("total_cost", 0.0)) + max_bonus
	return _power_utility(ctx, max_possible_power) - prefix_penalty_plain(ctx, indices, flags, card_info)

static func explain_group_plain(ctx: Dictionary, total_power: float, indices: Array, flags: Array, card_info: Array, meta: Dictionary = {}) -> Dictionary:
	var delta: Dictionary = _resource_delta_plain(ctx, indices, flags, card_info)
	var cost_bd: Dictionary = ScoreEstimator.compute_resource_cost(delta, _strategy_weights())
	if bool(ctx.get("use_score_core", false)):
		var bot_id: int = int(ctx.get("bot_id", -1))
		var area_spec: Dictionary = ctx.get("area_spec", {})
		var rules: Dictionary = ctx.get("battle_scoring", BattleScoring.STANDARD)
		var base_powers: Dictionary = ctx.get("baseline_powers", {}).duplicate()
		base_powers[bot_id] = int(round(total_power))
		var press_powers: Dictionary = ctx.get("pressure_powers", {}).duplicate()
		press_powers[bot_id] = int(round(total_power))
		var b_out: Dictionary = ScoreEstimator.estimate_area_outcome(area_spec, base_powers, rules, bot_id)
		var p_out: Dictionary = ScoreEstimator.estimate_area_outcome(area_spec, press_powers, rules, bot_id)
		return ScoreEstimator.explain_score(b_out, p_out, cost_bd, meta)
	return {
		"baseline_scenario": "fallback",
		"pressure_scenario": "fallback",
		"outcome_type": "fallback",
		"expected_score": _power_utility(ctx, total_power),
		"pressure_score": 0.0,
		"net_resource_cost": float(cost_bd.get("net_resource_cost", 0.0)),
		"reveal_cost": float(cost_bd.get("reveal_cost", 0.0)),
		"total_score": _power_utility(ctx, total_power) - prefix_penalty_plain(ctx, indices, flags, card_info),
		"degraded": true,
		"degrade_reasons": ["score_core_unavailable"],
		"nodes": int(meta.get("nodes", 0)),
		"path": str(meta.get("path", "")),
	}

static func _strategy_weights() -> Dictionary:
	return {
		"mana_unit": MANA_UNIT_COST,
		"skill_zone_card": SKILL_ZONE_CARD_COST,
		"high_cost_noble_extra": HIGH_COST_NOBLE_EXTRA,
		"high_cost_threshold": HIGH_COST_THRESHOLD,
	}

static func _resource_delta_plain(ctx: Dictionary, indices: Array, flags: Array, card_info: Array) -> Dictionary:
	var immune: bool = bool(ctx.get("is_magic_immune", false))
	var already_released: bool = bool(ctx.get("already_released", false))
	var play_mana: float = 0.0
	var skill_cards: int = 0
	var high_cost_skills: int = 0
	var will_reveal: bool = false
	for i in range(indices.size()):
		var hidden: bool = bool(flags[i]) if i < flags.size() else false
		if hidden:
			continue
		var info: Dictionary = card_info[int(indices[i])]
		if bool(info.get("is_hand_card", false)):
			play_mana += maxf(0.0, float(info.get("cost", 0.0)))
		if not bool(info.get("in_play_zone", false)):
			skill_cards += 1
			if float(info.get("raw_cost", 0.0)) >= HIGH_COST_THRESHOLD:
				high_cost_skills += 1
		if not already_released and not will_reveal and bool(info.get("reveals_true_name", false)):
			will_reveal = true
	return {
		"is_magic_immune": immune,
		"already_released": already_released,
		"remaining_opportunities": int(ctx.get("remaining_opportunities", 1)),
		"play_mana": play_mana,
		"skill_zone_cards": skill_cards,
		"high_cost_skill_cards": high_cost_skills,
		"reveals_true_name": will_reveal,
		"reveal_penalty": float(ctx.get("reveal_penalty", 0.0)),
	}

static func prefix_penalty_plain(ctx: Dictionary, indices: Array, flags: Array, card_info: Array) -> float:
	var immune: bool = bool(ctx.get("is_magic_immune", false))
	var already_released: bool = bool(ctx.get("already_released", false))
	var penalty: float = 0.0
	var will_reveal: bool = false
	for i in range(indices.size()):
		var hidden: bool = bool(flags[i]) if i < flags.size() else false
		if hidden:
			continue
		var info: Dictionary = card_info[int(indices[i])]
		penalty += _card_penalty(bool(info.get("is_hand_card", false)), float(info.get("cost", 0.0)), bool(info.get("in_play_zone", false)), float(info.get("raw_cost", 0.0)), immune)
		if not already_released and not will_reveal and bool(info.get("reveals_true_name", false)):
			will_reveal = true
	if will_reveal:
		penalty += float(ctx.get("reveal_penalty", 0.0))
	return penalty

static func _power_utility(ctx: Dictionary, total_power: float) -> float:
	if not bool(ctx.get("battlefield", false)):
		# 非战斗区域（魔术工房/侦察）不比拼战力胜负，仅保留微弱正斜率用于零成本同分决胜
		return total_power * 0.05
	if not bool(ctx.get("engaged", false)):
		# 战场当前无对手同区：维持基础驻防即可，超额堆高战力收益迅速递减
		var soft_cap: float = float(int(ctx.get("baseline", 0)) + 4)
		if total_power <= soft_cap:
			return total_power * 0.55
		return soft_cap * 0.55 + (total_power - soft_cap) * 0.12
	var urgency: float = float(ctx.get("urgency", 1.0))
	var cap: float = float(int(ctx.get("target_win_power", 0)) + 4)
	if total_power <= cap:
		return total_power * urgency
	return cap * urgency + (total_power - cap) * 0.22


static func should_use_command_spell(bot_id: int, pl_data: Dictionary, effect: BaseEffect = null) -> bool:
	return Gate.should_use_command_spell(bot_id, pl_data, effect)

static func should_attempt_phase_ability(bot_id: int, effect: BaseEffect) -> bool:
	return Gate.should_attempt_phase_ability(bot_id, effect)

static func card_reveals_true_name(card) -> bool:
	return Gate.card_reveals_true_name(card)

static func effect_reveals_true_name(effect: BaseEffect) -> bool:
	return Gate.effect_reveals_true_name(effect)

static func effect_spends_command_spell(effect: BaseEffect) -> bool:
	return Gate.effect_spends_command_spell(effect)

static func has_affordable_hand_faceup(pl_data: Dictionary, magic_num: float) -> bool:
	return Gate.has_affordable_hand_faceup(pl_data, magic_num)


static func _high_stakes_round(round_id: int) -> bool:
	return Gate.high_stakes_round(round_id)

static func rival_count_in_area(player_id: int, area: BaseMapArea) -> int:
	return Gate.rival_count_in_area(player_id, area)

static func _is_elimination_threatened(bot_id: int, pl_data: Dictionary, round_id: int, is_climax: bool) -> bool:
	return Gate.is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

static func _num(v: Variant, fallback: float = 0.0) -> float:
	return Gate._num(v, fallback)
