extends RefCounted

## 只读排名与终局预览（对齐 ClimaxResolver 与 VictoryResolver 的正式口径）。
## 绝不调用会写状态或派发时点的正式淘汰/终局函数。


static func preview_climax(scores: Dictionary, keep_count: int, immune_ids: Array = [], unknown_ids: Array = []) -> Dictionary:
	var ids: Array = scores.keys()
	ids.sort_custom(func(a, b): return int(a) < int(b))
	if ids.is_empty():
		return {"kept": [], "eliminated": [], "protected": [], "cutoff": 0.0, "uncertain": false, "status_by_id": {}}
	var uncertain_global := not unknown_ids.is_empty()
	var status := {}
	if keep_count <= 0:
		var protected: Array = []
		var eliminated: Array = []
		for id in ids:
			if immune_ids.has(id):
				protected.append(id)
				status[id] = "protected"
			else:
				eliminated.append(id)
				status[id] = "uncertain" if uncertain_global else "eliminated"
		return {"kept": protected.duplicate(), "eliminated": eliminated, "protected": protected, "cutoff": INF, "uncertain": uncertain_global, "status_by_id": status}
	if keep_count >= ids.size():
		for id in ids:
			status[id] = "kept"
		return {"kept": ids.duplicate(), "eliminated": [], "protected": [], "cutoff": -INF, "uncertain": false, "status_by_id": status}

	var ranked := ids.duplicate()
	ranked.sort_custom(func(a, b):
		var sa := float(scores[a])
		var sb := float(scores[b])
		if sa != sb:
			return sa > sb
		return int(a) < int(b)
	)
	var cutoff := float(scores[ranked[keep_count - 1]])
	var kept: Array = []
	var eliminated: Array = []
	var protected: Array = []
	for id in ranked:
		var sc := float(scores[id])
		if sc >= cutoff:
			kept.append(id)
			status[id] = "uncertain" if uncertain_global else "kept"
		elif immune_ids.has(id):
			kept.append(id)
			protected.append(id)
			status[id] = "protected"
		else:
			eliminated.append(id)
			status[id] = "uncertain" if uncertain_global else "eliminated"
	return {
		"kept": kept,
		"eliminated": eliminated,
		"protected": protected,
		"cutoff": cutoff,
		"uncertain": uncertain_global,
		"status_by_id": status,
	}


static func preview_victory(scores: Dictionary, victory_overrides: Array = [], tiebreak_winners: Array = [], unknown_ids: Array = []) -> Dictionary:
	var ids: Array = scores.keys()
	ids.sort_custom(func(a, b): return int(a) < int(b))
	if ids.is_empty():
		return {"winners": [], "tied": [], "override": false, "uncertain": false}
	var active_overrides: Array = []
	for id in ids:
		if victory_overrides.has(id):
			active_overrides.append(id)
	if not active_overrides.is_empty():
		return {"winners": active_overrides, "tied": [], "override": true, "uncertain": not unknown_ids.is_empty()}

	var highest: float = -INF
	var tied: Array = []
	for id in ids:
		var sc := float(scores[id])
		if tied.is_empty() or sc > highest:
			highest = sc
			tied = [id]
		elif sc == highest:
			tied.append(id)
	var winners: Array = tied.duplicate()
	if tied.size() > 1:
		var decisive: Array = []
		for id in tied:
			if tiebreak_winners.has(id):
				decisive.append(id)
		winners = decisive if decisive.size() == 1 else []
	return {
		"winners": winners,
		"tied": tied,
		"override": false,
		"uncertain": not unknown_ids.is_empty(),
	}


## 在整桌基准战果上叠加各战区预期增量后，预览指定座位的淘汰/终局结论。
static func preview_table_outcome(bot_id: int, base_scores: Dictionary, score_deltas: Dictionary, round_context: Dictionary) -> Dictionary:
	var final_scores := {}
	for id in base_scores:
		final_scores[id] = float(base_scores[id]) + float(score_deltas.get(id, 0.0))
	for id in score_deltas:
		if not final_scores.has(id):
			final_scores[id] = float(score_deltas[id])
	var unknown_ids: Array = round_context.get("unknown_ids", [])
	var mode := str(round_context.get("mode", "normal"))
	if mode == "final":
		var vic := preview_victory(final_scores, round_context.get("victory_overrides", []), round_context.get("tiebreak_winners", []), unknown_ids)
		var win_status := "uncertain" if bool(vic.uncertain) else ("win" if vic.winners.has(bot_id) else "lose")
		return {"mode": "final", "scores": final_scores, "victory": vic, "status": win_status, "uncertain": bool(vic.uncertain)}
	if mode == "climax":
		var keep_count := int(round_context.get("keep_count", -1))
		var cli := preview_climax(final_scores, keep_count, round_context.get("immune_ids", []), unknown_ids)
		var my_status := str(cli.status_by_id.get(bot_id, "uncertain" if bool(cli.uncertain) else "eliminated"))
		return {"mode": "climax", "scores": final_scores, "climax": cli, "status": my_status, "uncertain": bool(cli.uncertain)}
	return {"mode": "normal", "scores": final_scores, "status": "normal", "uncertain": not unknown_ids.is_empty()}


## 由当局配置判断某回合所处模式（"normal" / "climax" / "final"），不写死固定轮数。
static func mode_for_round(round_id: int, total_rounds: int, climax_keep_counts: Dictionary) -> String:
	if round_id >= maxi(1, total_rounds):
		return "final"
	if climax_keep_counts.has(round_id):
		var raw: Variant = climax_keep_counts[round_id]
		var keep_val: int = int(raw.number) if raw is BaseNumber else int(raw)
		if keep_val > 0:
			return "climax"
	return "normal"
