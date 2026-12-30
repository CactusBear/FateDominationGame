extends RefCounted

const Rules = preload("res://scripts/system/regular_play_rules.gd")

static func extra_requirement_match(card, cards:Array, hidden_flags:Array, extra:Array) -> Dictionary:
	if not (card is BaseHandCard):
		return {"matched": false, "ignore_skill_magic_limit": false}
	var has_extra_req:bool = false
	for requirement in card._play_requirements:
		if not (requirement is Dictionary) or str(requirement.get("type", "")) != "extra_with_batch":
			continue
		has_extra_req = true
		var req_attrs:Array = requirement.get("attributes", [])
		var need_count:int = int(requirement.get("count", 1))
		var count:int = 0
		for j in range(cards.size()):
			var other = cards[j]
			if extra.has(other) or other == card or not (other is BaseAttack or other is BaseSkill):
				continue
			# 有属性前置（如 2 张迅捷攻击）时必须明置才视作具有属性攻击；无属性前置时同批常规出牌即可计入
			if not req_attrs.is_empty() and bool(hidden_flags[j]):
				continue
			var matches:bool = true
			for attribute in req_attrs:
				if not other._attributes.has(attribute):
					matches = false
					break
			if matches:
				count += 1
		if count >= need_count:
			return {
				"matched": true,
				"ignore_skill_magic_limit": bool(requirement.get("ignore_skill_magic_limit", false))
			}
	if not has_extra_req and card._need_extra_play:
		var base_others:int = 0
		for j in range(cards.size()):
			var other = cards[j]
			if not extra.has(other) and other != card and (other is BaseAttack or other is BaseSkill):
				base_others += 1
		if base_others >= 1:
			return {"matched": true, "ignore_skill_magic_limit": false}
	return {"matched": false, "ignore_skill_magic_limit": false}

static func batch_extra_qualifies(card, cards:Array, hidden_flags:Array, extra:Array) -> bool:
	return bool(extra_requirement_match(card, cards, hidden_flags, extra).get("matched", false))

static func _has_ignore_skill_limit_extra_req(card) -> bool:
	if not (card is BaseHandCard):
		return false
	for requirement in card._play_requirements:
		if requirement is Dictionary and str(requirement.get("type", "")) == "extra_with_batch" and bool(requirement.get("ignore_skill_magic_limit", false)):
			return true
	return false

static func _can_ever_be_extra(card) -> bool:
	if not (card is BaseHandCard):
		return false
	if card._need_extra_play:
		return true
	for requirement in card._play_requirements:
		if requirement is Dictionary and str(requirement.get("type", "")) == "extra_with_batch":
			return true
	return false

static func batch_extra_info(id:int, cards:Array, hidden_flags:Array, min_base:int = -1, payment:Dictionary = {}) -> Dictionary:
	if GameDataManager.find_player_data(id).is_empty():
		return {"extra": [], "ignore_skill_limit": []}
	if min_base < 0:
		min_base = int(group_contract(id, payment).get("min", Rules.minimum(id)))
	var floor_base:int = maxi(1, min_base)
	var committed:int = Rules.played_count(id)
	var extra:Array = []
	# 第一遍优先放入 _need_extra_play 的牌（它们不能占基础常规槽位），第二遍放入可选追加牌
	for pass_idx in range(2):
		for i in range(cards.size()):
			var card = cards[i]
			if not (card is BaseHandCard) or bool(hidden_flags[i]) or extra.has(card):
				continue
			if pass_idx == 0 and not card._need_extra_play:
				continue
			if pass_idx == 1 and card._need_extra_play:
				continue
			var proposed:Array = extra.duplicate()
			proposed.append(card)
			if committed + cards.size() - proposed.size() < floor_base:
				continue
			var valid:bool = true
			for candidate in proposed:
				if not batch_extra_qualifies(candidate, cards, hidden_flags, proposed):
					valid = false
					break
			if valid:
				extra = proposed
	var ignore_skill_limit:Array = []
	for candidate in extra:
		var matched:Dictionary = extra_requirement_match(candidate, cards, hidden_flags, extra)
		if bool(matched.get("ignore_skill_magic_limit", false)):
			ignore_skill_limit.append(candidate)
	return {"extra": extra, "ignore_skill_limit": ignore_skill_limit}

static func batch_extra_cards(id:int, cards:Array, hidden_flags:Array) -> Array:
	return batch_extra_info(id, cards, hidden_flags).get("extra", [])

static func _greedy_affordable_count(cards:Array, budget:float, d:Dictionary) -> int:
	if cards.is_empty():
		return 0
	if d.get("is_magic_immune", false):
		return cards.size()
	var costs:Array = []
	for c in cards:
		costs.append(Rules.cost(c, d))
	costs.sort()
	var rem:float = budget
	var count:int = 0
	for c_cost in costs:
		if rem + 1e-6 >= float(c_cost):
			rem -= float(c_cost)
			count += 1
		else:
			break
	return count

# 动态计算当前玩家常规出牌的可达契约：
# 1. 战场存在至少一种明置方案时，维持必须至少 1 张明置，必打下限收敛为 min(minimum, 可达基础张数)；
# 2. 战场没有任何牌可明置时，退入“展示所有手牌后全暗置出牌”，放开明置要求并尽力暗置打出；
# 3. 非战场时放开明置要求，必打下限收敛为 min(minimum, 可达基础张数)。
static func group_contract(id:int, payment:Dictionary = {}) -> Dictionary:
	if payment.is_empty():
		payment = Rules.payment_quote(id)
	var d:Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty():
		return {"min": 0, "limit": 0, "require_faceup": false, "reveal_hand_fallback": false}
	var raw_min:int = Rules.minimum(id)
	var max_limit:int = Rules.limit(id)
	var committed:int = Rules.played_count(id)
	var had_faceup:bool = Rules.has_faceup(id)
	var avail:Array = Rules.candidates(id)
	var s_magic:float = Rules.start_magic(id)
	var cur_magic:float = d.magic.number

	var hidden_base:Array = []
	var faceup_base:Array = []
	var extra_only_cards:Array = []
	for c in avail:
		if not (c is BaseHandCard):
			continue
		if c._need_extra_play:
			extra_only_cards.append(c)
			continue
		if Rules.mode_basic(id, c, true, cur_magic, s_magic, false, payment, false):
			hidden_base.append(c)
		if Rules.mode_basic(id, c, false, cur_magic, s_magic, false, payment, false):
			faceup_base.append(c)

	var non_hidden_faceup:Array = []
	for c in faceup_base:
		if not hidden_base.has(c):
			non_hidden_faceup.append(c)

	var max_any_base:int = committed + hidden_base.size() + _greedy_affordable_count(non_hidden_faceup, cur_magic, d)
	if not Rules.battlefield(d):
		return {
			"min": mini(raw_min, mini(max_limit, max_any_base)),
			"limit": max_limit,
			"require_faceup": false,
			"reveal_hand_fallback": false
		}

	var best_faceup_base:int = 0
	if had_faceup:
		best_faceup_base = max_any_base
	else:
		for first in faceup_base:
			var rem:float = cur_magic if d.is_magic_immune else cur_magic - Rules.cost(first, d)
			var count:int = 1
			for h in hidden_base:
				if h != first:
					count += 1
			var others_paid:Array = []
			for f in non_hidden_faceup:
				if f != first:
					others_paid.append(f)
			count += _greedy_affordable_count(others_paid, rem, d)
			if committed + count > best_faceup_base:
				best_faceup_base = committed + count
		# 特殊边界：基础牌全暗置，但存在满足条件的明置追加牌（如《固有结界》下 2 张暗置基础牌 + 明置【干将·莫邪】）
		if best_faceup_base == 0 and not hidden_base.is_empty() and not extra_only_cards.is_empty():
			var take_n:int = mini(max_limit, hidden_base.size())
			var sample_cards:Array = hidden_base.slice(0, take_n)
			var sample_flags:Array = []
			for _i in range(take_n):
				sample_flags.append(true)
			for ex in extra_only_cards:
				if not Rules.mode_basic(id, ex, false, cur_magic, s_magic, false, payment, false):
					continue
				var test_cards:Array = sample_cards.duplicate()
				var test_flags:Array = sample_flags.duplicate()
				test_cards.append(ex)
				test_flags.append(false)
				if batch_extra_qualifies(ex, test_cards, test_flags, [ex]):
					best_faceup_base = committed + take_n
					break

	if best_faceup_base > 0:
		return {
			"min": mini(raw_min, mini(max_limit, best_faceup_base)),
			"limit": max_limit,
			"require_faceup": true,
			"reveal_hand_fallback": false
		}
	var hidden_cap:int = mini(max_limit, committed + hidden_base.size())
	var fallback_min:int = mini(raw_min, hidden_cap)
	return {
		"min": fallback_min,
		"limit": max_limit,
		"require_faceup": false,
		"reveal_hand_fallback": hidden_cap > 0
	}

static func can_play_group_prefix(id:int, cards:Array, hidden_flags:Array, allow_magic_overdraft:bool = false, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	if !GameData.player_data_library.has(id) or Rules.completed(id):
		return false
	if cards.size() != hidden_flags.size():
		return false
	var d:Dictionary = GameDataManager.find_player_data(id)
	if d.is_out or GameProgress.current_player_id != id or not GameProgress.is_phase_for(id, "action"):
		return false
	if PlayerBuffsHaveEffect.new().exec(CannotPlayCardsEffect.EFFECT_NAME, id):
		return false
	var avail:Array = Rules.candidates(id)
	var seen:Array = []
	var magic:float = d.magic.number
	var start_magic:float = Rules.start_magic(id)
	for i in range(cards.size()):
		var card = cards[i]
		var hidden:bool = bool(hidden_flags[i])
		if seen.has(card) or not avail.has(card):
			return false
		# 前缀阶段若该卡拥有追加免 8 魔力声明，先按乐观模式放行，最终在 can_submit_group 中严格复核是否真成了追加牌
		var optimistic_ignore:bool = (not hidden) and _has_ignore_skill_limit_extra_req(card)
		if not Rules.mode_basic(id, card, hidden, magic, start_magic, allow_magic_overdraft, payment, optimistic_ignore):
			return false
		seen.append(card)
		if not hidden and not d.is_magic_immune:
			magic -= Rules.cost(card, d)
	return true

static func can_submit_group(id:int, cards:Array, hidden_flags:Array, allow_magic_overdraft:bool = false, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	if cards.is_empty() or not can_play_group_prefix(id, cards, hidden_flags, allow_magic_overdraft, payment):
		return false
	var d:Dictionary = GameDataManager.find_player_data(id)
	var contract:Dictionary = group_contract(id, payment)
	var eff_min:int = int(contract.get("min", Rules.minimum(id)))
	var max_limit:int = int(contract.get("limit", Rules.limit(id)))
	var extra_info:Dictionary = batch_extra_info(id, cards, hidden_flags, eff_min, payment)
	var extra_cards:Array = extra_info.get("extra", [])
	var ignore_limit_cards:Array = extra_info.get("ignore_skill_limit", [])

	# 严格复核：1) _need_extra_play 的牌必须作为追加牌明置打出；2) 未进入 ignore_skill_limit 的牌必须通过无豁免校验
	var magic:float = d.magic.number
	var start_magic:float = Rules.start_magic(id)
	for i in range(cards.size()):
		var card = cards[i]
		var hidden:bool = bool(hidden_flags[i])
		if card is BaseHandCard and card._need_extra_play and (hidden or not extra_cards.has(card)):
			return false
		var ignore_skill_limit:bool = (not hidden) and ignore_limit_cards.has(card)
		if not Rules.mode_basic(id, card, hidden, magic, start_magic, allow_magic_overdraft, payment, ignore_skill_limit):
			return false
		if not hidden and not d.is_magic_immune:
			magic -= Rules.cost(card, d)

	var total_base:int = Rules.played_count(id) + cards.size() - extra_cards.size()
	if total_base < eff_min or total_base > max_limit:
		return false
	var faceup:bool = Rules.has_faceup(id)
	for hidden in hidden_flags:
		faceup = faceup or not bool(hidden)
	return not bool(contract.get("require_faceup", false)) or faceup

static func _guaranteed_base_count(id:int, cards:Array, hidden_flags:Array) -> int:
	var count:int = Rules.played_count(id)
	for i in range(cards.size()):
		if bool(hidden_flags[i]) or not _can_ever_be_extra(cards[i]):
			count += 1
	return count

static func _equiv_key(card, d:Dictionary) -> String:
	if not (card is BaseHandCard):
		return ""
	return str([
		card.get_script().resource_path,
		Rules.in_play_zone(d, card),
		Rules.cost(card, d),
		card._attributes,
		card._need_extra_play,
		card._play_requirements,
		card.get("_is_awakened"),
		card.get("_ignore_limit")
	])

static func _can_extend_to_valid_group(id:int, cards:Array, hidden_flags:Array, left:Array, contract:Dictionary, payment:Dictionary, d:Dictionary) -> bool:
	if can_submit_group(id, cards, hidden_flags, false, payment):
		return true
	var max_limit:int = int(contract.get("limit", 0))
	if _guaranteed_base_count(id, cards, hidden_flags) > max_limit:
		return false
	if left.is_empty():
		return false
	var used_magic:float = 0.0
	if not d.is_magic_immune:
		for i in range(cards.size()):
			if not bool(hidden_flags[i]):
				used_magic += Rules.cost(cards[i], d)
	var remaining:float = d.magic.number - used_magic
	var s_magic:float = Rules.start_magic(id)
	var tried_keys:Dictionary = {}
	for idx in range(left.size()):
		var next_card = left[idx]
		var key:String = _equiv_key(next_card, d)
		if key != "" and tried_keys.has(key):
			continue
		tried_keys[key] = true
		var next_left:Array = left.slice(idx + 1)
		for hidden in [false, true]:
			var opt_ignore:bool = (not hidden) and _has_ignore_skill_limit_extra_req(next_card)
			if not Rules.mode_basic(id, next_card, hidden, remaining, s_magic, false, payment, opt_ignore):
				continue
			var next_cards:Array = cards.duplicate()
			var next_hidden:Array = hidden_flags.duplicate()
			next_cards.append(next_card)
			next_hidden.append(hidden)
			if _guaranteed_base_count(id, next_cards, next_hidden) > max_limit:
				continue
			if _can_extend_to_valid_group(id, next_cards, next_hidden, next_left, contract, payment, d):
				return true
	return false

static func pending_modes(id:int, pending_cards:Array, pending_hidden:Array, card, payment:Dictionary = {}) -> Array:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	var result:Array = []
	if pending_cards.has(card):
		return result
	if not pending_cards.is_empty() and not can_play_group_prefix(id, pending_cards, pending_hidden, false, payment):
		return result
	if pending_cards.is_empty():
		if not GameData.player_data_library.has(id) or Rules.completed(id):
			return result
		var d0:Dictionary = GameDataManager.find_player_data(id)
		if d0.is_empty() or d0.is_out or GameProgress.current_player_id != id or not GameProgress.is_phase_for(id, "action"):
			return result
		if PlayerBuffsHaveEffect.new().exec(CannotPlayCardsEffect.EFFECT_NAME, id):
			return result
	var d:Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty():
		return result
	var avail:Array = Rules.candidates(id)
	if not avail.has(card):
		return result
	var contract:Dictionary = group_contract(id, payment)
	var left:Array = avail.duplicate()
	for p in pending_cards:
		left.erase(p)
	left.erase(card)
	for hidden in [false, true]:
		var proposed:Array = pending_cards.duplicate()
		var proposed_hidden:Array = pending_hidden.duplicate()
		proposed.append(card)
		proposed_hidden.append(hidden)
		if not can_play_group_prefix(id, proposed, proposed_hidden, false, payment):
			continue
		if _can_extend_to_valid_group(id, proposed, proposed_hidden, left, contract, payment, d):
			result.append(hidden)
	return result

static func pending_has_legal_add(id:int, pending_cards:Array, pending_hidden:Array, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	if GameDataManager.find_player_data(id).is_empty(): return false
	for card in Rules.candidates(id):
		if not pending_modes(id, pending_cards, pending_hidden, card, payment).is_empty():
			return true
	return false

static func has_legal_add(id: int, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	if GameDataManager.find_player_data(id).is_empty(): return false
	for card in Rules.candidates(id):
		if not Rules.modes(id, card, payment).is_empty(): return true
	return false

static func find_group(id:int, candidate_order:Array = [], payment:Dictionary = {}) -> Dictionary:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	if not GameData.player_data_library.has(id):
		return {}
	var available: Array = Rules.candidates(id)
	var ordered: Array = []
	for card in candidate_order:
		if available.has(card) and not ordered.has(card):
			ordered.append(card)
	for card in available:
		if not ordered.has(card):
			ordered.append(card)
	return find_pending_group(id, [], [], ordered, payment)

## 超时代答必须先找张数最少的合法组，不能把可选追加牌也一同提交。
static func minimum_group(id: int, payment: Dictionary) -> Dictionary:
	var ordered: Array = Rules.candidates(id)
	var first := maxi(1, int(group_contract(id, payment).min))
	for count in range(first, ordered.size() + 1):
		var group := find_pending_group(id, [], [], ordered, payment, count)
		if not group.is_empty(): return group
	return {}

static func find_pending_group(id:int, cards:Array, hidden_flags:Array, ordered:Array, payment:Dictionary, max_cards:int = -1, selectable: Callable = Callable(), budget: Dictionary = {}) -> Dictionary:
	if cards.size() < ordered.size() and (max_cards < 0 or cards.size() < max_cards):
		for card in ordered:
			if cards.has(card):
				continue
			if not budget.is_empty():
				if int(budget.remaining) <= 0:
					budget["hit_limit"] = true
					break
				budget.remaining -= 1
			for hidden in pending_modes(id, cards, hidden_flags, card, payment):
				var next_cards := cards.duplicate()
				var next_hidden := hidden_flags.duplicate()
				next_cards.append(card)
				next_hidden.append(hidden)
				var found := find_pending_group(id, next_cards, next_hidden, ordered, payment, max_cards, selectable, budget)
				if not found.is_empty():
					return found
				if budget.get("hit_limit", false):
					break
	if (not selectable.is_valid() or selectable.call(cards, hidden_flags)) and can_submit_group(id, cards, hidden_flags, false, payment):
		return {"cards":cards, "hidden":hidden_flags}
	return {}
