extends RefCounted

const Rules = preload("res://scripts/system/regular_play_rules.gd")

static func batch_extra_qualifies(card, cards:Array, hidden_flags:Array, extra:Array) -> bool:
	for requirement in card._play_requirements:
		if not requirement is Dictionary or str(requirement.get("type", "")) != "extra_with_batch": continue
		var count:int = 0
		for j in range(cards.size()):
			var other = cards[j]
			if extra.has(other) or other == card or not (other is BaseAttack or other is BaseSkill) or bool(hidden_flags[j]): continue
			var matches:bool = true
			for attribute in requirement.get("attributes", []):
				if not other._attributes.has(attribute): matches = false
			if matches: count += 1
		if count >= int(requirement.get("count", 1)): return true
	return false

static func batch_extra_cards(id:int, cards:Array, hidden_flags:Array) -> Array:
	if GameDataManager.find_player_data(id).is_empty(): return []
	var extra:Array = []
	for i in range(cards.size()):
		var card = cards[i]
		if not card is BaseHandCard or bool(hidden_flags[i]): continue
		var proposed:Array = extra.duplicate()
		proposed.append(card)
		if Rules.played_count(id) + cards.size() - proposed.size() < Rules.minimum(id): continue
		var valid:bool = true
		for candidate in proposed:
			if not batch_extra_qualifies(candidate, cards, hidden_flags, proposed): valid = false
		if valid: extra = proposed
	return extra

static func pending_modes(id:int, pending_cards:Array, pending_hidden:Array, card, payment:Dictionary = {}) -> Array:
	if payment.is_empty(): payment = Rules.payment_quote(id)
	var result:Array = []
	if not can_play_group_prefix(id, pending_cards, pending_hidden, false, payment):
		return result
	var d:Dictionary = GameDataManager.find_player_data(id)
	var committed_count:int = Rules.played_count(id)
	if pending_cards.has(card):
		return result
	var used_magic:float = 0.0
	for i in range(pending_cards.size()):
		if not bool(pending_hidden[i]) and not d.is_magic_immune:
			used_magic += Rules.cost(pending_cards[i], d)
	var remaining:float = d.magic.number - used_magic
	var start_magic:float = Rules.start_magic(id)
	for hidden in [false, true]:
		if not Rules.mode_basic(id, card, hidden, remaining, start_magic, false, payment):
			continue
		var proposed:Array = pending_cards.duplicate()
		var proposed_hidden:Array = pending_hidden.duplicate()
		proposed.append(card); proposed_hidden.append(hidden)
		var next_count:int = committed_count + proposed.size() - batch_extra_cards(id, proposed, proposed_hidden).size()
		if next_count > Rules.limit(id):
			continue
		var has_faceup:bool = Rules.has_faceup(id) or not hidden
		for pending_flag in pending_hidden:
			if not bool(pending_flag):
				has_faceup = true
				break
		if Rules.battlefield(d) and next_count >= Rules.minimum(id) and not has_faceup:
			continue
		var left:Array = Rules.candidates(id)
		for pending_card in pending_cards:
			left.erase(pending_card)
		left.erase(card)
		var next_magic:float = remaining if hidden or d.is_magic_immune else remaining - Rules.cost(card, d)
		if not Rules.path_exists(id, left, next_magic, next_count, has_faceup, start_magic, payment):
			continue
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
	var seen:Array = []
	var magic:float = d.magic.number
	var start_magic:float = Rules.start_magic(id)
	for i in range(cards.size()):
		var card = cards[i]
		var hidden:bool = bool(hidden_flags[i])
		if seen.has(card) or not Rules.candidates(id).has(card):
			return false
		if not Rules.mode_basic(id, card, hidden, magic, start_magic, allow_magic_overdraft, payment):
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
	var total_count:int = Rules.played_count(id) + cards.size() - batch_extra_cards(id, cards, hidden_flags).size()
	if total_count < Rules.minimum(id) or total_count > Rules.limit(id):
		return false
	var faceup:bool = Rules.has_faceup(id)
	for hidden in hidden_flags:
		faceup = faceup or not bool(hidden)
	return not Rules.battlefield(d) or faceup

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

static func find_pending_group(id:int, cards:Array, hidden_flags:Array, ordered:Array, payment:Dictionary) -> Dictionary:
	if cards.size() < ordered.size():
		for card in ordered:
			if cards.has(card):
				continue
			for hidden in pending_modes(id, cards, hidden_flags, card, payment):
				var next_cards := cards.duplicate()
				var next_hidden := hidden_flags.duplicate()
				next_cards.append(card)
				next_hidden.append(hidden)
				var found := find_pending_group(id, next_cards, next_hidden, ordered, payment)
				if not found.is_empty():
					return found
	if can_submit_group(id, cards, hidden_flags, false, payment):
		return {"cards":cards, "hidden":hidden_flags}
	return {}
