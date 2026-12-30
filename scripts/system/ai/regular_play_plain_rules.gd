extends RefCounted

const PowerModifiers = preload("res://scripts/system/power_modifiers.gd")

const CARD_DEPENDENT_POWER_OPS := [
	"get_player_played_cards",
	"get_shared_attack_attribute",
	"card_power_contribution",
	"get_attack_printed_power",
	"log_exists",
]
const SAFE_KEYWORDS := ["true_name_release", "once_per_game"]
const SAFE_PLAY_REQ_TYPES := ["min_magic", "extra_with_batch"]

static func keywords_snapshot_safe(card) -> bool:
	for kw in card._keywords:
		if not SAFE_KEYWORDS.has(str(kw)):
			return false
	return true

static func play_reqs_snapshot_safe(card) -> bool:
	for req in card._play_requirements:
		if not (req is Dictionary):
			return false
		if not SAFE_PLAY_REQ_TYPES.has(str(req.get("type", ""))):
			return false
	return true

static func capture_extra_reqs(card) -> Array:
	var result: Array = []
	for req in card._play_requirements:
		if not (req is Dictionary) or str(req.get("type", "")) != "extra_with_batch":
			continue
		var attrs: Array = []
		for a in req.get("attributes", []):
			attrs.append(str(a))
		result.append({
			"attributes": attrs,
			"count": int(req.get("count", 1)),
			"ignore_skill_magic_limit": bool(req.get("ignore_skill_magic_limit", false)),
		})
	return result

static func has_opt_ignore(extra_reqs: Array) -> bool:
	for req in extra_reqs:
		if bool(req.get("ignore_skill_magic_limit", false)):
			return true
	return false

static func extra_requirement_match(card_pos: int, indices: Array, flags: Array, extra_positions: Array, card_info: Array) -> Dictionary:
	var info: Dictionary = card_info[int(indices[card_pos])]
	var extra_reqs: Array = info.get("extra_reqs", [])
	for req in extra_reqs:
		var req_attrs: Array = req.get("attributes", [])
		var need_count: int = int(req.get("count", 1))
		var count: int = 0
		for j in range(indices.size()):
			if j == card_pos or extra_positions.has(j):
				continue
			var other: Dictionary = card_info[int(indices[j])]
			if not bool(other.get("is_base_slot", false)):
				continue
			if not req_attrs.is_empty() and bool(flags[j]):
				continue
			var other_attrs: Array = other.get("attrs", [])
			var matches := true
			for a in req_attrs:
				if not other_attrs.has(a):
					matches = false
					break
			if matches:
				count += 1
		if count >= need_count:
			return {"matched": true, "ignore_skill_magic_limit": bool(req.get("ignore_skill_magic_limit", false))}
	if extra_reqs.is_empty() and bool(info.get("need_extra", false)):
		var base_others := 0
		for j in range(indices.size()):
			if j == card_pos or extra_positions.has(j):
				continue
			if bool(card_info[int(indices[j])].get("is_base_slot", false)):
				base_others += 1
		if base_others >= 1:
			return {"matched": true, "ignore_skill_magic_limit": false}
	return {"matched": false, "ignore_skill_magic_limit": false}

static func batch_extra_info(indices: Array, flags: Array, card_info: Array, played_count: int, eff_min: int) -> Dictionary:
	var floor_base: int = maxi(1, eff_min)
	var extra_positions: Array = []
	for pass_idx in range(2):
		for i in range(indices.size()):
			if bool(flags[i]) or extra_positions.has(i):
				continue
			var need_extra: bool = bool(card_info[int(indices[i])].get("need_extra", false))
			if pass_idx == 0 and not need_extra:
				continue
			if pass_idx == 1 and need_extra:
				continue
			var proposed: Array = extra_positions.duplicate()
			proposed.append(i)
			if played_count + indices.size() - proposed.size() < floor_base:
				continue
			var valid := true
			for pos in proposed:
				if not bool(extra_requirement_match(int(pos), indices, flags, proposed, card_info).get("matched", false)):
					valid = false
					break
			if valid:
				extra_positions = proposed
	var ignore_positions: Array = []
	for pos in extra_positions:
		if bool(extra_requirement_match(int(pos), indices, flags, extra_positions, card_info).get("ignore_skill_magic_limit", false)):
			ignore_positions.append(int(pos))
	return {"extra": extra_positions, "ignore_skill_limit": ignore_positions}

static func guaranteed_base_count(indices: Array, flags: Array, card_info: Array, played_count: int) -> int:
	var count: int = played_count
	for i in range(indices.size()):
		if bool(flags[i]) or not bool(card_info[int(indices[i])].get("can_ever_be_extra", false)):
			count += 1
	return count

static func expr_uses_card_dependent_op(value) -> bool:
	if value is Array:
		for item in value:
			if expr_uses_card_dependent_op(item):
				return true
	elif value is Dictionary:
		if value.has("func_name") and CARD_DEPENDENT_POWER_OPS.has(str(value.get("func_name", ""))):
			return true
		for k in value:
			if expr_uses_card_dependent_op(value[k]):
				return true
	return false

static func board_power_sig() -> Array:
	var sig: Array = []
	var board: Array = [MapData.active_situation] if MapData.active_situation != null else []
	for area in MapData.areas:
		board.append_array(area._events)
	for card in board:
		if card != null:
			sig.append([0 if card._is_concealed else card.get_instance_id(), bool(card._is_concealed)])
	return sig

## 将不依赖出牌组合的场面战力查询快照成纯值修正列表；遇到依赖出牌/目标引用的复杂查询则返回 ok=false 退回分片搜索。
static func try_capture_board_mods(bot_id: int, data: Dictionary, counts: CardCountsPower) -> Dictionary:
	var board: Array = [MapData.active_situation] if MapData.active_situation != null else []
	for area in MapData.areas:
		board.append_array(area._events)
	var has_any := false
	var q := BoardPowerQuery.new()
	q.player_id = bot_id
	q.played_cards_view = []
	q.concealed_overrides = {}
	for source in board:
		if source == null or source._is_concealed:
			continue
		for eff in source._effects:
			if eff._power_query.is_empty():
				continue
			has_any = true
			if expr_uses_card_dependent_op(eff._power_query):
				return {"ok": false}
			q.effect = eff
			q.variables.clear()
			q.evaluate(eff._power_query)
	if not has_any:
		return {"ok": true, "mods": [], "existing": [], "base_subtotal": 0, "benefit": 0}
	var pure_mods: Array = []
	for item in PowerModifiers.ordered(bot_id, q.modifiers):
		var step: int = int(item.get("step", 0))
		if step == 3:
			continue
		if step == 1 or item.get("target") != null or item.get("exclude") != null:
			return {"ok": false}
		var attrs: Array = []
		for a in item.get("attrs", []):
			attrs.append(str(a))
		var allowed: Array = []
		for n in item.get("allowed", []):
			allowed.append(int(n))
		var m := {
			"step": step,
			"attrs": attrs,
			"category": str(item.get("category", "")),
			"minimum": int(item.get("minimum", -1)),
			"allowed": allowed,
		}
		if item.get("set") != null:
			m["set"] = int(item["set"])
		if item.has("factor"):
			m["factor"] = int(item["factor"])
		if item.has("add"):
			m["add"] = int(item["add"])
		pure_mods.append(m)
	var existing: Array = []
	for card in data.get("played_cards", []):
		if card is BaseHandCard and counts.counts_when_played(card, card._is_concealed, bot_id):
			var attrs: Array = []
			for a in card._attributes:
				attrs.append(str(a))
			var cat = card.get("_category")
			existing.append({"power": int(card._power.number), "attrs": attrs, "category": str(cat) if cat != null else ""})
	var base_subtotal: int = int(data.power.number) + int(data.total_power_bonus.number)
	var benefit: int = GetEffectiveLocationBenefit.new().exec(bot_id)
	return {"ok": true, "mods": pure_mods, "existing": existing, "base_subtotal": base_subtotal, "benefit": benefit}

static func resolve_plain_total(subtotal: int, benefit: int, cards: Array, mods: Array) -> int:
	var values: Array = []
	var basics: Array = []
	for c in cards:
		var p: int = int(c.power)
		values.append(p)
		basics.append(p)
	var change: int = 0
	for item in mods:
		var step: int = int(item.step)
		if step <= 2:
			var cat: String = str(item.category)
			var minimum: int = int(item.minimum)
			var allowed: Array = item.allowed
			var attrs: Array = item.attrs
			for ci in range(cards.size()):
				var card: Dictionary = cards[ci]
				var base_p: int = int(basics[ci])
				if cat != "" and str(card.category) != cat:
					continue
				if minimum >= 0 and base_p < minimum:
					continue
				if not allowed.is_empty() and not allowed.has(base_p):
					continue
				if not attrs.is_empty():
					var matched := false
					for a in attrs:
						if card.attrs.has(a):
							matched = true
							break
					if not matched:
						continue
				var old_v: int = int(values[ci])
				var next_v: int = int(item["set"]) if item.has("set") else old_v
				next_v = next_v * int(item.get("factor", 1)) + int(item.get("add", 0))
				values[ci] = next_v
				change += next_v - old_v
		else:
			var cur_total: int = subtotal + benefit + change
			var next_total: int = int(item["set"]) if item.has("set") else cur_total
			next_total = next_total * int(item.get("factor", 1)) + int(item.get("add", 0))
			change += next_total - cur_total
	return subtotal + benefit + change
