extends RefCounted

static func candidates(id: int) -> Array:
	var d: Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return []
	var zone_cards: Array = play_zone_cards(d)
	var cards: Array = zone_cards.duplicate()
	cards.append_array(d.servant_skills)
	cards.append_array(d.master_skills)
	cards.append_array(d.side.skills)
	var master = d.get("master")
	if master != null:
		cards.append_array(master._specials.get("SKILLS", []))
		cards.append_array(master._specials.get("ATTACKS", []))
	var unique: Array = []
	for card in cards:
		if not (card is BaseHandCard) or card._is_activating or d.played_cards.has(card) or unique.has(card):
			continue
		if (d.deck.has(card) or d.discard.has(card)) and not zone_cards.has(card):
			continue
		unique.append(card)
	return unique

static func play_zone_cards(d: Dictionary) -> Array:
	var result: Array = []
	for zone in play_zone_arrays(d):
		for card in zone:
			if not result.has(card):
				result.append(card)
	return result

static func play_zone_arrays(d: Dictionary) -> Array:
	var paths = d.get("regular_play_zones", ["hand_cards"])
	if not (paths is Array):
		paths = ["hand_cards"]
	var arrays: Array = []
	for path in paths:
		var node = d
		for part in str(path).split("/"):
			node = node.get(part) if node is Dictionary else null
		if node is Array and not arrays.has(node):
			arrays.append(node)
	return arrays

static func in_play_zone(d: Dictionary, card) -> bool:
	for zone in play_zone_arrays(d):
		if zone.has(card):
			return true
	return false

static func _operation(func_name:String) -> RefCounted:
	return AllOperations.create_instance_of(func_name)

static func take_from_source(d: Dictionary, card) -> void:
	for zone in play_zone_arrays(d):
		_operation("remove_from_array").exec(card, zone)
	_operation("remove_from_array").exec(card, d.hand_cards)
	_operation("remove_from_array").exec(card, d.servant_skills)
	_operation("remove_from_array").exec(card, d.master_skills)
	_operation("remove_from_array").exec(card, d.side.skills)

static func completed(id: int) -> bool:
	return not GameLog.query({"type": "regular_play", "actor": id}, 0).is_empty()

static func played_count(id: int) -> int:
	return GameLog.query({"type":"play", "actor":id, "data":{"extra":false}}, 0).size()

static func minimum(id: int) -> int:
	var d: Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return -1
	var n = d.get("regular_play_min", BaseNumber.new(2))
	return maxi(0, int(n.number if n is BaseNumber else n))

static func limit(id: int, source:Variant = null) -> int:
	if source != null and not SessionGeneration.validate_context(source).ok: return -1
	var d: Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return -1
	var n = d.get("play_limit", BaseNumber.new(2))
	return maxi(0, int(n.number if n is BaseNumber else n))

static func battlefield(d: Dictionary) -> bool:
	var loc = d.get("location")
	if loc == null or !(loc.get_from() is BaseMapArea):
		return false
	return loc.get_from()._score_need_win

static func cost(card: BaseHandCard, d: Dictionary) -> float:
	var discount: float = card._cost_discount.number
	if card is BaseAttack:
		discount += d.attack_cost_discount.number
	return maxf(0, card._cost.number - discount)

static func start_magic(id: int) -> float:
	var logs := GameLog.query({"type":"regular_play_start", "actor":id}, 0, 1)
	if logs.is_empty():
		return GameDataManager.get_player_data(id).magic.number
	return float(logs[0].data.get("magic", 0))

static func has_faceup(id: int) -> bool:
	for e in GameLog.query({"type":"play", "actor":id, "data":{"extra":false}}, 0):
		if not bool(e.data.get("concealed", false)):
			return true
	return false

static func member_context(id:int, source:Variant) -> Dictionary:
	if not SessionGeneration.validate_context(source).ok: return {}
	var d:Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return {}
	if not d.get("magic") is BaseNumber: return {}
	return {"id":id, "data":d, "source":source, "magic":d.magic}

static func source_member_is_current(context:Dictionary) -> bool:
	if typeof(context.get("id")) != TYPE_INT or not context.get("data") is Dictionary or not context.get("magic") is BaseNumber: return false
	if not SessionGeneration.validate_context(context.get("source")).ok: return false
	var d:Dictionary = GameDataManager.find_player_data(context.id)
	return not d.is_empty() and is_same(d, context.data) and is_same(d.get("magic"), context.magic)

static func context_is_current(context:Dictionary) -> bool:
	if context.is_empty() or not source_member_is_current(context): return false
	var ticket:Dictionary = GameLog.fact_transaction_status(context.transaction_id)
	if ticket.status != GameLog.FactTransactionStatus.PENDING or ticket.generation != context.generation: return false
	var d:Dictionary = GameDataManager.find_player_data(context.id)
	return not d.is_empty() and is_same(d, context.data) and is_same(d.get("magic"), context.magic)

static func payment_quote(id:int, source:Variant = null) -> Dictionary:
	return member_context(id, RegisterObjectEffects.captured_context(source))

static func payment_quote_is_current(id:int, payment:Dictionary) -> bool:
	return source_member_is_current(payment) and payment.id == id

static func faceup_allowed(card: BaseHandCard, id: int, start_magic_val = null, allow_magic_overdraft:bool = false, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = payment_quote(id)
	if payment.is_empty() or not source_member_is_current(payment) or payment.id != id: return false
	var d: Dictionary = payment.data
	if not PlayRules.can_play(card, d): return false
	if card is BaseSkill and not card._is_awakened: return false
	var threshold: float = d.magic.number if start_magic_val == null else float(start_magic_val)
	if not in_play_zone(d, card) and not d.is_magic_immune and not d.ignore_skill_zone_magic_limit:
		if not (card is BaseSkill and card._ignore_limit) and threshold < GameData.skill_zone_magic_limit.number: return false
	return PayMagic.can_pay(BaseNumber.new(cost(card, d)), id, minf(d.magic.number, GameData.player_magic_limit(id).number), allow_magic_overdraft, payment.source, payment.data, payment.magic)

static func mode_basic(id: int, card, hidden: bool, magic: float, start_magic_val: float, allow_magic_overdraft:bool = false, payment:Dictionary = {}) -> bool:
	var d: Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return false
	if not candidates(id).has(card) or not PlayRules.board_allows(card, d): return false
	if hidden:
		return in_play_zone(d, card) and card is BaseAttack and not card._need_extra_play
	return faceup_allowed(card, id, start_magic_val, allow_magic_overdraft, payment) and PayMagic.can_pay(BaseNumber.new(cost(card, d)), id, magic, allow_magic_overdraft, payment.get("source"), payment.get("data"), payment.get("magic"))

static func path_exists(id: int, cards: Array, magic: float, count: int, faceup: bool, start_magic_val: float, payment:Dictionary) -> bool:
	var d: Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return false
	if count >= minimum(id) and (not battlefield(d) or faceup): return true
	if count >= limit(id): return false
	for card in cards:
		for hidden in [false, true]:
			if not mode_basic(id, card, hidden, magic, start_magic_val, false, payment): continue
			var left := cards.duplicate(); left.erase(card)
			var next_magic := magic if hidden or d.is_magic_immune else magic - cost(card, d)
			if path_exists(id, left, next_magic, count + 1, faceup or not hidden, start_magic_val, payment): return true
	return false

static func can_add(id: int, card, hidden: bool, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = payment_quote(id)
	if not GameData.player_data_library.has(id) or completed(id): return false
	var d: Dictionary = GameDataManager.get_player_data(id)
	if d.is_out or GameProgress.current_player_id != id or not GameProgress.is_phase_for(id, "action"): return false
	if PlayerBuffsHaveEffect.new().exec(CannotPlayCardsEffect.EFFECT_NAME, id): return false
	var count := played_count(id)
	if count >= limit(id): return false
	var s_magic := start_magic(id)
	if not mode_basic(id, card, hidden, d.magic.number, s_magic, false, payment): return false
	var left := candidates(id); left.erase(card)
	var next_magic: float = d.magic.number if hidden or d.is_magic_immune else d.magic.number - cost(card, d)
	return path_exists(id, left, next_magic, count + 1, has_faceup(id) or not hidden, s_magic, payment)

static func modes(id: int, card, payment:Dictionary = {}) -> Array:
	if payment.is_empty(): payment = payment_quote(id)
	var result := []
	for hidden in [false, true]:
		if can_add(id, card, hidden, payment): result.append(hidden)
	return result
