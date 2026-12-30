extends RefCounted

## AI 阶段主动能力与令咒执行助手（从 rule_bot.gd 拆分）。
## 复用 ActionRules 与 EffectManager 正式入口，不在 AI 内复制规则。

const Planner = preload("res://scripts/system/ai/effect_planner.gd")
const Search = preload("res://scripts/system/ai/group_search.gd")
const Gate = preload("res://scripts/system/ai/bot_action_gate.gd")


static func activate_phase_abilities(bot, bot_id: int) -> void:
	for _attempt in range(16):
		var effect: BaseEffect = bot._next_phase_ability(bot_id)
		if effect == null: return
		if EffectManager.request_manual_activation(effect, bot_id):
			bot.resolve_active_effect(effect, bot_id)
		if EffectManager.is_waiting_for_choice(): return


static func activate_phase_abilities_async(bot, bot_id: int, tree: SceneTree) -> void:
	for _attempt in range(16):
		if not SessionGeneration.validate_context(bot.source_context).ok or GameProgress.current_player_id != bot_id: return
		var effect: BaseEffect = bot._next_phase_ability(bot_id)
		if effect == null: return
		if EffectManager.request_manual_activation(effect, bot_id):
			await bot.resolve_active_effect_async(effect, bot_id, tree)
		if EffectManager.is_waiting_for_choice(): return


static func fulfill_action_requirements(bot, bot_id: int) -> void:
	for requirement in ActionRules.requirements(bot_id):
		if !ActionRules.unmet(str(requirement), bot_id):
			continue
		match str(requirement):
			ActionRules.COMMAND_SPELL_USED:
				use_one_command_spell(bot, bot_id, true)
			_:
				pass


static func fulfill_action_requirements_async(bot, bot_id: int, tree: SceneTree) -> void:
	for requirement in ActionRules.requirements(bot_id):
		if ActionRules.unmet(str(requirement), bot_id) and str(requirement) == ActionRules.COMMAND_SPELL_USED:
			await use_one_command_spell_async(bot, bot_id, tree, true)


static func _try_spell(bot, bot_id: int, effect: BaseEffect, force: bool) -> bool:
	if effect == null:
		return false
	if not force and not Gate.should_use_command_spell(bot_id, GameDataManager.find_player_data(bot_id), effect):
		return false
	# 前置与后续阶段能力扫描共用本次机会的尝试记录。
	bot.sync_phase_attempt_scope(bot_id)
	return bot.mark_phase_effect_attempted(effect) or force


static func use_one_command_spell(bot, bot_id: int, force: bool = false) -> bool:
	var budget: int = mini(bot.search_budget, 16) if bot.fast_mode else Search.NODE_BUDGET
	for card in GetPlCommandSpellOutGame.new().exec(bot_id):
		var effects: Array = card.get("_effects") if card != null else []
		for eff in effects:
			if not _try_spell(bot, bot_id, eff, force):
				continue
			if EffectManager.request_manual_activation(eff, bot_id):
				var plan: Dictionary = Planner.plan(eff, bot_id, force, budget)
				bot.apply_effect_plan(eff, plan)
				if plan.activate: return true
	return false


static func use_one_command_spell_async(bot, bot_id: int, tree: SceneTree, force: bool = false) -> bool:
	for card in GetPlCommandSpellOutGame.new().exec(bot_id):
		var effects: Array = card.get("_effects") if card != null else []
		for eff in effects:
			if not _try_spell(bot, bot_id, eff, force):
				continue
			if EffectManager.request_manual_activation(eff, bot_id):
				var plan: Dictionary = await Planner.plan_async(eff, bot_id, tree, force)
				if plan.get("cancelled", false): return false
				bot.apply_effect_plan(eff, plan)
				if plan.activate: return true
	return false


static func command_spell_needed(pl_data: Dictionary, bot_id: int) -> bool:
	var resolved_id: int = bot_id if bot_id >= 0 else int(pl_data.get("player_id", GameProgress.current_player_id))
	return Gate.should_use_command_spell(resolved_id, pl_data)
