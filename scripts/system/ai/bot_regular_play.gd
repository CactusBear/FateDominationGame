extends RefCounted

## AI 常规出牌搜索构建、快速随机策略与提交处理助手（从 rule_bot.gd 拆分）。
## 保持与快照搜索共用同一套纯值评分与上界函数；规则合法性与支付仍由 RegularPlay 复核。

const Search = preload("res://scripts/system/ai/group_search.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
const Snapshot = preload("res://scripts/system/ai/regular_play_snapshot.gd")
const JobBridge = preload("res://scripts/system/ai/bot_job_bridge.gd")
const SeatsQuery = preload("res://scripts/match/match_seat_query.gd")
const Builder = preload("res://scripts/match/view_builder.gd")
const RuleRandom = preload("res://scripts/match/rule_random.gd")
const SamplingSelector = preload("res://scripts/system/ai/bot_sampling_selector.gd")


static func play_regular_cards(bot, host, bot_id: int) -> StringName:
	if RegularPlay.completed(bot_id):
		return &"completed"
	if bot.fast_mode:
		return play_fast_random_cards(bot, host, bot_id)
	var attempt: Dictionary = host.regular_play_attempt(bot_id)
	var search = make_search(bot, bot_id, attempt.excluded)
	var started: int = Time.get_ticks_usec()
	var raw_res: Dictionary = search.run_sync()
	if not bool(raw_res.get("cancelled", false)) and raw_res.has("frontier"):
		var attempt_cands: Array = attempt.get("candidates", [])
		var fallback_idx := {"cards": JobBridge.group_positions(attempt_cands, raw_res.group.get("cards", [])), "hidden": raw_res.group.get("hidden", [])} if not raw_res.group.is_empty() else {}
		var refined := SamplingSelector.refine_search_result(raw_res.get("frontier", []), fallback_idx, float(raw_res.get("score", -INF)), Evaluator.build_context(bot_id, GameDataManager.find_player_data(bot_id), GameProgress.current_round, int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))), bot.search_budget)
		if bool(refined.get("sampling_triggered", false)):
			var picked_cards: Array = []
			for i in refined.group.get("cards", []):
				if int(i) >= 0 and int(i) < attempt_cands.size():
					picked_cards.append(attempt_cands[int(i)])
			raw_res["group"] = {"cards": picked_cards, "hidden": refined.group.get("hidden", [])}
			raw_res["score"] = float(refined.get("score", raw_res.score))
		raw_res["sampling_triggered"] = bool(refined.get("sampling_triggered", false))
		raw_res["sampling_changed"] = bool(refined.get("sampling_changed", false))
		raw_res["sampling_reason"] = str(refined.get("sampling_reason", ""))
	bot.last_search = raw_res
	bot.last_search["elapsed_usec"] = Time.get_ticks_usec() - started
	return submit_search(bot, host, bot_id, bot.last_search)


static func play_fast_random_cards(bot, host, bot_id: int) -> StringName:
	var query = SeatsQuery.new(Builder.new(), bot.source_context)
	var payment: Dictionary = query.payment_quote(bot_id)
	var candidates: Array = Snapshot.visible_candidates(bot_id)
	var attempt: Dictionary = host.regular_play_attempt(bot_id)
	RuleRandom.shuffle(candidates)
	var chosen_cards: Array = []
	var chosen_flags: Array = []
	var best_cards: Array = []
	var best_flags: Array = []
	for card in candidates:
		var modes: Array = RegularPlay.pending_modes(bot_id, chosen_cards, chosen_flags, card, payment)
		if modes.is_empty(): continue
		var flag = RuleRandom.pick(modes)
		chosen_cards.append(card)
		chosen_flags.append(flag)
		var positions := JobBridge.group_positions(attempt.get("candidates", []), chosen_cards)
		if not attempt.excluded.has(str([positions, chosen_flags])) and RegularPlay.can_submit_group(bot_id, chosen_cards, chosen_flags, false, payment):
			best_cards = chosen_cards.duplicate()
			best_flags = chosen_flags.duplicate()
	bot.last_search = {"cancelled": false, "group": {"cards": best_cards, "hidden": best_flags} if not best_cards.is_empty() else {}, "nodes": candidates.size(), "timed_out": false, "exhausted": true, "elapsed_usec": 0}
	return submit_search(bot, host, bot_id, bot.last_search)


static func submit_search(bot, host, bot_id: int, result: Dictionary) -> StringName:
	if not bot.fast_mode:
		print("AI_SEARCH_DONE nodes=", int(result.get("nodes", 0)), " timed_out=", bool(result.get("timed_out", false)), " exhausted=", bool(result.get("exhausted", false)), " elapsed_usec=", int(result.get("elapsed_usec", 0)), " budget=", bot.search_budget)
	if result.cancelled or not SessionGeneration.validate_context(bot.source_context).ok or GameProgress.current_player_id != bot_id:
		return &"stale"
	if EffectManager.is_waiting_for_choice():
		return &"pending"
	var group: Dictionary = result.group
	var attempt: Dictionary = host.regular_play_attempt(bot_id)
	var may_end: bool = bot.fast_mode and result.get("exhausted", false) and RegularPlay.can_end(bot_id)
	if group.is_empty() and not bot.fast_mode:
		var fallback := JobBridge.fallback_regular_play(bot_id, bot.source_context, attempt)
		match fallback.outcome:
			&"candidate": group = fallback.group
			&"can_end": may_end = true
			&"stopped":
				host.stop_ai_regular_play(bot_id, fallback.reason)
				return &"stopped"
			_: return &"stale"
	var outcome: StringName = &"no_candidate"
	if not group.is_empty():
		var positions := JobBridge.group_positions(attempt.get("candidates", []), group.cards)
		if positions.is_empty():
			return &"stale"
		var key := str([positions, group.hidden])
		if attempt.excluded.has(key):
			return &"rejected"
		var receipt := {}
		var accepted := RegularPlay.submit_group(bot_id, group.cards, group.hidden, false, bot.source_context, receipt)
		outcome = JobBridge.regular_play_outcome(bot.source_context, receipt, accepted)
		if outcome == &"rejected":
			host.remember_regular_play_rejection(bot_id, attempt, key)
	elif may_end and RegularPlay.finalize(bot_id, true, bot.source_context):
		outcome = &"completed"
	if outcome == &"fault":
		host.stop_ai_regular_play(bot_id)
	if outcome == &"completed" and RegularPlay.completed(bot_id):
		host.clear_regular_play_rejections()
		var logs := GameLog.query({"type": "play", "actor": bot_id, "data": {"extra": false}}, 0, 1)
		if !logs.is_empty():
			host.ai_record_played_card(bot_id, logs[0].object)
	return outcome


static func make_search(bot, bot_id: int, excluded: Dictionary = {}, prepared: Dictionary = {}):
	var payment: Dictionary = prepared.get("payment", {})
	if payment.is_empty():
		var query = SeatsQuery.new(Builder.new(), bot.source_context)
		payment = query.payment_quote(bot_id)
	var candidates: Array = prepared.get("candidates", []) if prepared.has("candidates") else Snapshot.visible_candidates(bot_id)
	var round_id: int = GameProgress.current_round
	var phase: int = GameProgress.current_phase_index
	var data: Dictionary = prepared.get("data", {})
	if data.is_empty():
		data = GameDataManager.find_player_data(bot_id)
	var baseline: int = int(prepared.baseline) if prepared.has("baseline") else int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))
	var eval_ctx: Dictionary = Evaluator.build_context(bot_id, data, round_id, baseline)
	var options := Snapshot.try_build_play_options(bot_id, payment, candidates, data, prepared.get("contract", {}))
	var queries := Snapshot.play_queries(options) if not options.is_empty() else {}
	var card_info: Array = options.get("cards", [])
	var positions: Dictionary = {}
	for i in candidates.size():
		positions[candidates[i]] = i
		if options.is_empty():
			card_info.append(Evaluator.capture_candidate(candidates[i], data))
	var indices_for := func(cards: Array) -> Array:
		return cards.map(func(card): return positions[card])
	var counts := CardCountsPower.new()
	var dynamic: bool = not data.get("power_modifiers", []).is_empty() or Snapshot.has_dynamic_board_power()
	# 评分后会立即比较同一组合的常规与压力战果。仅在本次比较内复用动态威力。
	var preview := {}
	var power_query := func(cards: Array, flags: Array) -> float:
		var preview_power: int = 0
		for i in range(cards.size()):
			if counts.counts_when_played(cards[i], flags[i], bot_id): preview_power += int(cards[i]._power.number)
		return float(GetPlayerTotalPower.breakdown(bot_id, preview_power, cards, flags).get("total", -INF))
	var score_query: Callable = func(cards: Array, flags: Array) -> float:
		var indices: Array = indices_for.call(cards)
		var total: float = power_query.call(cards, flags)
		preview.indices = indices
		preview.hidden = flags.duplicate()
		preview.total = total
		return Evaluator.evaluate_group_plain(eval_ctx, total, indices, flags, card_info)
	var modes_query: Callable = func(cards: Array, flags: Array, card) -> Array:
		if not queries.is_empty():
			return queries.modes.call(indices_for.call(cards), flags, positions[card])
		return RegularPlay.pending_modes(bot_id, cards, flags, card, payment)
	var legal_query: Callable = func(cards: Array, flags: Array) -> bool:
		if not excluded.is_empty() and excluded.has(str([indices_for.call(cards), flags])): return false
		if not queries.is_empty():
			return queries.legal.call(indices_for.call(cards), flags)
		return RegularPlay.can_submit_group(bot_id, cards, flags, false, payment)
	var upper_query: Callable = func(cards: Array, flags: Array, start: int) -> float:
		if dynamic: return INF
		var value: float = baseline
		for i in cards.size():
			if counts.counts_when_played(cards[i], flags[i], bot_id): value += int(cards[i]._power.number)
		for i in range(start, candidates.size()): value += maxi(0, int(candidates[i]._power.number))
		return Evaluator.evaluate_upper_bound_plain(eval_ctx, value, indices_for.call(cards), flags, card_info)
	var equivalent_query: Callable = func(card) -> Variant:
		if dynamic or not excluded.is_empty(): return null
		return Snapshot.card_equiv_key(card, RegularPlay.in_play_zone(data, card))
	var current_query: Callable = func() -> bool:
		return RegularPlay.payment_quote_is_current(bot_id, payment) and GameProgress.current_player_id == bot_id and GameProgress.current_round == round_id and GameProgress.current_phase_index == phase and not GameProgress.is_game_over and not data.get("is_out", false) and not EffectManager.is_waiting_for_choice()
	var power_idx_fn := func(idx_arr: Array, flags: Array) -> float:
		if preview.get("indices") == idx_arr and preview.hidden == flags:
			return preview.total
		var sel_cards: Array = idx_arr.map(func(i): return candidates[int(i)])
		return power_query.call(sel_cards, flags)
	var base_frontier_fn := SamplingSelector.make_frontier_hook(eval_ctx, card_info, bot.search_budget, power_idx_fn)
	var frontier_query := Callable()
	if base_frontier_fn.is_valid():
		frontier_query = func(cur_f: Array, cards: Array, flags: Array, score_val: float) -> Array:
			return base_frontier_fn.call(cur_f, indices_for.call(cards), flags, score_val)
	var search := Search.new(candidates, modes_query, legal_query, score_query, upper_query, equivalent_query, current_query, bot.search_budget, bot.search_timeout_usec)
	if frontier_query.is_valid():
		search.frontier_hook = frontier_query
	return search
