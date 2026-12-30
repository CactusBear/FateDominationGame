extends RefCounted

const Snapshot = preload("res://scripts/system/ai/regular_play_snapshot.gd")
const Worker = preload("res://scripts/system/ai/bot_worker.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
const Search = preload("res://scripts/system/ai/group_search.gd")
const MovePlanner = preload("res://scripts/system/ai/bot_move_planner.gd")
const FALLBACK_GROUP_NODES := 64

## 行动阶段前置能力与后台任务令牌桥接器：集中维护常规出牌与选项规划的准备、签名与结果回填。
static func take_next_action_prereq(bot, bot_id: int) -> Dictionary:
	if bot == null or bot.fast_mode:
		return {}
	var pl_data: Dictionary = GameDataManager.find_player_data(bot_id)
	if pl_data.is_empty() or bool(pl_data.get("is_out", false)):
		return {}
	var manual: Array = EffectManager.manual_activations(bot_id)
	var scope: String = bot.sync_phase_attempt_scope(bot_id)
	if scope.is_empty():
		return {}
	var need_spell: bool = bot._command_spell_needed(pl_data, bot_id)
	var force_spell: bool = false
	for requirement in ActionRules.requirements(bot_id):
		if ActionRules.unmet(str(requirement), bot_id) and str(requirement) == ActionRules.COMMAND_SPELL_USED:
			need_spell = true
			force_spell = true
	if need_spell:
		const Gate = preload("res://scripts/system/ai/bot_action_gate.gd")
		for card in GetPlCommandSpellOutGame.new().exec(bot_id):
			var effects: Array = card.get("_effects") if card != null else []
			for eff in effects:
				if eff is BaseEffect and manual.has(eff) and (force_spell or Gate.should_use_command_spell(bot_id, pl_data, eff)) and bot.mark_phase_effect_attempted(eff):
					return {"effect": eff, "force": force_spell}
	var phase_eff: BaseEffect = bot._next_phase_ability(bot_id, manual)
	if phase_eff == null:
		return {}
	return {"effect": phase_eff, "force": ActionRules.required_effects(bot_id).has(phase_eff)}

static func build_regular_play_token(bot_id: int, payment: Dictionary, candidates: Array, data: Dictionary, baseline: int, search_budget: int, search_timeout_usec: int, eval_ctx: Dictionary = {}, prebuilt: Dictionary = {}) -> Dictionary:
	var state_sig: Array = prebuilt.get("state_sig", [])
	if state_sig.is_empty():
		state_sig = Snapshot.state_signature(bot_id, data, candidates, baseline)
	var eval_input_sig: Array = prebuilt.get("eval_input_sig", [])
	if eval_input_sig.is_empty():
		eval_input_sig = Evaluator.eval_input_signature(bot_id, data, GameProgress.current_round, baseline)
	var action_seq: int = int(prebuilt.get("action_seq", MovePlanner.action_opportunity_seq(bot_id)))
	return {
		"bot_id": bot_id,
		"round": GameProgress.current_round,
		"phase": GameProgress.current_phase_index,
		"phase_player_index": GameProgress.current_phase_player_index,
		"action_seq": action_seq,
		"payment": payment,
		"candidates": candidates.duplicate(),
		"baseline": baseline,
		"state_sig": state_sig,
		"eval_input_sig": eval_input_sig,
		"search_budget": search_budget,
		"search_timeout_usec": search_timeout_usec,
	}

static func regular_play_attempt_scope(bot_id: int, source: SessionContext) -> Dictionary:
	var payment := RegularPlay.payment_quote(bot_id, source)
	if payment.is_empty() or GameProgress.current_player_id != bot_id:
		return {}
	var data: Dictionary = payment.data
	var candidates := Snapshot.visible_candidates(bot_id)
	var baseline := int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))
	var contract: Dictionary = RegularPlay.Queries.group_contract(bot_id, payment)
	var state_sig: Array = Snapshot.state_signature(bot_id, data, candidates, baseline)
	var action_seq: int = MovePlanner.action_opportunity_seq(bot_id)
	var location: Object = data.get("location")
	var signature := [bot_id, GameProgress.current_round, GameProgress.current_phase_index, GameProgress.current_phase_player_index,
		action_seq, location.get_instance_id() if location != null else 0, GameProgress.effective_phase_mids(bot_id),
		GameData.player_magic_limit(bot_id).number, RegularPlay.Rules.start_magic(bot_id),
		ReleaseTrueName.is_released(bot_id), contract, state_sig]
	return {
		"signature": signature,
		"candidates": candidates,
		"payment": payment,
		"data": data,
		"baseline": baseline,
		"contract": contract,
		"state_sig": state_sig,
		"action_seq": action_seq,
	}

static func group_positions(candidates: Array, cards: Array) -> Array:
	var indices := []
	for card in cards:
		var index := candidates.find(card)
		if index < 0:
			return []
		indices.append(index)
	return indices

static func fallback_regular_play(bot_id: int, source: SessionContext, attempt: Dictionary) -> Dictionary:
	var payment := RegularPlay.payment_quote(bot_id, source)
	if payment.is_empty() or GameProgress.current_player_id != bot_id or not GameProgress.is_phase_for(bot_id, "action") or EffectManager.is_waiting_for_choice():
		return {"outcome": &"stale"}
	var candidates: Array = attempt.get("candidates", [])
	var excluded: Dictionary = attempt.excluded
	var budget := {"remaining": FALLBACK_GROUP_NODES, "hit_limit": false}
	var selectable := func(cards: Array, flags: Array) -> bool:
		return not cards.is_empty() and not excluded.has(str([group_positions(candidates, cards), flags]))
	var group := RegularPlay.Queries.find_pending_group(bot_id, [], [], candidates, payment, -1, selectable, budget)
	if not group.is_empty():
		if RegularPlay.can_submit_group(bot_id, group.cards, group.hidden, false, RegularPlay.payment_quote(bot_id, source)):
			return {"outcome": &"candidate", "group": group}
		return {"outcome": &"stale"}
	if budget.hit_limit:
		return {"outcome": &"stopped", "reason": "fallback search reached its node budget"}
	if not excluded.is_empty():
		return {"outcome": &"stopped", "reason": "all legal candidates were rejected"}
	if RegularPlay.can_end(bot_id, payment):
		return {"outcome": &"can_end"}
	return {"outcome": &"stopped", "reason": "no verified group and action cannot end"}

static func prepare_regular_play_job(bot, bot_id: int, attempt: Dictionary = {}) -> Dictionary:
	if bot == null or bot.fast_mode or RegularPlay.completed(bot_id):
		return {}
	var payment: Dictionary = attempt.get("payment", {})
	if payment.is_empty():
		payment = RegularPlay.payment_quote(bot_id, bot.source_context)
	if payment.is_empty():
		return {}
	var candidates: Array = attempt.get("candidates", []) if attempt.has("candidates") else Snapshot.visible_candidates(bot_id)
	var round_id: int = GameProgress.current_round
	var data: Dictionary = attempt.get("data", {})
	if data.is_empty():
		data = GameDataManager.find_player_data(bot_id)
	if data.is_empty() or bool(data.get("is_out", false)):
		return {}
	var baseline: int = int(attempt.baseline) if attempt.has("baseline") else int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))
	var eval_ctx: Dictionary = Evaluator.build_context(bot_id, data, round_id, baseline)
	var snap: Dictionary = Snapshot.try_build(bot_id, payment, candidates, data, eval_ctx, baseline, attempt.get("contract", {}))
	if snap.is_empty():
		return {}
	return {
		"snapshot": snap,
		"token": build_regular_play_token(bot_id, payment, candidates, data, baseline, bot.search_budget, bot.search_timeout_usec, eval_ctx, attempt),
	}

static func build_effect_token(bot_id: int, effect: BaseEffect, force: bool, snapshot: Dictionary = {}) -> Dictionary:
	if snapshot.is_empty():
		snapshot = preload("res://scripts/system/ai/effect_planner.gd").try_build_option_snapshot(effect, bot_id, force)
	return {
		"bot_id": bot_id,
		"effect": effect,
		"option_snapshot": snapshot,
		"force": force,
		"round": GameProgress.current_round,
		"phase": GameProgress.current_phase_index,
		"effect_sig": Worker.effect_signature(effect),
	}

static func extract_selected_cards(token: Dictionary, bg: Dictionary) -> Array:
	if bool(bg.get("cancelled", false)):
		return []
	var candidates: Array = token.get("candidates", [])
	var cards: Array = []
	for raw_idx in bg.get("indices", []):
		var idx: int = int(raw_idx)
		if idx < 0 or idx >= candidates.size():
			return []
		cards.append(candidates[idx])
	return cards

static func log_search_done(fast_mode: bool, bg: Dictionary, budget: int) -> void:
	if not fast_mode:
		print("AI_SEARCH_DONE nodes=", int(bg.get("nodes", 0)), " timed_out=", bool(bg.get("timed_out", false)), " exhausted=", bool(bg.get("exhausted", false)), " elapsed_usec=", int(bg.get("elapsed_usec", 0)), " budget=", budget)

static func log_effect_estimate(fast_mode: bool, plan: Dictionary) -> void:
	if not fast_mode:
		print("AI_EFFECT_ESTIMATE tier=B estimate=", plan.get("estimate", 0), " activate=", bool(plan.get("activate", false)), " nodes=", int(plan.get("nodes", 0)), " timed_out=", bool(plan.get("timed_out", false)))

static func regular_play_outcome(source: SessionContext, receipt: Dictionary, accepted: Variant, failed: bool = false) -> StringName:
	if not SessionGeneration.validate_context(source).ok:
		return &"stale"
	if failed or EffectManager.runtime_guard_status().paused or receipt.get("outcome") == &"fault":
		return &"fault"
	if EffectManager.is_waiting_for_choice() or receipt.get("outcome") == &"pending":
		return &"pending"
	match receipt.get("outcome"):
		&"completed":
			return &"completed" if accepted == true else &"fault"
		&"rejected":
			return &"rejected" if accepted == false else &"fault"
		&"stale":
			return &"stale"
	return &"fault"

static func can_end_bot_action(source: SessionContext, bot_id: int) -> bool:
	return SessionGeneration.validate_context(source).ok and GameProgress.current_player_id == bot_id and GameProgress.can_end_current_player_action()

static func apply_regular_play_result(host, bot, bot_id: int, bg: Dictionary, token: Dictionary) -> void:
	if bool(bg.get("cancelled", false)):
		return
	var cards: Array = extract_selected_cards(token, bg)
	var hidden: Array = bg.get("hidden", [])
	var result: Dictionary = {
		"group": {"cards": cards, "hidden": hidden} if not cards.is_empty() else {},
		"score": float(bg.get("score", -INF)),
		"nodes": int(bg.get("nodes", 0)),
		"pruned": int(bg.get("pruned", 0)),
		"timed_out": bool(bg.get("timed_out", false)),
		"cancelled": bool(bg.get("cancelled", false)),
		"exhausted": bool(bg.get("exhausted", false)),
		"elapsed_usec": int(bg.get("elapsed_usec", 0)),
	}
	bot.last_search = result
	var outcome: StringName = bot._submit_search(host, bot_id, result)
	if outcome == &"completed" and can_end_bot_action(bot.source_context, bot_id):
		GameProgress.end_current_player_action(bot.source_context)
		host.refresh_all_ui()
