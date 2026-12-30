extends RefCounted

## G02 有限对手模型（最多一层响应，纯值计算，严禁递归调用完整 AI）。
## 区分三种公开行动顺序：acted / simultaneous / reactive。
## 按 sample_id 稳定归并战果与排名，重复顺序不改变结果；任何样本失效或取消即丢弃整批。

const ScoreEstimator = preload("res://scripts/system/ai/bot_score_estimator.gd")
const RankingPreview = preload("res://scripts/system/ai/bot_ranking_preview.gd")
const BattleScoring = preload("res://scripts/system/global/battle_scoring.gd")

const LOW_SAMPLE_THRESHOLD := 16


## 在单个世界样本内为某对手选出一层响应（不读取我方暗牌；不递归调用完整 AI）。
## policy: "saver" (节省资源) | "normal" (常规争胜) | "climax" (淘汰争胜)
static func choose_opponent_response(seat: Dictionary, drawn_cards: Array, visible_powers: Dictionary, my_public_delta: int, policy: String = "normal") -> Dictionary:
	var pid := int(seat.get("id", -1))
	var base_p := int(seat.get("total_power", 0))
	var order := str(seat.get("response_order", "acted" if bool(seat.get("acted", false)) else "simultaneous"))
	var magic := float(seat.get("magic", 0.0))
	var immune := bool(seat.get("is_magic_immune", false))
	if order == "acted" or drawn_cards.is_empty():
		return {"id": pid, "power": base_p, "mana_spent": 0.0, "order": order, "picked": []}

	# 同时保密时对手看不到我方未公开增量；reactive 仅更新我方已公开增量。
	var visible_rival_max := 0
	for other_id in visible_powers:
		if int(other_id) == pid:
			continue
		visible_rival_max = maxi(visible_rival_max, int(visible_powers[other_id]))
	if order == "reactive":
		visible_rival_max = maxi(visible_rival_max, int(visible_powers.get("self_public_base", 0)) + my_public_delta)

	# 只从该假设持牌方自己抽到的牌里挑合法可付组合（最多 2 张，不外泄给其他席位）。
	var affordable: Array = []
	for raw_c in drawn_cards:
		if not (raw_c is Dictionary):
			continue
		var cost := float(raw_c.get("mana_cost", 0.0))
		var p_delta := int(raw_c.get("power_delta", 0))
		if p_delta < 0:
			continue
		if not immune and cost > magic:
			continue
		affordable.append({"id": str(raw_c.get("id", "")), "power_delta": p_delta, "mana_cost": cost})
	affordable.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.power_delta) != int(b.power_delta):
			return int(a.power_delta) > int(b.power_delta)
		if float(a.mana_cost) != float(b.mana_cost):
			return float(a.mana_cost) < float(b.mana_cost)
		return str(a.id) < str(b.id)
	)

	var picked: Array = []
	var added_p := 0
	var spent := 0.0
	var rem := magic
	var need_to_win := (visible_rival_max - base_p) + 1
	for c in affordable:
		if picked.size() >= 2:
			break
		var cost := float(c.mana_cost)
		if not immune and cost > rem:
			continue
		var worth := false
		match policy:
			"saver":
				worth = cost <= 0.0 or (int(c.power_delta) >= 4 and base_p + added_p <= visible_rival_max)
			"climax":
				worth = int(c.power_delta) > 0
			_:
				worth = cost <= 0.0 or (need_to_win > 0 and added_p < need_to_win)
		if not worth:
			continue
		picked.append(str(c.id))
		added_p += int(c.power_delta)
		if not immune:
			rem -= cost
			spent += cost

	return {
		"id": pid,
		"power": base_p + added_p,
		"mana_spent": spent,
		"order": order,
		"picked": picked,
	}


## 在共同样本集上评估多个候选。
## candidates: Array of {key: String, power: int, public_power_delta: int, net_resource_cost: float, reveal_cost: float, ...}
## worlds_result: BotWorldSampler.generate_worlds 的返回值
## seats_info: Array of 对手 seat 描述字典（与 generate_worlds 的 seats 一致）
## eval_ctx: 包含 bot_id, area_spec, battle_scoring, round_mode, keep_count, base_scores 等
static func evaluate_candidates_on_worlds(
	candidates: Array,
	worlds_result: Dictionary,
	seats_info: Array,
	eval_ctx: Dictionary,
	policy: String = "normal",
	cancel_box: Dictionary = {}
) -> Dictionary:
	if not bool(worlds_result.get("ok", false)):
		return {"ok": false, "degraded": true, "reason": str(worlds_result.get("reason", "worlds_unavailable")), "results": {}}
	var raw_samples: Array = worlds_result.get("samples", [])
	if raw_samples.is_empty():
		return {"ok": false, "degraded": true, "reason": "empty_samples", "results": {}}
	if candidates.is_empty():
		return {"ok": false, "degraded": true, "reason": "empty_candidates", "results": {}}

	# 严格按 sample_id 排序后再累计，保证样本传入顺序变化不会改变任何浮点累加或排名。
	var samples := raw_samples.duplicate()
	samples.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("sample_id", 0)) < int(b.get("sample_id", 0))
	)

	var bot_id := int(eval_ctx.get("bot_id", -1))
	var area_spec: Dictionary = eval_ctx.get("area_spec", {})
	var rules: Dictionary = eval_ctx.get("battle_scoring", BattleScoring.STANDARD)
	var round_mode := str(eval_ctx.get("round_mode", "normal"))
	var base_scores: Dictionary = eval_ctx.get("base_scores", {})
	var round_ctx := {
		"mode": round_mode,
		"keep_count": int(eval_ctx.get("keep_count", -1)),
		"immune_ids": eval_ctx.get("immune_ids", []),
		"victory_overrides": eval_ctx.get("victory_overrides", []),
		"tiebreak_winners": eval_ctx.get("tiebreak_winners", []),
		"unknown_ids": eval_ctx.get("unknown_ids", []),
	}

	var visible_base_powers: Dictionary = {}
	for s in seats_info:
		visible_base_powers[int(s.get("id", -1))] = int(s.get("total_power", 0))
	visible_base_powers["self_public_base"] = int(eval_ctx.get("baseline", 0))

	# 对同时保密的对手，先按每个样本缓存一次响应，确保面对我方不同暗牌时响应完全一致。
	var sim_cache: Dictionary = {}
	for smp in samples:
		if not cancel_box.is_empty() and bool(cancel_box.get("cancelled", false)):
			return {"ok": false, "degraded": true, "reason": "cancelled", "results": {}}
		var sid := int(smp.get("sample_id", 0))
		var drawn_by_seat: Dictionary = smp.get("drawn_by_seat", {})
		var per_seat: Dictionary = {}
		for s in seats_info:
			var pid := int(s.get("id", -1))
			if str(s.get("response_order", "simultaneous")) != "reactive":
				per_seat[pid] = choose_opponent_response(s, drawn_by_seat.get(pid, []), visible_base_powers, 0, policy)
		sim_cache[sid] = per_seat

	var per_candidate: Dictionary = {}
	var sample_count := samples.size()
	var inv_n := 1.0 / float(sample_count)

	for cand in candidates:
		var ckey := str(cand.get("key", ""))
		var my_power := int(cand.get("power", 0))
		var my_pub_delta := int(cand.get("public_power_delta", 0))
		var res_cost := float(cand.get("net_resource_cost", 0.0)) + float(cand.get("reveal_cost", 0.0))
		var sum_gain := 0.0
		var sum_net := 0.0
		var sum_opp_power := 0.0
		var opp_power_count := 0
		var solo_win_count := 0
		var tie_count := 0
		var loss_count := 0
		var kept_count := 0
		var win_count := 0
		var per_sample: Array = []

		for smp in samples:
			if not cancel_box.is_empty() and bool(cancel_box.get("cancelled", false)):
				return {"ok": false, "degraded": true, "reason": "cancelled", "results": {}}
			var sid := int(smp.get("sample_id", 0))
			var drawn_by_seat: Dictionary = smp.get("drawn_by_seat", {})
			var powers: Dictionary = {}
			for s in seats_info:
				var pid := int(s.get("id", -1))
				var resp: Dictionary
				if str(s.get("response_order", "simultaneous")) == "reactive":
					resp = choose_opponent_response(s, drawn_by_seat.get(pid, []), visible_base_powers, my_pub_delta, policy)
				else:
					resp = sim_cache[sid][pid]
				powers[pid] = int(resp.power)
				sum_opp_power += float(resp.power)
				opp_power_count += 1
			powers[bot_id] = my_power

			var outcome := ScoreEstimator.estimate_area_outcome(area_spec, powers, rules, bot_id)
			if not bool(outcome.get("ok", false)):
				return {"ok": false, "degraded": true, "reason": "unevaluable_sample:" + str(sid), "results": {}}
			var gain := float(outcome.get("my_gain", 0))
			var net := gain - res_cost
			var mo := str(outcome.get("my_outcome", "unknown"))
			if mo == "solo_win" or mo == "non_battle":
				solo_win_count += 1
			elif mo == "tie":
				tie_count += 1
			else:
				loss_count += 1

			var kept := false
			var won := false
			if round_mode == "climax" or round_mode == "final":
				var r_out := RankingPreview.preview_table_outcome(bot_id, base_scores, outcome.get("gains_by_rep", {}), round_ctx)
				if bool(r_out.get("uncertain", false)):
					return {"ok": false, "degraded": true, "reason": "uncertain_ranking_sample:" + str(sid), "results": {}}
				var st := str(r_out.get("status", ""))
				kept = st == "kept" or st == "protected"
				won = st == "win"
				if kept:
					kept_count += 1
				if won:
					win_count += 1

			sum_gain += gain
			sum_net += net
			per_sample.append({
				"sample_id": sid,
				"my_power": my_power,
				"powers": powers,
				"winners": outcome.get("winners", []),
				"my_gain": gain,
				"net": net,
				"my_outcome": mo,
				"kept": kept,
				"won": won,
			})

		per_candidate[ckey] = {
			"key": ckey,
			"sample_count": sample_count,
			"mean_gain": sum_gain * inv_n,
			"mean_net": sum_net * inv_n,
			"mean_opp_power": (sum_opp_power / float(opp_power_count)) if opp_power_count > 0 else 0.0,
			"solo_win_count": solo_win_count,
			"tie_count": tie_count,
			"loss_count": loss_count,
			"kept_count": kept_count,
			"win_count": win_count,
			"kept_freq": float(kept_count) * inv_n,
			"win_freq": float(win_count) * inv_n,
			"low_sample_warning": sample_count < LOW_SAMPLE_THRESHOLD,
			"per_sample": per_sample,
		}

	return {
		"ok": true,
		"degraded": false,
		"reason": "",
		"sample_count": sample_count,
		"low_sample_warning": sample_count < LOW_SAMPLE_THRESHOLD,
		"policy": policy,
		"results": per_candidate,
	}
