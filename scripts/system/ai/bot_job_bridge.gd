extends RefCounted

const Snapshot = preload("res://scripts/system/ai/regular_play_snapshot.gd")
const Worker = preload("res://scripts/system/ai/bot_worker.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
const Search = preload("res://scripts/system/ai/group_search.gd")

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
		for card in GetPlCommandSpellOutGame.new().exec(bot_id):
			var effects: Array = card.get("_effects") if card != null else []
			for eff in effects:
				if eff is BaseEffect and manual.has(eff) and bot.mark_phase_effect_attempted(eff):
					return {"effect": eff, "force": force_spell}
	var phase_eff: BaseEffect = bot._next_phase_ability(bot_id, manual)
	if phase_eff == null:
		return {}
	return {"effect": phase_eff, "force": ActionRules.required_effects(bot_id).has(phase_eff)}

static func build_regular_play_token(bot_id: int, payment: Dictionary, candidates: Array, data: Dictionary, baseline: int, search_budget: int, search_timeout_usec: int) -> Dictionary:
	return {
		"bot_id": bot_id,
		"round": GameProgress.current_round,
		"phase": GameProgress.current_phase_index,
		"payment": payment,
		"candidates": candidates.duplicate(),
		"baseline": baseline,
		"state_sig": Snapshot.state_signature(bot_id, data, candidates, baseline),
		"search_budget": search_budget,
		"search_timeout_usec": search_timeout_usec,
	}

static func prepare_regular_play_job(bot, bot_id: int) -> Dictionary:
	if bot == null or bot.fast_mode or RegularPlay.completed(bot_id):
		return {}
	var payment: Dictionary = RegularPlay.payment_quote(bot_id, bot.source_context)
	if payment.is_empty():
		return {}
	var candidates: Array = RegularPlay.candidates(bot_id)
	var round_id: int = GameProgress.current_round
	var data: Dictionary = GameDataManager.find_player_data(bot_id)
	if data.is_empty() or bool(data.get("is_out", false)):
		return {}
	var baseline: int = int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))
	var eval_ctx: Dictionary = Evaluator.build_context(bot_id, data, round_id, baseline)
	var snap: Dictionary = Snapshot.try_build(bot_id, payment, candidates, data, eval_ctx, baseline)
	if snap.is_empty():
		return {}
	return {
		"snapshot": snap,
		"token": build_regular_play_token(bot_id, payment, candidates, data, baseline, bot.search_budget, bot.search_timeout_usec),
	}

static func build_effect_token(bot_id: int, effect: BaseEffect, force: bool) -> Dictionary:
	return {
		"bot_id": bot_id,
		"effect": effect,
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
	bot._submit_search(host, bot_id, result)
	if SessionGeneration.validate_context(bot.source_context).ok and GameProgress.current_player_id == bot_id and not EffectManager.is_waiting_for_choice():
		GameProgress.end_current_player_action(bot.source_context)
		host.refresh_all_ui()
