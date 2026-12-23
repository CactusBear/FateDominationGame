extends RefCounted

## AI 战术效用评估器（纯只读启发层，不改写任何规则状态、不写死具体角色或卡名）：
## 1. 基于 IsEngaged / RegularPlay.battlefield / LoadSituation.climax_situations 动态识别当前争夺态势；
## 2. 为常规出牌组合计入战力边际收益、魔力消耗、一次性技能区底牌消耗与早期首次真名解放暴露代价；
## 3. 提供与 evaluate_group 严格数学可采纳（Admissible）的分支定界上界，保证 GroupSearch 剪枝既快又不丢最优解；
## 4. 为令咒主动充魔与可选阶段主动能力提供态势门控，避免第 1 回合无脑全员烧令咒+裸开真名。

const MANA_UNIT_COST := 0.30
const SKILL_ZONE_CARD_COST := 1.6
const HIGH_COST_NOBLE_EXTRA := 2.2
const HIGH_COST_THRESHOLD := 6.0


static func build_context(bot_id: int, pl_data: Dictionary, round_id: int, baseline_power: int) -> Dictionary:
	var battlefield: bool = RegularPlay.battlefield(pl_data)
	var engaged: bool = battlefield and IsEngaged.new().exec(bot_id)
	var already_released: bool = ReleaseTrueName.is_released(bot_id)
	var total_rounds: int = maxi(1, int(_num(GameProgress.total_rounds, 11.0)))
	var is_climax: bool = LoadSituation.climax_situations.has(round_id) or GameProgress.climax_keep_counts.has(round_id) or round_id >= maxi(4, total_rounds - 2)
	var low_life: bool = _is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

	var opp_count: int = 0
	var max_opp_power: int = 0
	var unacted_opps: int = 0
	var loc = pl_data.get("location")
	var area: BaseMapArea = loc.get_from() as BaseMapArea if loc != null and loc.get_from() is BaseMapArea else null
	if engaged and area != null:
		var self_rep: int = GameDataManager.represented_id(bot_id)
		for other in GameDataManager.get_board_player_ids():
			var other_id: int = int(other)
			if other_id == bot_id or GameDataManager.represented_id(other_id) == self_rep:
				continue
			var od: Dictionary = GameDataManager.get_player_data_readonly(other_id)
			if bool(od.get("is_out", false)):
				continue
			var oloc = od.get("location")
			if oloc != null and oloc.get_from() == area:
				opp_count += 1
				var opwr: int = int(GetPlayerTotalPower.breakdown(other_id).get("total", 0))
				if opwr > max_opp_power:
					max_opp_power = opwr
				if not RegularPlay.completed(other_id):
					unacted_opps += 1

	var target_win_power: int = max_opp_power + (4 if unacted_opps > 0 else 1)
	var urgency: float = 1.0
	if is_climax:
		urgency += 0.35
	if low_life:
		urgency += 0.25

	var reveal_penalty: float = 0.0
	if not already_released:
		if not engaged:
			reveal_penalty = 18.0
		elif is_climax:
			reveal_penalty = 0.0
		elif round_id <= 1:
			reveal_penalty = 10.5
		elif round_id == 2:
			reveal_penalty = 4.8
		elif round_id == 3:
			reveal_penalty = 1.2
		else:
			reveal_penalty = 0.0
		if low_life:
			reveal_penalty *= 0.45

	return {
		"bot_id": bot_id,
		"pl_data": pl_data,
		"round_id": round_id,
		"baseline": baseline_power,
		"battlefield": battlefield,
		"engaged": engaged,
		"opp_count": opp_count,
		"target_win_power": target_win_power,
		"urgency": urgency,
		"is_climax": is_climax,
		"low_life": low_life,
		"already_released": already_released,
		"reveal_penalty": reveal_penalty,
		"is_magic_immune": bool(pl_data.get("is_magic_immune", false)),
	}


static func evaluate_group(ctx: Dictionary, total_power: float, cards: Array, flags: Array) -> float:
	if total_power <= -1e15:
		return -INF
	return _power_utility(ctx, total_power) - prefix_penalty(ctx, cards, flags)


## 分支定界严格可采纳上界：_power_utility 单调非减，prefix_penalty 随追加卡牌单调非减，
## 故对任意扩展牌组 (cards', flags') 恒有 evaluate_upper_bound >= evaluate_group。
static func evaluate_upper_bound(ctx: Dictionary, max_possible_power: float, prefix_cards: Array, prefix_flags: Array) -> float:
	if max_possible_power == INF:
		return INF
	return _power_utility(ctx, max_possible_power) - prefix_penalty(ctx, prefix_cards, prefix_flags)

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
	return _power_utility(ctx, total_power) - prefix_penalty_plain(ctx, indices, flags, card_info)

static func evaluate_upper_bound_plain(ctx: Dictionary, max_possible_power: float, indices: Array, flags: Array, card_info: Array) -> float:
	if max_possible_power == INF:
		return INF
	return _power_utility(ctx, max_possible_power) - prefix_penalty_plain(ctx, indices, flags, card_info)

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


static func prefix_penalty(ctx: Dictionary, cards: Array, flags: Array) -> float:
	var pl_data: Dictionary = ctx.get("pl_data", {})
	var immune: bool = bool(ctx.get("is_magic_immune", false))
	var already_released: bool = bool(ctx.get("already_released", false))
	var penalty: float = 0.0
	var will_reveal: bool = false
	for i in range(cards.size()):
		var card = cards[i]
		var hidden: bool = bool(flags[i]) if i < flags.size() else false
		if hidden or card == null:
			continue
		var is_hand: bool = card is BaseHandCard
		var cost: float = RegularPlay.cost(card, pl_data) if is_hand else 0.0
		var in_play: bool = RegularPlay.in_play_zone(pl_data, card)
		penalty += _card_penalty(is_hand, cost, in_play, _num(card.get("_cost"), 0.0), immune)
		if not already_released and not will_reveal and card_reveals_true_name(card):
			will_reveal = true
	if will_reveal:
		penalty += float(ctx.get("reveal_penalty", 0.0))
	return penalty


static func should_use_command_spell(bot_id: int, pl_data: Dictionary, effect: BaseEffect = null) -> bool:
	var cs_num: int = int(_num(pl_data.get("command_spell_count"), 0.0))
	if cs_num <= 0:
		return false
	var magic_num: float = _num(pl_data.get("magic"), 0.0)
	var battlefield: bool = RegularPlay.battlefield(pl_data)
	# 非战斗区域（魔术工房/侦察）绝不主动烧令咒充魔
	if not battlefield:
		return false
	var engaged: bool = IsEngaged.new().exec(bot_id)
	var round_id: int = GameProgress.current_round
	var total_rounds: int = maxi(1, int(_num(GameProgress.total_rounds, 11.0)))
	var is_climax: bool = LoadSituation.climax_situations.has(round_id) or GameProgress.climax_keep_counts.has(round_id) or round_id >= maxi(4, total_rounds - 2)
	var low_hp: bool = _is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

	# 战场上但当前无人同格：仅当魔力枯竭至连手牌最低费明牌都出不起（否则无法满足战场至少 1 明牌）时才救急
	if not engaged:
		return magic_num <= 0.0 and not _has_affordable_hand_faceup(pl_data, magic_num)

	# 交战状态下：
	# 第 1~2 回合为前期试探，只有魔力枯竭打不出常规手牌，或已处于淘汰濒危/高潮淘汰局时才交令咒
	if round_id <= 2 and not is_climax and not low_hp:
		return magic_num <= 1.0 and not _has_affordable_hand_faceup(pl_data, magic_num)

	# 中后期交战：魔力偏低（<=2），或高潮/淘汰濒危/余咒充裕且充魔能跨过技能区门槛打决胜技能时使用
	if magic_num <= 2.0:
		return true
	if not bool(pl_data.get("is_magic_immune", false)) and not bool(pl_data.get("ignore_skill_zone_magic_limit", false)):
		var limit_magic: float = _num(GameData.skill_zone_magic_limit, 8.0)
		var spell_gain: float = _estimate_command_spell_magic_gain(effect)
		if (is_climax or low_hp or (round_id >= 4 and cs_num >= 2)) and magic_num < limit_magic and magic_num + spell_gain >= limit_magic:
			if _has_awakened_skill_zone_card(pl_data):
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
	var total_rounds: int = maxi(1, int(_num(GameProgress.total_rounds, 11.0)))
	var is_climax: bool = LoadSituation.climax_situations.has(round_id) or GameProgress.climax_keep_counts.has(round_id) or round_id >= maxi(4, total_rounds - 2)
	var engaged: bool = RegularPlay.battlefield(pl_data) and IsEngaged.new().exec(bot_id)
	var low_hp: bool = _is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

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


static func _has_affordable_hand_faceup(pl_data: Dictionary, magic_num: float) -> bool:
	return has_affordable_hand_faceup(pl_data, magic_num)


static func has_affordable_hand_faceup(pl_data: Dictionary, magic_num: float) -> bool:
	for card in RegularPlay.play_zone_cards(pl_data):
		if card is BaseHandCard and RegularPlay.cost(card, pl_data) <= magic_num:
			return true
	return false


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


static func _has_awakened_skill_zone_card(pl_data: Dictionary) -> bool:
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


static func _estimate_command_spell_magic_gain(effect: BaseEffect) -> float:
	if effect != null and effect.numbers is Array and not effect.numbers.is_empty():
		var first_num: float = _num(effect.numbers[0], 0.0)
		if first_num > 0.0:
			return first_num
	return 4.0


static func _is_elimination_threatened(bot_id: int, pl_data: Dictionary, round_id: int, is_climax: bool) -> bool:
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
