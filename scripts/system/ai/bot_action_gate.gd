extends RefCounted

## AI 阶段动作门控与局面谓词（从 bot_tactical_evaluator.gd 拆分）：
## 为令咒主动充魔、可选阶段主动能力与移动 planner 提供统一的只读判定。

const CardViews = preload("res://scripts/match/view_builder_cards.gd")


static func should_use_command_spell(bot_id: int, pl_data: Dictionary, effect: BaseEffect = null) -> bool:
	var cs_num: int = int(_num(pl_data.get("command_spell_count"), 0.0))
	if cs_num <= 0:
		return false
	var magic_num: float = _num(pl_data.get("magic"), 0.0)
	var battlefield: bool = RegularPlay.battlefield(pl_data)
	if effect == null:
		var available: Array = EffectManager.manual_activations(bot_id)
		for card in GetPlCommandSpellOutGame.new().exec(bot_id):
			if card == null:
				continue
			for candidate in card._effects:
				if candidate is BaseEffect and available.has(candidate) and should_use_command_spell(bot_id, pl_data, candidate):
					return true
		return false
	if effect.has_options():
		var planner = load("res://scripts/system/ai/effect_planner.gd")
		for index in effect._options.size():
			if not EffectManager.is_option_available(effect, index, 1):
				continue
			var funcs: Array = effect._options[index].get("funcs", [])
			if effect._options[index].get("select_location") is Dictionary:
				if planner.relocation_gain(effect, bot_id, effect._options[index].select_location) > 0:
					return true
			elif _funcs_have_name(funcs, "edit_data_number") or _funcs_have_name(funcs, "edit_power"):
				if planner.power_option_value(effect, bot_id, index) > 0:
					return true
	if not battlefield:
		return false
	var spell_gain := estimate_command_spell_magic_gain(effect)
	if not command_spell_unlocks_play(bot_id, pl_data, magic_num, spell_gain):
		return false
	var engaged: bool = IsEngaged.new().exec(bot_id)
	var round_id: int = GameProgress.current_round
	var is_climax := high_stakes_round(round_id)
	var low_hp: bool = is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

	# 战场上但当前无人同格：仅当魔力枯竭至连手牌最低费明牌都出不起（否则无法满足战场至少 1 明牌）时才救急
	if not engaged:
		return magic_num <= 0.0 and not has_affordable_hand_faceup(pl_data, magic_num)

	# 交战状态下：
	# 第 1~2 回合为前期试探，只有魔力枯竭打不出常规手牌，或已处于淘汰濒危/高潮淘汰局时才交令咒
	if round_id <= 2 and not is_climax and not low_hp:
		return magic_num <= 1.0 and not has_affordable_hand_faceup(pl_data, magic_num)

	# 中后期交战：魔力偏低且确有补魔收益（能解锁当前打不出的牌或跨过技能区门槛）时使用；
	# 不假定每枚令咒都有相同选项——传入具体 effect 时按其真实选项读取增益。
	if magic_num <= 2.0:
		return true
	if not bool(pl_data.get("ignore_skill_zone_magic_limit", false)):
		var limit_magic: float = _num(GameData.skill_zone_magic_limit, 8.0)
		if (is_climax or low_hp or (round_id >= 4 and cs_num >= 2)) and magic_num < limit_magic and magic_num + spell_gain >= limit_magic:
			if has_awakened_skill_zone_card(pl_data):
				return true
	return false


static func should_attempt_phase_ability(bot_id: int, effect: BaseEffect) -> bool:
	if effect == null:
		return false
	if ActionRules.required_effects(bot_id).has(effect):
		return true
	var pl_data: Dictionary = GameDataManager.find_player_data(bot_id)
	if pl_data.is_empty():
		return true
	if effect_spends_command_spell(effect):
		return should_use_command_spell(bot_id, pl_data, effect)
	var round_id: int = GameProgress.current_round
	var is_climax := high_stakes_round(round_id)
	var engaged: bool = RegularPlay.battlefield(pl_data) and IsEngaged.new().exec(bot_id)
	var low_hp: bool = is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

	if not ReleaseTrueName.is_released(bot_id) and effect_reveals_true_name(effect):
		if not engaged:
			return false
		if round_id <= 2 and not is_climax and not low_hp:
			return false
	return true


static func card_reveals_true_name(card) -> bool:
	if card == null:
		return false
	var kws = card.get("_keywords")
	if kws is Array and kws.has("true_name_release"):
		return true
	var effs = card.get("_effects")
	if effs is Array:
		for eff in effs:
			if eff is BaseEffect and effect_reveals_true_name(eff):
				return true
	return false


static func effect_reveals_true_name(effect: BaseEffect) -> bool:
	if effect == null:
		return false
	if effect._funcs is Array and _funcs_have_name(effect._funcs, "release_true_name"):
		return true
	if effect._options is Array:
		for opt in effect._options:
			if opt is Dictionary:
				var opt_funcs = opt.get("funcs")
				if opt_funcs is Array and _funcs_have_name(opt_funcs, "release_true_name"):
					return true
	return false


static func effect_spends_command_spell(effect: BaseEffect) -> bool:
	if effect == null:
		return false
	var cost_data = effect._cost
	if cost_data is Dictionary:
		if str(cost_data.get("type", "")).to_lower().contains("command_spell"):
			return true
	elif cost_data is Array:
		for item in cost_data:
			if item is Dictionary and str(item.get("type", "")).to_lower().contains("command_spell"):
				return true
			if item is BaseFunc and str(item._name).contains("command_spell"):
				return true
	if effect._funcs is Array and _funcs_touch_command_spell_cost(effect._funcs):
		return true
	return false


static func _funcs_have_name(funcs: Array, target_name: String) -> bool:
	for fn in funcs:
		if fn is BaseFunc and fn._name == target_name:
			return true
	return false


static func _funcs_touch_command_spell_cost(funcs: Array) -> bool:
	for fn in funcs:
		if not fn is BaseFunc:
			continue
		if fn._name == "cost_command_spell" or fn._name == "spend_command_spell":
			return true
		if fn._name == "edit_data_number" and not fn._parameters.is_empty() and str(fn._parameters[0]) == "command_spell_count":
			if fn._parameters.size() > 2 and _num(fn._parameters[2], 0.0) < 0.0:
				return true
	return false


static func has_affordable_hand_faceup(pl_data: Dictionary, magic_num: float) -> bool:
	for card in RegularPlay.play_zone_cards(pl_data):
		if card is BaseHandCard and RegularPlay.cost(card, pl_data) <= magic_num:
			return true
	return false


static func high_stakes_round(round_id: int) -> bool:
	var total_rounds := maxi(1, int(_num(GameProgress.total_rounds, 1.0)))
	return GameProgress.climax_schedule.has(round_id) or GameProgress.climax_keep_counts.has(round_id) or round_id >= maxi(4, total_rounds - 2)


static func rival_count_in_area(player_id: int, area: BaseMapArea) -> int:
	if area == null: return 0
	var count := 0
	var self_rep: int = GameDataManager.represented_id(player_id)
	for other in GameDataManager.get_board_player_ids():
		var other_id: int = int(other)
		if other_id == player_id or GameDataManager.represented_id(other_id) == self_rep: continue
		var od: Dictionary = GameDataManager.get_player_data_readonly(other_id)
		if bool(od.get("is_out", false)): continue
		var oloc = od.get("location")
		if oloc != null and oloc.get_from() == area: count += 1
	return count


static func has_awakened_skill_zone_card(pl_data: Dictionary) -> bool:
	for zone_key in ["servant_skills", "master_skills"]:
		var arr = pl_data.get(zone_key, [])
		if arr is Array:
			for sk in arr:
				if sk is BaseSkill and sk._is_awakened:
					return true
	var side = pl_data.get("side")
	if side is Dictionary and side.get("skills") is Array:
		for sk in side["skills"]:
			if sk is BaseSkill and sk._is_awakened:
				return true
	return false


static func estimate_command_spell_magic_gain(effect: BaseEffect) -> float:
	if effect != null:
		# 优先从选项实际声明的 edit_magic 中读取增益，避免把不含补魔选项的特殊令咒误当 +4 魔力。
		if effect._options is Array and not effect._options.is_empty():
			var best_gain: float = 0.0
			for index in effect._options.size():
				var opt = effect._options[index]
				if not opt is Dictionary:
					continue
				if is_same(EffectManager.get_pending_active_effect(), effect) and not EffectManager.is_option_available(effect, index, 1):
					continue
				var funcs = opt.get("funcs")
				if not funcs is Array:
					continue
				var opt_gain := _sum_edit_magic(funcs, effect)
				if opt_gain > best_gain:
					best_gain = opt_gain
			return best_gain
		if effect._funcs is Array:
			return _sum_edit_magic(effect._funcs, effect)
		return 0.0
	return 0.0


static func _sum_edit_magic(funcs: Array, effect: BaseEffect) -> float:
	var total: float = 0.0
	for fn in funcs:
		if not fn is BaseFunc or fn._name != "edit_magic" or fn._parameters.size() < 2:
			continue
		var raw_val = fn._parameters[1]
		if raw_val is Dictionary and raw_val.has("number_index"):
			var idx: int = int(raw_val.number_index)
			if idx >= 0 and idx < effect.numbers.size():
				total += _num(effect.numbers[idx], 0.0)
		else:
			total += _num(raw_val, 0.0)
	return total


static func command_spell_unlocks_play(bot_id: int, pl_data: Dictionary, magic_num: float, spell_gain: float) -> bool:
	if spell_gain <= 0.0 or bool(pl_data.get("is_magic_immune", false)):
		return false
	var after_magic := minf(magic_num + spell_gain, GameData.player_magic_limit(bot_id).number)
	if after_magic <= magic_num or RegularPlay.completed(bot_id):
		return false
	var skill_limit: float = _num(GameData.skill_zone_magic_limit, 8.0)
	var ignore_limit: bool = bool(pl_data.get("is_magic_immune", false)) or bool(pl_data.get("ignore_skill_zone_magic_limit", false))
	var room := RegularPlay.limit(bot_id) - RegularPlay.played_count(bot_id)
	for card in RegularPlay.candidates(bot_id):
		if not (card is BaseHandCard) or card._need_extra_play or not PlayRules.can_play(card, pl_data):
			continue
		if room <= 0 and not RegularPlay.Queries.batch_extra_qualifies(card, [], [], []):
			continue
		var in_play: bool = RegularPlay.in_play_zone(pl_data, card)
		var required: float = RegularPlay.cost(card, pl_data)
		if not in_play and not ignore_limit and not (card is BaseSkill and card._ignore_limit):
			required = maxf(required, skill_limit)
		if card is BaseSkill and not card._is_awakened:
			continue
		if required > magic_num and required <= after_magic:
			return true
	return false


static func is_elimination_threatened(bot_id: int, pl_data: Dictionary, round_id: int, is_climax: bool) -> bool:
	# 1. 多命扩展兼容：若规则赋予过 >1 的残机且当前已掉至 1 命及以下（lives 真实键）
	var cur_lives: float = _num(pl_data.get("lives"), 1.0)
	if cur_lives <= 0.0:
		return true
	# 2. 圣杯战争核心淘汰压力：临近或处于高潮淘汰回合（climax_keep_counts），且当前战果落入淘汰线内
	var active_ids: Array = GameDataManager.get_active_player_ids()
	if active_ids.size() <= 1:
		return false
	var nearest_keep: int = -1
	var earliest_climax: int = 999999
	for r_key in GameProgress.climax_keep_counts.keys():
		var r_int: int = int(r_key)
		if r_int < earliest_climax:
			earliest_climax = r_int
		if r_int >= round_id:
			var keep_val: int = int(_num(GameProgress.climax_keep_counts[r_key], 0.0))
			if keep_val > 0 and (nearest_keep < 0 or r_int == round_id):
				nearest_keep = keep_val
				if r_int == round_id:
					break
	if not is_climax and (earliest_climax == 999999 or round_id < earliest_climax - 2):
		return false
	if nearest_keep <= 0 or active_ids.size() <= nearest_keep:
		return false
	var my_score: float = _num(pl_data.get("score"), 0.0)
	var higher_count: int = 0
	var any_nonzero: bool = my_score != 0.0
	for pid in active_ids:
		var other_id: int = int(pid)
		if other_id == bot_id:
			continue
		var od: Dictionary = GameDataManager.get_player_data_readonly(other_id)
		var os: float = _num(od.get("score"), 0.0)
		if os != 0.0:
			any_nonzero = true
		if os > my_score:
			higher_count += 1
	return any_nonzero and higher_count >= nearest_keep


static func _num(v: Variant, fallback: float = 0.0) -> float:
	if v is BaseNumber:
		return float(v.number)
	if v is int or v is float:
		return float(v)
	return fallback
