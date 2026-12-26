extends RefCounted

const Mode = preload("res://scripts/system/match_mode_definition.gd")
const MapDefinition = preload("res://scripts/system/map_definition.gd")
const Rules = preload("res://scripts/system/global/initial_match_resources.gd")
const KINDS := {"maps": "地图", "rulesets": "规则集", "game_modes": "对局模式"}
var entries := {}
var _documents := {}
var _selection_bytes := PackedByteArray()
var _root := ""

func include_card(path: String, data: Dictionary) -> void:
	_documents[path.trim_prefix(_root).trim_prefix("/")] = data

func scan(root: String, problems: PackedStringArray) -> void:
	entries.clear()
	_documents.clear()
	_root = root
	_selection_bytes.clear()
	var selection_path := root.path_join("selection_modes.json")
	if FileAccess.file_exists(selection_path):
		var config := JSON.new()
		var bytes := FileAccess.get_file_as_bytes(selection_path)
		if config.parse(bytes.get_string_from_utf8()) == OK:
			_documents["selection_modes.json"] = config.data
			_selection_bytes = bytes
	for folder in KINDS.keys() + ["card_pools"]:
		var dir := DirAccess.open(root.path_join(folder))
		if dir == null:
			continue
		for file in dir.get_files():
			if file.get_extension().to_lower() != "json" or dir.is_link(file):
				continue
			var relative: String = folder.path_join(file)
			var path := root.path_join(relative)
			var raw := FileAccess.get_file_as_string(path)
			var parser := JSON.new()
			if parser.parse(raw) != OK:
				problems.append(path)
				continue
			var issue := Mode.declaration_error(relative, parser.data)
			var progress := {}
			if issue.is_empty():
				match folder:
					"maps": issue = MapDefinition.validate(parser.data, relative).get("error", "")
					"rulesets":
						var prepared := Rules.validate_definition(parser.data, relative)
						if prepared.ok:
							progress = prepared.resources.progress_rules
						else:
							issue = prepared.error
			if not issue.is_empty():
				problems.append(issue)
				continue
			var data: Dictionary = parser.data
			_documents[relative] = data
			if folder == "card_pools":
				continue
			var title: String = data.name if data.get("name") is String and not data.name.strip_edges().is_empty() else data.id
			entries[relative] = {"kind": KINDS[folder], "title": title, "internal": data.id,
				"path": path, "data": data, "raw": raw, "progress": progress}

# 打开时才校验卡池、选人容量和战区兼容名。任一依赖异常时，其余有效引用仍可单独查看。
func describe_mode(entry: Dictionary) -> Dictionary:
	var data: Dictionary = entry.data
	var resolved := Mode.resolve(_documents, entry.internal)
	var pool := str(data.get("card_pool", ""))
	var selection := str(data.get("selection", ""))
	var selection_mode: Dictionary = resolved.get("selection", {})
	if selection_mode.is_empty() and not _selection_bytes.is_empty():
		selection_mode = Mode.Selection.resolve(_selection_bytes, selection).get("mode", {})
	return entry.merged({
		"issue": resolved.get("error", ""),
		"map": entries.get("maps/%s.json" % str(data.get("map", "")), {}),
		"ruleset": entries.get("rulesets/%s.json" % str(data.get("ruleset", "")), {}),
		"selection": selection_mode,
		"pool": _documents.get("card_pools/%s.json" % pool, {}),
		"card_count": resolved.get("cards", {}).size()})

func groups(kind: String, query: String) -> Array:
	var result := {}
	for entry in entries.values():
		if kind != "全部" and kind != entry.kind:
			continue
		if query != "" and entry.raw.findn(query) < 0 and entry.title.findn(query) < 0:
			continue
		var group: Dictionary = result.get_or_add(entry.kind, {"kind": entry.kind, "character": {}, "cards": []})
		group.cards.append(entry)
	return result.values()
