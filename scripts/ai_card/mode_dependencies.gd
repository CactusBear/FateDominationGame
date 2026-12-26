extends RefCounted

const Paths = preload("res://scripts/ai_card/resource_paths.gd")
const Mode = preload("res://scripts/system/match_mode_definition.gd")
const Rules = preload("res://scripts/system/global/initial_match_resources.gd")

static func choices(root:String, library:Dictionary, areas:Dictionary) -> Dictionary:
	var refs := {"maps":areas.keys(), "areas":areas, "rulesets":[], "selections":[], "card_pools":["all"]}
	for doc in library.ruleset:
		if Rules.validate_definition(doc, "ruleset").ok: refs.rulesets.append(doc.id)
	var file := Paths.resolve(root, "selection_modes.json")
	if file != "" and FileAccess.file_exists(file):
		var bytes := FileAccess.get_file_as_bytes(file)
		var config = JSON.parse_string(bytes.get_string_from_utf8())
		if config is Dictionary and config.get("modes") is Array and not config.modes.is_empty():
			# 显式引用无需 default_mode。resolve 会同时校验所有声明并返回全部标识。
			var first = config.modes.front()
			if first is Dictionary and first.get("id") is String:
				var selection := Mode.Selection.resolve(bytes, first.id)
				if selection.ok: refs.selections = selection.by_id.keys().filter(func(id): return id.is_valid_identifier())
	var pools := root.path_join("card_pools")
	if Paths.resolve(pools, "probe.json") != "" and DirAccess.dir_exists_absolute(pools):
		for name in DirAccess.get_files_at(pools):
			if name.get_extension() != "json" or name in MatchSaveContent.GENERATED_FILES: continue
			var path := Paths.resolve(pools, name)
			if path == "": continue
			var pool = JSON.parse_string(FileAccess.get_file_as_string(path))
			if Mode.declaration_error("card_pools/" + name, pool) == "" and pool.get("cards") is Array and pool.get("version") == 1 and pool.id != "all":
				refs.card_pools.append(pool.id)
	return refs

## 与大厅使用相同的 JSON 清单。只在内存替换本次候选，不写回原库。
static func resolve(root:String, doc:Dictionary) -> Dictionary:
	var listing := MatchSaveContent.list_files(root)
	if not listing.ok: return {"ok":false, "error":"内容目录不可读，请检查本地内容库"}
	var jsons := {}
	for relative in listing.files:
		if not MatchSaveContent.is_json(relative): continue
		var path := Paths.resolve(root, relative)
		if path == "": return {"ok":false, "error":"不安全的内容路径 " + relative}
		jsons[relative] = FileAccess.get_file_as_bytes(path)
	jsons["game_modes/%s.json" % doc.id] = JSON.stringify(doc, "", false, true).to_utf8_buffer()
	var resolved := Mode.resolve_snapshot(jsons, doc.id)
	if resolved.ok: resolved.content_id = MatchSaveContent.content_id(jsons)
	return resolved
