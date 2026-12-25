extends RefCounted

const Journal = preload("res://scripts/match/match_journal.gd")

# 选人声明来自本局内容，恢复时不能从当前机器的默认目录推断。
static func resolve_selection(jsons: Dictionary, selection: String, legacy := false) -> Dictionary:
	var bytes = jsons.get("selection_modes.json")
	if not bytes is PackedByteArray: return _failure("缺少 selection_modes.json，请检查内容包")
	var result := preload("res://scripts/selection/selection_catalog.gd").resolve(bytes, selection, true, legacy)
	if not result.ok: return result
	var identity := preload("res://scripts/system/global/default_match_rules.gd").IDENTITY.duplicate()
	identity["selection"] = result.mode.id
	return {"ok":true, "value":identity}


static func _failure(message: String) -> Dictionary:
	return {"ok":false, "error":message}


static func resolve(header: Dictionary, jsons: Dictionary) -> Dictionary:
	if not header.has("match_choice"):
		return _legacy(jsons, "", true)
	var saved = header.match_choice
	if not saved is Dictionary or not saved.get("selection") is String or saved.selection.is_empty():
		return _failure("存档头 match_choice.selection 缺失或无效，请检查存档来源")
	if not header.get("players") is Array or not header.get("assignments") is Dictionary: return _failure("存档阵容无效")
	var expected := resolve_mode(jsons, saved.get("mode"), saved.selection, header.players.size(), header.assignments, true)
	if not expected.ok: return expected
	for key in expected.value:
		if not saved.get(key) is String or saved[key] != expected.value[key]:
			return _failure("存档头 match_choice.%s 为 '%s'，当前仅支持 '%s'，请用匹配的版本打开" % [key,str(saved.get(key)).left(100),expected.value[key]])
	if saved.size() != expected.value.size(): return _failure("存档头 match_choice 含未知字段，请使用匹配的版本")
	return expected


static func collect_start(root: String, start: Dictionary, maintenance: Callable) -> Dictionary:
	var content := MatchSaveContent.collect(root, maintenance)
	if not content.ok: return content
	var selected := resolve_mode(content.jsons, start.get("mode", "standard"), start.selection, start.players.size(), start.assignments)
	if not selected.ok: return selected
	# 存档和实际装载使用同一组卡牌，避免池外事件、局势进入公共牌库。
	for file in content.jsons.keys():
		if preload("res://scripts/system/map_card_references.gd").is_card(file) and not selected.definition.cards.has(file):
			content.jsons.erase(file)
			content.manifest.erase(file)
	content.selected = selected
	return content


static func build(path: String, engine: String, content: Dictionary, start: Dictionary) -> Dictionary:
	var selected: Dictionary = content.selected
	var header := {
		"format":start.format, "engine":engine, "data":content.manifest, "players":start.players,
		"assignments":start.assignments, "order":start.order, "seed":start.seed, "local_id":GameData.player_id,
		"default_master":GameData.default_master, "default_servant":GameData.default_servant,
		"match_id":Journal._digest(var_to_bytes([path, start.seed, engine])).hex_encode(),
		"match_choice":selected.value, "runtime_guard":start.guard.duplicate(true)
	}
	if not start.seats.is_empty(): header["seat_kinds"] = start.seats.duplicate(true)
	return {"ok":true,"value":header,"definition":selected.get("definition", {})}


static func _legacy(jsons: Dictionary, selection: String, implicit: bool) -> Dictionary:
	for path in jsons:
		if path.begins_with("game_modes/") or (path.begins_with("maps/") and path != "maps/fuyuki.json") or (path.begins_with("rulesets/") and path != "rulesets/standard.json"):
			return _failure("旧档不能唯一确定原版模式，请检查 match_choice 和依赖")
	if not jsons.has("maps/fuyuki.json") or not jsons.has("rulesets/standard.json"): return _failure("旧档缺少原版地图或规则")
	var original := resolve_selection(jsons, selection, implicit)
	if not original.ok: return original
	var rules = JSON.parse_string(jsons["rulesets/standard.json"].get_string_from_utf8())
	if not rules is Dictionary: return _failure("旧档标准规则无效")
	var prepared := preload("res://scripts/system/global/initial_match_resources.gd").prepare_definition(rules, "rulesets/standard.json", [], {}, original.value.ruleset)
	if not prepared.ok: return prepared
	var issue := preload("res://scripts/system/map_card_references.gd").check_snapshot(jsons)
	if not issue.is_empty(): return _failure(issue)
	original.definition = prepared
	return original


static func resolve_mode(jsons: Dictionary, mode_id: Variant, selection: String, player_count: int, assignments: Dictionary = {}, restoring := false) -> Dictionary:
	if not mode_id is String: return _failure("对局模式标识无效")
	if restoring and mode_id == "standard" and not jsons.has("game_modes/standard.json"):
		return _legacy(jsons, selection, false)
	var selected := preload("res://scripts/system/match_mode_definition.gd").resolve_snapshot(jsons, mode_id, player_count)
	if not selected.ok: return selected
	var mode: Dictionary = selected.mode
	if not selection.is_empty() and mode.selection != selection: return _failure("对局模式和选人结果不匹配")
	var allowed := {"master":{},"servant":{}}
	for path in selected.cards:
		var card = selected.cards[path]
		for role in allowed:
			if path.begins_with(role + "s/") and card is Dictionary:
				allowed[role][card.get(role + "_name", "")] = true
	for seat in assignments:
		if not assignments[seat] is Dictionary: return _failure("席位 %s 的阵容无效" % seat)
		for role in allowed:
			if not allowed[role].has(assignments[seat].get(role)):
				return _failure("席位 %s 的 %s 不在所选卡池" % [seat, role])
	return {"ok":true,"value":{"mode":mode.id,"map":mode.map,"ruleset":mode.ruleset,"selection":mode.selection},"definition":selected}
