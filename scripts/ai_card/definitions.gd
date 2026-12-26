extends RefCounted

## 独立定义以 id 命名单文件。卡牌导出配置不决定大厅加载定义的目录。
const Paths = preload("res://scripts/ai_card/resource_paths.gd")
const KINDS := {
	"map":{"id":"map", "shown":"地图", "identity":"id", "folder":"maps"},
	"ruleset":{"id":"ruleset", "shown":"规则集", "identity":"id", "folder":"rulesets"},
	"game_mode":{"id":"game_mode", "shown":"对局模式", "identity":"id", "folder":"game_modes"},
}
const MapImages = preload("res://scripts/system/map_images.gd")
const MapDefinition = preload("res://scripts/system/map_definition.gd")
const Resources = preload("res://scripts/ai_card/resource_check.gd")
const Rules = preload("res://scripts/system/global/initial_match_resources.gd")
const Flow = preload("res://scripts/system/global/match_phase_flow.gd")
const Dependencies = preload("res://scripts/ai_card/mode_dependencies.gd")

static func files(root:String, kind:String) -> Array:
	var folder := root.path_join(KINDS[kind].folder)
	var rows := []
	if Paths.resolve(folder, "probe.json") == "" or not DirAccess.dir_exists_absolute(folder): return rows
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() != "json": continue
		var path := target(root, kind, file.get_basename())
		if path == "": continue
		var doc = JSON.parse_string(FileAccess.get_file_as_string(path))
		if doc is Dictionary:
			rows.append({"path":path, "shown":"%s (%s)" % [doc.get("name", ""), file.get_basename()]})
	return rows

static func query(maker:JsonMaker, root:String, kind:String, library:Dictionary, versions:Dictionary) -> Dictionary:
	var template := maker.blank(kind)
	var refs := {}
	var items := {}
	if kind == "map":
		for key in MapImages.FIELDS: template[key] = ""
		for key in ["map_area", "map_location"]: items[key] = maker.blank(key)
		items.map_edge = {"id":"", "from":"", "to":""}
		refs.images = []
		_images(root.path_join("maps"), "", refs.images)
	elif kind == "ruleset":
		for key in ["ruleset_phase", "ruleset_operation"]: items[key] = maker.blank(key)
		refs = {"operations":Flow.OPERATIONS, "targets":Flow.TARGETS, "max_loop_iterations":Flow.MAX_LOOP_ITERATIONS,
			"route_modes":Rules.Defaults.ROUTE_MODES, "time_points":TimePoints.shown_time_points.keys(),
			"areas":_areas(library), "climax":[]}
		for card in library.situation:
			if card.get("is_climax") == true and card.get("card_name") is String: refs.climax.append(card.card_name)
	elif kind == "game_mode":
		refs = Dependencies.choices(root, library, _areas(library))
	var examples:Array = library[kind].slice(0, 2)
	return {"status":"ok", "versions":versions, "kind":kind, "host":"", "path":[], "schema":KINDS[kind],
		"template":template, "items":items, "references":refs, "examples":examples,
		"example_status":"unknown" if examples.is_empty() else "historical"}.duplicate(true)

static func _areas(library:Dictionary) -> Dictionary:
	var areas := {}
	for doc in library.map:
		if MapDefinition.validate(doc, "map").ok:
			areas[doc.id] = doc.areas.map(func(area): return area.id)
	return areas

static func _images(root:String, relative:String, found:Array) -> void:
	var dir := root.path_join(relative)
	if Paths.resolve(dir.trim_suffix("/"), "probe.png") == "" or not DirAccess.dir_exists_absolute(dir): return
	for file in DirAccess.get_files_at(dir):
		var path := relative.path_join(file)
		if MapImages.valid_path(path) and Paths.resolve(root, path) != "": found.append(path)
	for child in DirAccess.get_directories_at(dir): _images(root, relative.path_join(child), found)

static func target(root:String, kind:String, id:String) -> String:
	if not id.is_valid_identifier() or id + ".json" in MatchSaveContent.GENERATED_FILES: return ""
	return Paths.resolve(root.path_join(KINDS[kind].folder), id + ".json")

static func check(result:Dictionary, p:Dictionary, snapshot:Dictionary, root:String, reviewing:bool, maker:JsonMaker) -> void:
	result.preview = p
	result.stages.compile = "passed"
	var doc = JSON.parse_string(p.text)
	var errors := maker.validate(doc, p.kind, p.kind)
	if not errors.is_empty():
		_issue(result, "structure", "invalid_definition", [p.kind], errors.front())
		return
	result.stages.structure = "passed"
	var file := target(root, p.kind, doc.id)
	if file == "" or (p.mode == "modify" and snapshot.paths[p.base.id] != file):
		_issue(result, "references", "unsafe_target", ["id"], "请填写合法文件标识，修改时保留原标识")
		return
	if p.mode != "modify" and FileAccess.file_exists(file):
		_issue(result, "references", "target_exists", ["id"], "新建和另存请使用尚未占用的标识")
		return
	var mode := {}
	if p.kind == "game_mode":
		mode = Dependencies.resolve(root, doc)
		if not mode.ok:
			_issue(result, "references", "invalid_dependency", [p.kind], mode.error)
			return
	result.stages.references = "passed"
	if not p.resources.is_empty():
		_issue(result, "resources", "unused_image", ["resources"], "请直接引用库内图片，resources 使用空数组")
		return
	var checked := {"diagnostics":[], "assets":[]}
	var images := {}
	if p.kind in ["map", "game_mode"]:
		var map:Dictionary = doc if p.kind == "map" else mode.map
		for key in MapImages.FIELDS:
			images[[key]] = {"value":map.get(key, ""), "required":false}
	Resources.check(checked, {"root":root.path_join("maps")}, [], images, {}, true)
	if not checked.diagnostics.is_empty():
		result.ok = false
		result.diagnostics.append_array(checked.diagnostics)
		return
	for asset in checked.assets:
		# 审阅时直接解码当前文件，避免取到上一版的贴图缓存。
		if MapImages.resolve(asset.path, root) == "" or Image.new().load(asset.source) != OK:
			_issue(result, "resources", "invalid_image", [asset.path], "图片无法解码，请换用有效图片")
			return
	result.stages.resources = "passed"
	if reviewing:
		result.assets = checked.assets
		result.relative = file.get_file()
		result.target = file
		result.stages.load = "passed"
		result.load_report = {"id":doc.id, "status":"passed", "diagnostics":[]}
		if p.kind == "game_mode":
			# 模式只引用地图，审核指纹绑定图片与依赖版本，不在模式目录复制图片。
			result.load_report.dependencies = mode.content_id
			result.load_report.images = checked.assets.map(func(asset): return {"path":asset.path, "sha256":asset.hash, "action":"沿用"})
			result.assets = []

static func _issue(result:Dictionary, stage:String, code:String, path:Array, message:String) -> void:
	result.ok = false
	result.diagnostics.append({"stage":stage, "severity":"error", "code":code, "path":path,
		"suggestion":message, "expected":"有效定义", "actual":message})
