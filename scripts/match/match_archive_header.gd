extends RefCounted

const Journal = preload("res://scripts/match/match_journal.gd")

# 选人声明来自本局内容，恢复时不能从当前机器的默认目录推断。
static func resolve_selection(jsons: Dictionary, selection: String, legacy := false) -> Dictionary:
	var bytes = jsons.get("selection_modes.json")
	if not bytes is PackedByteArray: return _failure("缺少 selection_modes.json，请检查内容包")
	var config = JSON.parse_string(bytes.get_string_from_utf8())
	if not config is Dictionary or not config.get("modes") is Array:
		return _failure("selection_modes.json 的 modes 应为数组，请检查内容包格式")
	if legacy and config.modes.size() != 1:
		return _failure("旧档缺少 match_choice，selection_modes.json 有 %d 个候选，无法唯一恢复，请用原版本打开" % config.modes.size())
	if selection.is_empty():
		if config.get("default_mode") is String: selection = config.default_mode
	if selection.is_empty() or selection.strip_edges() != selection:
		return _failure("selection_modes.json 的选人标识不能为空或带首尾空白")
	var count := 0
	for item in config.modes:
		if item is Dictionary and item.get("id") == selection: count += 1
	if count != 1:
		return _failure("match_choice.selection '%s' 在 selection_modes.json 的 modes[].id 中匹配 %d 项，请提供唯一声明" % [selection.left(100),count])
	var identity := preload("res://scripts/system/global/default_match_rules.gd").IDENTITY.duplicate()
	identity["selection"] = selection
	return {"ok":true, "value":identity}


static func _failure(message: String) -> Dictionary:
	return {"ok":false, "error":message}


static func resolve(header: Dictionary, jsons: Dictionary) -> Dictionary:
	if not header.has("match_choice"):
		return resolve_selection(jsons, "", true)
	var saved = header.match_choice
	if not saved is Dictionary or not saved.get("selection") is String or saved.selection.is_empty():
		return _failure("存档头 match_choice.selection 缺失或无效，请检查存档来源")
	var expected := resolve_selection(jsons, saved.selection)
	if not expected.ok: return expected
	for key in expected.value:
		if not saved.get(key) is String or saved[key] != expected.value[key]:
			return _failure("存档头 match_choice.%s 为 '%s'，当前仅支持 '%s'，请用匹配的版本打开" % [key,str(saved.get(key)).left(100),expected.value[key]])
	if saved.size() != expected.value.size(): return _failure("存档头 match_choice 含未知字段，请使用匹配的版本")
	return expected


static func build(path: String, engine: String, content: Dictionary, start: Dictionary) -> Dictionary:
	var selected := resolve_selection(content.jsons, start.selection)
	if not selected.ok: return selected
	var header := {
		"format":start.format, "engine":engine, "data":content.manifest, "players":start.players,
		"assignments":start.assignments, "order":start.order, "seed":start.seed, "local_id":GameData.player_id,
		"default_master":GameData.default_master, "default_servant":GameData.default_servant,
		"match_id":Journal._digest(var_to_bytes([path, start.seed, engine])).hex_encode(),
		"match_choice":selected.value, "runtime_guard":start.guard.duplicate(true)
	}
	if not start.seats.is_empty(): header["seat_kinds"] = start.seats.duplicate(true)
	return {"ok":true,"value":header}
