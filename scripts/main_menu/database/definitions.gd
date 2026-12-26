extends RefCounted

const Mode = preload("res://scripts/system/match_mode_definition.gd")
const MapDefinition = preload("res://scripts/system/map_definition.gd")
const Rules = preload("res://scripts/system/global/initial_match_resources.gd")
const KINDS := {"maps": "地图", "rulesets": "规则集"}
var entries := {}

func scan(root: String, problems: PackedStringArray) -> void:
	entries.clear()
	for folder in KINDS:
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
			entries[relative] = {"kind": KINDS[folder], "title": data.name, "internal": data.id,
				"path": path, "data": data, "raw": raw, "progress": progress}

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
