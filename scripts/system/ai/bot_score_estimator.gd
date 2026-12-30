extends RefCounted

## 只读战果估算（C03）、资源计价（C04）与评分解释（C06）。
## 复用正式 BattleScoring 纯计分函数；绝不调用正式发奖、淘汰或改变任何规则状态。

const Scoring = preload("res://scripts/system/global/battle_scoring.gd")


## 估算单个战区在给定威力映射下的战果分配。
## area_spec: {
##   area_id: String,
##   needs_win: bool,
##   area_score: int,
##   event_score: int,
##   event_score_unknown: bool,
##   players: Array[int],
##   excluded_ids: Array[int],
##   rep_map: Dictionary (player_id -> represented_id),
##   override_mode: String ("" | "replace" | "add" | "losers_only"),
##   override_winners: Array[int],
##   has_post_battle_unknown: bool,
## }
static func estimate_area_outcome(area_spec: Dictionary, powers_by_id: Dictionary, battle_scoring_rules: Dictionary, self_id: int) -> Dictionary:
	var rules: Dictionary = battle_scoring_rules if Scoring.valid(battle_scoring_rules) else Scoring.STANDARD
	var players: Array = area_spec.get("players", [])
	var rep_map: Dictionary = area_spec.get("rep_map", {})
	var self_rep: int = int(rep_map.get(self_id, self_id))
	var needs_win: bool = bool(area_spec.get("needs_win", true))
	var area_score: int = int(area_spec.get("area_score", 0))
	var event_score: int = int(area_spec.get("event_score", 0))
	var degrade_reasons: Array = []

	if bool(area_spec.get("event_score_unknown", false)):
		degrade_reasons.append("unknown_event_score")
	if bool(area_spec.get("has_post_battle_unknown", false)):
		degrade_reasons.append("post_battle_effect_unknown")

	if not needs_win:
		var non_battle_gains: Dictionary = {}
		for raw_id in players:
			var pid: int = int(raw_id)
			var rep: int = int(rep_map.get(pid, pid))
			non_battle_gains[rep] = int(non_battle_gains.get(rep, 0)) + area_score
		var my_nb_gain: int = int(non_battle_gains.get(self_rep, 0))
		return {
			"ok": true,
			"degraded": not degrade_reasons.is_empty(),
			"degrade_reasons": degrade_reasons,
			"outcome_type": "non_battle",
			"players": players.duplicate(),
			"effective_players": players.duplicate(),
			"winners": players.duplicate(),
			"total_score": area_score,
			"split_score": area_score,
			"gains_by_rep": non_battle_gains,
			"my_gain": my_nb_gain,
			"my_outcome": "non_battle",
		}

	if bool(area_spec.get("event_score_unknown", false)):
		return {
			"ok": false,
			"degraded": true,
			"degrade_reasons": degrade_reasons,
			"outcome_type": "unknown",
			"players": players.duplicate(),
			"effective_players": [],
			"winners": [],
			"total_score": 0,
			"split_score": 0,
			"gains_by_rep": {},
			"my_gain": 0,
			"my_outcome": "unknown",
		}

	var excluded_ids: Array = area_spec.get("excluded_ids", [])
	var override_mode: String = str(area_spec.get("override_mode", ""))
	var raw_override_winners: Array = area_spec.get("override_winners", [])

	var effective_ids: Array = []
	var only_excluded: Array = []
	for raw_id in players:
		var pid: int = int(raw_id)
		if excluded_ids.has(pid):
			only_excluded.append(pid)
		else:
			effective_ids.append(pid)
	if override_mode == "losers_only":
		effective_ids = only_excluded

	var override_winners: Array = []
	for raw_id in raw_override_winners:
		var pid: int = int(raw_id)
		if players.has(pid):
			override_winners.append(pid)

	var highest_power = null
	var winners: Array = []
	for raw_id in effective_ids:
		var pid: int = int(raw_id)
		if not powers_by_id.has(pid):
			degrade_reasons.append("missing_power_" + str(pid))
			return {
				"ok": false,
				"degraded": true,
				"degrade_reasons": degrade_reasons,
				"outcome_type": "unknown",
				"players": players.duplicate(),
				"effective_players": effective_ids,
				"winners": [],
				"total_score": 0,
				"split_score": 0,
				"gains_by_rep": {},
				"my_gain": 0,
				"my_outcome": "unknown",
			}
		var power: int = int(powers_by_id[pid])
		if highest_power == null or power > highest_power:
			highest_power = power
			winners = [pid]
		elif power == highest_power:
			winners.append(pid)

	match override_mode:
		"replace":
			winners = override_winners.duplicate()
		"add":
			for pid in override_winners:
				if not winners.has(pid):
					winners.append(pid)
		"":
			pass
		"losers_only":
			pass
		_:
			degrade_reasons.append("unsupported_override_" + override_mode)
			return {
				"ok": false,
				"degraded": true,
				"degrade_reasons": degrade_reasons,
				"outcome_type": "unknown",
				"players": players.duplicate(),
				"effective_players": effective_ids,
				"winners": [],
				"total_score": 0,
				"split_score": 0,
				"gains_by_rep": {},
				"my_gain": 0,
				"my_outcome": "unknown",
			}

	var competition: float = Scoring.competition_score(float(area_score), players.size(), rules)
	var total_score: int = int(event_score + competition)
	var gains_by_rep: Dictionary = {}
	var split_score := 0
	var outcome_type := "no_winner"
	if not winners.is_empty():
		split_score = Scoring.split_score(total_score, winners.size(), rules)
		for raw_id in winners:
			var pid: int = int(raw_id)
			var rep: int = int(rep_map.get(pid, pid))
			gains_by_rep[rep] = int(gains_by_rep.get(rep, 0)) + split_score
		outcome_type = "draw" if winners.size() > 1 else "solo_win"

	var my_won := false
	for raw_id in winners:
		if int(rep_map.get(int(raw_id), int(raw_id))) == self_rep:
			my_won = true
			break
	var my_outcome := "no_winner"
	if not winners.is_empty():
		if my_won:
			my_outcome = "draw" if winners.size() > 1 else "solo_win"
		else:
			my_outcome = "loss"

	return {
		"ok": true,
		"degraded": not degrade_reasons.is_empty(),
		"degrade_reasons": degrade_reasons,
		"outcome_type": outcome_type,
		"players": players.duplicate(),
		"effective_players": effective_ids,
		"winners": winners,
		"total_score": total_score,
		"split_score": split_score,
		"gains_by_rep": gains_by_rep,
		"my_gain": int(gains_by_rep.get(self_rep, 0)),
		"my_outcome": my_outcome,
	}


## C04: 资源计价（各项只计一次；权重为可配置策略参数，不宣称已正式校准）。
static func compute_resource_cost(delta: Dictionary, weights: Dictionary = {}) -> Dictionary:
	var immune: bool = bool(delta.get("is_magic_immune", false))
	var already_released: bool = bool(delta.get("already_released", false))
	var remaining_opportunities: int = maxi(0, int(delta.get("remaining_opportunities", 1)))

	var mana_w: float = float(weights.get("mana_unit", 0.30))
	var reserve_factor: float = 0.0 if remaining_opportunities == 0 else float(weights.get("reserve_factor", 1.0))
	var skill_w: float = float(weights.get("skill_zone_card", 1.6))
	var noble_extra_w: float = float(weights.get("high_cost_noble_extra", 2.2))
	var high_cost_th: float = float(weights.get("high_cost_threshold", 6.0))
	var cs_w: float = float(weights.get("command_spell", 2.5))
	var card_diff_w: float = float(weights.get("hand_card_net_loss", 0.5))
	var reveal_w: float = float(delta.get("reveal_penalty", 0.0))

	var move_mana: float = 0.0 if immune else maxf(0.0, float(delta.get("move_mana", 0.0)))
	var play_mana: float = 0.0 if immune else maxf(0.0, float(delta.get("play_mana", 0.0)))
	var refund_mana: float = 0.0 if immune else maxf(0.0, float(delta.get("refund_mana", 0.0)))
	var net_mana: float = maxf(0.0, move_mana + play_mana - refund_mana)

	var skill_cards: int = maxi(0, int(delta.get("skill_zone_cards", 0)))
	var high_cost_skills: int = maxi(0, int(delta.get("high_cost_skill_cards", 0)))
	if not delta.has("high_cost_skill_cards") and float(delta.get("max_skill_raw_cost", 0.0)) >= high_cost_th and skill_cards > 0:
		high_cost_skills = 1

	var cs_spent: int = maxi(0, int(delta.get("command_spells_spent", 0)))
	var cards_discarded: int = maxi(0, int(delta.get("cards_discarded", 0)))
	var cards_drawn: int = maxi(0, int(delta.get("cards_drawn", 0)))
	var net_card_loss: float = float(cards_discarded - cards_drawn)

	var mana_cost_val: float = net_mana * mana_w * reserve_factor
	var skill_cost_val: float = float(skill_cards) * skill_w + float(high_cost_skills) * noble_extra_w
	var cs_cost_val: float = float(cs_spent) * cs_w
	var card_diff_val: float = net_card_loss * card_diff_w
	var reveal_cost_val: float = 0.0 if (already_released or not bool(delta.get("reveals_true_name", false))) else reveal_w

	var net_resource_cost: float = mana_cost_val + skill_cost_val + cs_cost_val + card_diff_val
	return {
		"net_mana": net_mana,
		"mana_cost": mana_cost_val,
		"skill_cost": skill_cost_val,
		"command_spell_cost": cs_cost_val,
		"card_diff_cost": card_diff_val,
		"reveal_cost": reveal_cost_val,
		"net_resource_cost": net_resource_cost,
		"total_cost": net_resource_cost + reveal_cost_val,
		"calibrated": false,
	}


## C06: 评分解释（纯值字典，不含未授权隐藏信息，可由分项精确复算 total_score）。
static func explain_score(
	baseline_outcome: Dictionary,
	pressure_outcome: Dictionary,
	cost_breakdown: Dictionary,
	meta: Dictionary = {}
) -> Dictionary:
	var expected_score: float = float(baseline_outcome.get("my_gain", 0))
	var net_resource_cost: float = float(cost_breakdown.get("net_resource_cost", 0.0))
	var reveal_cost: float = float(cost_breakdown.get("reveal_cost", 0.0))
	var total_score: float = expected_score - net_resource_cost - reveal_cost
	var degraded: bool = bool(baseline_outcome.get("degraded", false)) or bool(pressure_outcome.get("degraded", false))
	var reasons: Array = []
	for r in baseline_outcome.get("degrade_reasons", []):
		if not reasons.has(r):
			reasons.append(r)
	for r in pressure_outcome.get("degrade_reasons", []):
		if not reasons.has(r):
			reasons.append(r)
	return {
		"baseline_scenario": baseline_outcome.get("my_outcome", "unknown"),
		"pressure_scenario": pressure_outcome.get("my_outcome", "unknown"),
		"outcome_type": baseline_outcome.get("outcome_type", "unknown"),
		"expected_score": expected_score,
		"pressure_score": float(pressure_outcome.get("my_gain", 0)),
		"net_resource_cost": net_resource_cost,
		"reveal_cost": reveal_cost,
		"total_score": total_score,
		"degraded": degraded,
		"degrade_reasons": reasons,
		"nodes": int(meta.get("nodes", 0)),
		"path": str(meta.get("path", "")),
	}


## 按文档第 4 节固定世界序列聚合示例做纯运算检验（供 C/G 复用）。
## worlds: Array of {ok: bool, net_values: Dictionary(candidate_id -> float)}
static func aggregate_worlds(candidate_ids: Array, worlds: Array) -> Dictionary:
	if worlds.is_empty():
		return {"ok": false, "degraded": true, "reason": "empty_worlds", "means": {}}
	for w in worlds:
		if not (w is Dictionary) or not bool(w.get("ok", false)):
			return {"ok": false, "degraded": true, "reason": "unevaluable_world", "means": {}}
	var means: Dictionary = {}
	var count: float = float(worlds.size())
	for cid in candidate_ids:
		var total: float = 0.0
		for w in worlds:
			var nv: Dictionary = w.get("net_values", {})
			if not nv.has(cid):
				return {"ok": false, "degraded": true, "reason": "missing_candidate_in_world", "means": {}}
			total += float(nv[cid])
		means[cid] = total / count
	return {"ok": true, "degraded": false, "reason": "", "means": means, "sample_count": worlds.size()}
