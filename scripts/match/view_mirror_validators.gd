extends RefCounted

const IDENTITY_FIELDS := ["name", "image", "visible", "concealed", "zoom_kind", "description", "id", "back_image"]

static func _keys(value: Dictionary, allowed: Array) -> bool:
	for key in value:
		if not allowed.has(key):
			return false
	return true

static func _types(value: Dictionary, required: Dictionary) -> bool:
	for key in required:
		if not value.has(key) or typeof(value[key]) != required[key]:
			return false
	return true

static func _primitive(value, depth: int = 0) -> bool:
	if depth > 32:
		return false
	if value is Array:
		for item in value:
			if not _primitive(item, depth + 1):
				return false
		return true
	if value is Dictionary:
		for key in value:
			if not key is String or not _primitive(value[key], depth + 1):
				return false
		return true
	return typeof(value) in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING]

static func battle_result(value: Dictionary) -> bool:
	for area in value:
		var detail = value[area]
		if not area is String or not detail is Dictionary or not _keys(detail, ["winners", "needs_win", "highest_power", "players", "effective_players", "event_score", "competition_score", "total_score", "powers", "score_gained"]) or not _types(detail, {"winners":TYPE_ARRAY, "needs_win":TYPE_BOOL}) or not detail.has("highest_power"):
			return false
		for key in ["highest_power", "event_score", "competition_score", "total_score"]:
			if detail.has(key) and (typeof(detail[key]) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(detail[key]))):
				return false
		for key in ["winners", "players", "effective_players"]:
			if not detail.get(key, []) is Array: return false
			for player in detail.get(key, []):
				if not player is int or player < 0: return false
		for key in ["powers", "score_gained"]:
			if not detail.get(key, {}) is Dictionary: return false
			for player in detail.get(key, {}):
				if not player is String or not player.is_valid_int() or str(player.to_int()) != player or player.to_int() < 0: return false
				if detail.has("players") and not detail.players.has(player.to_int()): return false
				var entry = detail[key][player]
				if key == "score_gained":
					if typeof(entry) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(entry)): return false
				else:
					var fields := ["power", "bonus", "board", "location_benefit", "total"]
					if not entry is Dictionary or not _keys(entry, fields) or not entry.has_all(fields): return false
					for field in fields:
						if typeof(entry[field]) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(entry[field])): return false
	return true

static func zone_entries(value, private_view: bool, history_private: bool = false) -> bool:
	if not value is Array:
		return false
	var seen: Dictionary = {}
	for entry in value:
		if not entry is Dictionary or not _keys(entry, ["card", "group", "label"]) or not _types(entry, {"card":TYPE_DICTIONARY, "group":TYPE_STRING, "label":TYPE_STRING}):
			return false
		if entry.group not in ["servant", "master", "other", "upgrade"] or not card(entry.card, private_view, history_private) or entry.card.is_empty():
			return false
		if seen.has(entry.card.id): return false
		seen[entry.card.id] = true
	return true

static func held_cards(value, history_private: bool = false) -> bool:
	if not value is Array:
		return false
	var seen: Array = []
	for entry in value:
		if not entry is Dictionary or not _keys(entry, ["card", "group", "label", "played", "unpublished"]) or not _types(entry, {"card": TYPE_DICTIONARY, "group": TYPE_STRING, "label": TYPE_STRING, "played": TYPE_BOOL, "unpublished": TYPE_BOOL}):
			return false
		if entry.group not in ["hand", "master", "servant"] or not card(entry.card, true, history_private) or not entry.card.has_all(["id", "kind", "cost", "power", "back_image", "description"]) or not entry.card.get("visible", false):
			return false
		if seen.has(entry.card.id):
			return false
		seen.append(entry.card.id)
	return true

static func cards(value, private_view: bool = false, history_private: bool = false) -> bool:
	if not value is Array:
		return false
	var seen: Dictionary = {}
	for c in value:
		if not card(c, private_view, history_private) or c.is_empty():
			return false
		if seen.has(c.id): return false
		seen[c.id] = true
	return true

static func card_references_consistent(view: Dictionary) -> bool:
	var all_cards: Array = []
	for player in view.players:
		for key in ["hand_cards", "discard", "played_cards", "residue_cards", "master_skills", "servant_skills", "out_of_game_cards", "command_spells", "special_command_spells"]:
			all_cards.append_array(player.get(key, []))
		for key in ["zone_hand_entries", "held_cards"]:
			for entry in player.get(key, []): all_cards.append(entry.card)
	for area in view.areas: all_cards.append_array(area.events)
	if not view.situation.is_empty(): all_cards.append(view.situation)
	for key in ["event_discard", "situation_discard"]: all_cards.append_array(view.get(key, []))
	for entries in view.get("event_discard_by_source", {}).values(): all_cards.append_array(entries)
	var seen: Dictionary = {}
	for c in all_cards:
		if not seen.has(c.id): seen[c.id] = {}
		var facts: Dictionary = seen[c.id]
		for key in ["concealed", "name", "image", "kind", "cost", "power", "zoom_kind"]:
			if not c.has(key): continue
			if facts.has(key) and facts[key] != c[key]: return false
			facts[key] = c[key]
	return true

static func identity(value) -> bool:
	if not value is Dictionary or not _keys(value, IDENTITY_FIELDS):
		return false
	if value.has("id") and (not value.id is int or value.id <= 0): return false
	if value.has("back_image") and not value.back_image is String: return false
	return _types(value, {"name": TYPE_STRING, "image": TYPE_STRING, "visible": TYPE_BOOL, "concealed": TYPE_BOOL, "description": TYPE_STRING}) and (not value.has("zoom_kind") or value.zoom_kind is String) and value.visible and not value.concealed

static func card(value, private_view: bool = false, history_private: bool = false) -> bool:
	if not value is Dictionary or not _keys(value, ["id", "concealed", "visible", "revealed", "name", "image", "back_image", "kind", "cost", "power", "effects", "zoom_kind", "description", "modification_history", "inactive"]):
		return false
	if value.is_empty():
		return true
	if not _types(value, {"id": TYPE_INT, "concealed": TYPE_BOOL, "visible": TYPE_BOOL}) or value.id <= 0:
		return false
	if value.has("revealed") and not value.revealed is bool:
		return false
	if value.has("back_image") and not value.back_image is String:
		return false
	if value.has("inactive") and (not value.visible or not value.inactive is bool):
		return false
	if value.has("modification_history"):
		if not private_view or not history_private or not value.visible or value.concealed:
			return false
		if not value.modification_history is Array:
			return false
		for record in value.modification_history:
			if not record is Dictionary or not _keys(record, ["type", "detail"]) or not _types(record, {"type": TYPE_STRING, "detail": TYPE_STRING}):
				return false
	if not private_view:
		if value.concealed and value.visible and not value.get("revealed", false):
			return false
		if value.has("effects") and (not value.effects is Array or not value.effects.is_empty()):
			return false
	if not value.visible:
		for field in ["name", "image", "kind", "cost", "power", "effects", "zoom_kind", "description"]:
			if value.has(field):
				return false
		return true
	if not _types(value, {"name": TYPE_STRING, "image": TYPE_STRING}):
		return false
	for field in ["zoom_kind", "description"]:
		if value.has(field) and not value[field] is String:
			return false
	if value.has("kind") and (not value.kind is String or value.kind not in ["card", "attack", "skill"]):
		return false
	for field in ["cost", "power"]:
		if value.has(field) and (typeof(value[field]) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(value[field]))):
			return false
	if value.has("effects"):
		if not value.effects is Array:
			return false
		for id in value.effects:
			if not id is int or id <= 0:
				return false
	return true
