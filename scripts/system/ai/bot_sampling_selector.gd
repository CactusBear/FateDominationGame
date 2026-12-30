extends RefCounted

## G03 受限抽样接入、共同样本选择与留出集校准指标（纯函数，无全局副作用）。
## 仅当牌池可推断、常规档与压力档首选翻转、且预算充足时触发抽样；
## 抽样结果替换对应情景估值，绝不叠加成第二份战果。

const Sampler = preload("res://scripts/system/ai/bot_world_sampler.gd")
const OppModel = preload("res://scripts/system/ai/bot_opponent_model.gd")
const Tiered = preload("res://scripts/system/ai/bot_tiered_selector.gd")

const MIN_NODE_BUDGET := 32


## 判断当前决策是否满足 G03 抽样触发条件。
static func should_trigger(eval_ctx: Dictionary, candidates: Array, world_input: Dictionary, node_budget: int) -> Dictionary:
	if not bool(eval_ctx.get("use_score_core", false)):
		return {"trigger": false, "reason": "score_core_disabled"}
	if world_input.is_empty() or not bool(world_input.get("ok", false)):
		return {"trigger": false, "reason": str(world_input.get("reason", "pool_unavailable"))}
	if node_budget < MIN_NODE_BUDGET:
		return {"trigger": false, "reason": "budget_insufficient"}
	if candidates.size() < 2:
		return {"trigger": false, "reason": "insufficient_candidates"}

	var mode := str(eval_ctx.get("round_mode", "normal"))
	var best_normal: Dictionary = candidates[0]
	var best_pressure: Dictionary = candidates[0]
	for i in range(1, candidates.size()):
		var c: Dictionary = candidates[i]
		if _better_normal(c, best_normal, mode):
			best_normal = c
		if _better_pressure(c, best_pressure, mode):
			best_pressure = c
	if str(best_normal.get("key", "")) == str(best_pressure.get("key", "")):
		return {"trigger": false, "reason": "no_ranking_flip"}

	return {
		"trigger": true,
		"reason": "ranking_flip",
		"normal_key": str(best_normal.get("key", "")),
		"pressure_key": str(best_pressure.get("key", "")),
	}


static func _better_normal(a: Dictionary, b: Dictionary, mode: String) -> bool:
	if mode == "final" or mode == "climax":
		var ra := Tiered.status_rank(str(a.get("status_normal", "normal")), mode)
		var rb := Tiered.status_rank(str(b.get("status_normal", "normal")), mode)
		if ra != rb:
			return ra > rb
	var na := float(a.get("net_normal", -INF))
	var nb := float(b.get("net_normal", -INF))
	if not is_equal_approx(na, nb):
		return na > nb
	var ca := float(a.get("resource_cost", 0.0))
	var cb := float(b.get("resource_cost", 0.0))
	if not is_equal_approx(ca, cb):
		return ca < cb
	return str(a.get("key", "")) < str(b.get("key", ""))


static func _better_pressure(a: Dictionary, b: Dictionary, mode: String) -> bool:
	if mode == "final" or mode == "climax":
		var ra := Tiered.status_rank(str(a.get("status_pressure", "normal")), mode)
		var rb := Tiered.status_rank(str(b.get("status_pressure", "normal")), mode)
		if ra != rb:
			return ra > rb
	var pa := float(a.get("net_pressure", -INF))
	var pb := float(b.get("net_pressure", -INF))
	if not is_equal_approx(pa, pb):
		return pa > pb
	var ca := float(a.get("resource_cost", 0.0))
	var cb := float(b.get("resource_cost", 0.0))
	if not is_equal_approx(ca, cb):
		return ca < cb
	return str(a.get("key", "")) < str(b.get("key", ""))


## 在共同样本上比较候选并按 F02/G03 优先级选出最佳候选。
## 任一取消、失效或样本不可比较时返回 ok=false，由调用方整批回退确定性结果。
static func select_with_sampling(
	candidates: Array,
	eval_ctx: Dictionary,
	world_input: Dictionary,
	sample_count: int = Sampler.DEFAULT_SAMPLE_COUNT,
	policy: String = "normal",
	cancel_box: Dictionary = {}
) -> Dictionary:
	var gen_input := world_input.duplicate(true)
	gen_input["sample_count"] = sample_count
	var worlds := Sampler.generate_worlds(gen_input, cancel_box)
	if not bool(worlds.get("ok", false)):
		return {"ok": false, "degraded": true, "reason": str(worlds.get("reason", "world_generation_failed")), "selected": {}}

	var eval_res := OppModel.evaluate_candidates_on_worlds(candidates, worlds, gen_input.get("seats", []), eval_ctx, policy, cancel_box)
	if not bool(eval_res.get("ok", false)):
		return {"ok": false, "degraded": true, "reason": str(eval_res.get("reason", "evaluation_failed")), "selected": {}}

	var mode := str(eval_ctx.get("round_mode", "normal"))
	var stats_map: Dictionary = eval_res.get("results", {})
	var best: Dictionary = {}
	var best_stats: Dictionary = {}

	for cand in candidates:
		var ckey := str(cand.get("key", ""))
		if not stats_map.has(ckey):
			return {"ok": false, "degraded": true, "reason": "missing_candidate_stats:" + ckey, "selected": {}}
		var st: Dictionary = stats_map[ckey]
		if best.is_empty() or _is_better_sampled(cand, st, best, best_stats, mode):
			best = cand
			best_stats = st

	return {
		"ok": true,
		"degraded": false,
		"reason": "",
		"mode": mode,
		"sample_count": int(worlds.sample_count),
		"seed_key": int(worlds.seed_key),
		"low_sample_warning": bool(eval_res.low_sample_warning),
		"selected": best,
		"selected_stats": best_stats,
		"all_stats": stats_map,
	}


static func _is_better_sampled(ca: Dictionary, sa: Dictionary, cb: Dictionary, sb: Dictionary, mode: String) -> bool:
	if mode == "final":
		var wa := float(sa.get("win_freq", 0.0))
		var wb := float(sb.get("win_freq", 0.0))
		if not is_equal_approx(wa, wb):
			return wa > wb
	elif mode == "climax":
		var ka := float(sa.get("kept_freq", 0.0))
		var kb := float(sb.get("kept_freq", 0.0))
		if not is_equal_approx(ka, kb):
			return ka > kb
	var na := float(sa.get("mean_net", -INF))
	var nb := float(sb.get("mean_net", -INF))
	if not is_equal_approx(na, nb):
		return na > nb
	var cost_a := float(ca.get("resource_cost", 0.0))
	var cost_b := float(cb.get("resource_cost", 0.0))
	if not is_equal_approx(cost_a, cost_b):
		return cost_a < cost_b
	return str(ca.get("key", "")) < str(cb.get("key", ""))


## 计算按整局聚合的校准指标：MAE（仅含真实战斗且有可核对公开威力记录）、多分类 Brier 分数、各排除分母。
## records: Array of {
##   match_id: String,
##   has_battle: bool,
##   override_winner: bool,
##   unresolved: bool,
##   pred_opp_power: float,
##   actual_opp_power: float,
##   probs: Array[float] ([p_win, p_tie, p_loss]),
##   actual_outcome: String ("win" | "tie" | "loss")
## }
static func calibration_metrics(records: Array) -> Dictionary:
	var matches: Dictionary = {}
	var power_err_sum := 0.0
	var power_n := 0
	var brier_sum := 0.0
	var brier_n := 0
	var no_battle := 0
	var override_n := 0
	var unresolved_n := 0

	for rec in records:
		if not (rec is Dictionary):
			continue
		var mid := str(rec.get("match_id", "unknown"))
		matches[mid] = true
		if not bool(rec.get("has_battle", false)):
			no_battle += 1
			continue
		if bool(rec.get("override_winner", false)):
			override_n += 1
			continue
		if bool(rec.get("unresolved", false)):
			unresolved_n += 1
			continue
		if rec.has("pred_opp_power") and rec.has("actual_opp_power"):
			power_err_sum += absf(float(rec.pred_opp_power) - float(rec.actual_opp_power))
			power_n += 1
		var probs: Array = rec.get("probs", [])
		var actual := str(rec.get("actual_outcome", ""))
		if probs.size() == 3 and actual in ["win", "tie", "loss"]:
			var target := [1.0 if actual == "win" else 0.0, 1.0 if actual == "tie" else 0.0, 1.0 if actual == "loss" else 0.0]
			var sq := 0.0
			for i in range(3):
				var d := float(probs[i]) - float(target[i])
				sq += d * d
			brier_sum += sq
			brier_n += 1

	return {
		"match_count": matches.size(),
		"total_records": records.size(),
		"power_sample_count": power_n,
		"power_mae": (power_err_sum / float(power_n)) if power_n > 0 else -1.0,
		"brier_sample_count": brier_n,
		"brier_score": (brier_sum / float(brier_n)) if brier_n > 0 else -1.0,
		"excluded_no_battle": no_battle,
		"excluded_override": override_n,
		"excluded_unresolved": unresolved_n,
	}


## 返回供 GroupSearch 挂载的 frontier_hook（仅在启用评分核心、牌池可用且预算足够时有效）。
static func make_frontier_hook(eval_ctx: Dictionary, card_info: Array, node_budget: int, power_resolver: Callable) -> Callable:
	if not bool(eval_ctx.get("use_score_core", false)) or node_budget < MIN_NODE_BUDGET:
		return Callable()
	var w_in: Dictionary = eval_ctx.get("sampling_input", {})
	if w_in.is_empty() or not bool(w_in.get("ok", false)):
		return Callable()
	var EvalRef := preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
	var ScoreEst := preload("res://scripts/system/ai/bot_score_estimator.gd")
	var mode := str(eval_ctx.get("round_mode", "normal"))
	return func(cur_frontier: Array, cards_or_indices: Array, flags: Array, _score_val: float) -> Array:
		var idx_arr: Array = cards_or_indices
		var total_p: float = float(power_resolver.call(idx_arr, flags))
		var delta: Dictionary = EvalRef._resource_delta_plain(eval_ctx, idx_arr, flags, card_info)
		var cost_bd: Dictionary = ScoreEst.compute_resource_cost(delta, EvalRef._strategy_weights())
		var entry := build_frontier_entry(eval_ctx, str([idx_arr, flags]), idx_arr, flags, total_p, cost_bd)
		return Tiered.update_frontier(cur_frontier, entry, mode, 8)


## 构建可供搜索 frontier_hook 与抽样选择器共用的纯值候选条目（常规/压力两档结果一次计算）。
static func build_frontier_entry(eval_ctx: Dictionary, key: String, indices: Array, flags: Array, total_power: float, cost_bd: Dictionary) -> Dictionary:
	var ScoreEst := preload("res://scripts/system/ai/bot_score_estimator.gd")
	var RankPrev := preload("res://scripts/system/ai/bot_ranking_preview.gd")
	var ScoringRef := preload("res://scripts/system/global/battle_scoring.gd")
	var bot_id := int(eval_ctx.get("bot_id", -1))
	var area_spec: Dictionary = eval_ctx.get("area_spec", {})
	var rules: Dictionary = eval_ctx.get("battle_scoring", ScoringRef.STANDARD)
	var base_p: Dictionary = eval_ctx.get("baseline_powers", {}).duplicate()
	var press_p: Dictionary = eval_ctx.get("pressure_powers", {}).duplicate()
	var my_p := int(round(total_power))
	base_p[bot_id] = my_p
	press_p[bot_id] = my_p
	var b_out := ScoreEst.estimate_area_outcome(area_spec, base_p, rules, bot_id)
	var p_out := ScoreEst.estimate_area_outcome(area_spec, press_p, rules, bot_id)
	var net_cost := float(cost_bd.get("net_resource_cost", 0.0))
	var rev_cost := float(cost_bd.get("reveal_cost", 0.0))
	var total_cost := net_cost + rev_cost
	var mode := str(eval_ctx.get("round_mode", "normal"))
	var status_n := "normal"
	var status_p := "normal"
	if mode == "climax" or mode == "final":
		var rctx := {
			"mode": mode,
			"keep_count": int(eval_ctx.get("keep_count", -1)),
			"immune_ids": eval_ctx.get("immune_ids", []),
			"victory_overrides": eval_ctx.get("victory_overrides", []),
			"tiebreak_winners": eval_ctx.get("tiebreak_winners", []),
			"unknown_ids": eval_ctx.get("unknown_ids", []),
		}
		var base_scores: Dictionary = eval_ctx.get("base_scores", {})
		status_n = str(RankPrev.preview_table_outcome(bot_id, base_scores, b_out.get("gains_by_rep", {}), rctx).get("status", "uncertain"))
		status_p = str(RankPrev.preview_table_outcome(bot_id, base_scores, p_out.get("gains_by_rep", {}), rctx).get("status", "uncertain"))
	return {
		"key": key,
		"indices": indices.duplicate(),
		"hidden": flags.duplicate(),
		"power": my_p,
		"public_power_delta": my_p - int(eval_ctx.get("baseline", 0)),
		"net_resource_cost": net_cost,
		"reveal_cost": rev_cost,
		"resource_cost": total_cost,
		"net_normal": float(b_out.get("my_gain", 0)) - total_cost,
		"net_pressure": float(p_out.get("my_gain", 0)) - total_cost,
		"status_normal": status_n,
		"status_pressure": status_p,
		"ok": bool(b_out.get("ok", false)) and bool(p_out.get("ok", false)),
	}


## 搜索结束后的统一抽样复核入口（快照线程与主线程/切片共用）。
## 返回 {group, score, sampling_triggered, sampling_changed, sampling_reason, sample_count, seed_key}。
static func refine_search_result(frontier: Array, fallback_group: Dictionary, fallback_score: float, eval_ctx: Dictionary, node_budget: int, cancel_box: Dictionary = {}) -> Dictionary:
	var out := {
		"group": fallback_group,
		"score": fallback_score,
		"sampling_triggered": false,
		"sampling_changed": false,
		"sampling_reason": "",
		"sample_count": 0,
		"seed_key": 0,
	}
	var world_input: Dictionary = eval_ctx.get("sampling_input", {})
	var valid_cands: Array = []
	for entry in frontier:
		if entry is Dictionary and bool(entry.get("ok", false)):
			valid_cands.append(entry)
	var gate := should_trigger(eval_ctx, valid_cands, world_input, node_budget)
	if not bool(gate.get("trigger", false)):
		out["sampling_reason"] = str(gate.get("reason", "not_triggered"))
		return out
	var sc := int(world_input.get("sample_count", Sampler.DEFAULT_SAMPLE_COUNT))
	var policy := "climax" if str(eval_ctx.get("round_mode", "normal")) in ["climax", "final"] else "normal"
	var res := select_with_sampling(valid_cands, eval_ctx, world_input, sc, policy, cancel_box)
	if not bool(res.get("ok", false)):
		out["sampling_reason"] = str(res.get("reason", "sampling_degraded"))
		return out
	var picked: Dictionary = res.get("selected", {})
	var picked_stats: Dictionary = res.get("selected_stats", {})
	if picked.is_empty():
		out["sampling_reason"] = "empty_selection"
		return out
	var old_key := str([fallback_group.get("cards", []), fallback_group.get("hidden", [])])
	var new_key := str(picked.get("key", ""))
	out["sampling_triggered"] = true
	out["sampling_changed"] = old_key != new_key
	out["sampling_reason"] = "ranking_flip_sampled"
	out["sample_count"] = int(res.sample_count)
	out["seed_key"] = int(res.seed_key)
	out["group"] = {"cards": picked.get("indices", []), "hidden": picked.get("hidden", [])}
	out["score"] = float(picked_stats.get("mean_net", fallback_score))
	return out
