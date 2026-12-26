extends RefCounted

## 制卡器与 stdio 共用的草稿入口。调用方只提供本地登记的资源，不从模型读取根目录。
const Catalog = preload("res://scripts/ai_card/catalog.gd")
const Patch = preload("res://scripts/ai_card/patch.gd")
const Store = preload("res://scripts/ai_card/draft_store.gd")
const Effects = preload("res://scripts/ai_card/effects.gd")
const References = preload("res://scripts/ai_card/references.gd")
const Paths = preload("res://scripts/ai_card/resource_paths.gd")
var catalog:Catalog
var patch:Patch
var store:Store
var _sources:Dictionary
var _effects := Effects.new()
var _references:References

func _init(draft_root := "user://ai_card_authoring/drafts", sources:Dictionary = {}) -> void:
	refresh_catalog()
	store = Store.new(draft_root)
	_sources = sources.duplicate(true)
	# 本人放入此目录的图片按文件名登记，模型不能指定来源路径。
	var root := ProjectSettings.globalize_path("user://ai_card_authoring/images")
	if Paths.resolve(root, "probe.png") == "" or not DirAccess.dir_exists_absolute(root): return
	for file in DirAccess.get_files_at(root):
		if file.get_extension().to_lower() in JsonMaker.IMAGE_EXTS and not _sources.has(file) and Paths.resolve(root, file) != "":
			_sources[file] = {"root":root, "path":file}

func refresh_catalog() -> void:
	catalog = Catalog.new()
	patch = Patch.new(catalog.maker)
	_references = References.new(catalog.maker)

## 先核对版本再保存。可修复的内容错误保留在草稿中，永不发布。
func submit(input:Dictionary, expected_revision = null) -> Dictionary:
	var prepared := store.prepare(input)
	if not prepared.ok: return _failure(prepared)
	var result := _evaluate(prepared.draft)
	if result.code == "validation_failed" and expected_revision != null:
		var saved_before := store.load_draft(input.draft_id)
		if saved_before.ok and saved_before.draft.revision == expected_revision and JsonCodecEncoder.same(saved_before.draft.metadata, prepared.draft.metadata) and JsonCodecEncoder.same(saved_before.draft.content, prepared.draft.content):
			result.draft = saved_before.draft
			result.repair = "stop"
			result.message = "内容和错误未改变。停止自动重试，交还当前草稿和诊断。"
			return result
	if not result.ok and result.code != "validation_failed":
		result.draft = {}
		return result
	var saved := store.save_draft(input, expected_revision)
	if not saved.ok: return _failure(saved)
	result.draft = saved.draft
	return result

func evaluate(draft:Dictionary) -> Dictionary:
	if not draft.get("metadata") is Dictionary or not draft.get("content") is Dictionary:
		return _failure({"code":"invalid_draft", "message":"需要带元数据的草稿"})
	var meta:Dictionary = draft.metadata
	var prepared := store.prepare(meta.merged({"content":draft.content}, true))
	if not prepared.ok: return _failure(prepared)
	return _evaluate(draft)

func _stages() -> Dictionary:
	return {"compile":"not_run", "structure":"not_run", "effects":"not_run", "references":"not_run",
		"resources":"not_run", "load":"not_run", "match_play":"not_run"}

## 只供本地审阅使用，包含授权资源路径，严禁直接返回协议层。
func prepare_review(draft_id:String) -> Dictionary:
	var saved := store.load_draft(draft_id)
	if not saved.ok: return _failure(saved)
	if saved.draft.metadata.kind != "editable_draft":
		return _failure({"code":"invalid_draft", "message":"仅可审阅可编辑草稿"})
	return _evaluate(saved.draft, true)

func _evaluate(draft:Dictionary, reviewing := false) -> Dictionary:
	var meta:Dictionary = draft.metadata
	var current := catalog.versions()
	if reviewing:
		var live := Catalog.new().versions()
		if current.rules != live.rules: return _stale("rules", live.rules, current.rules)
	for key in current:
		if meta[key] != current[key]: return _stale(key, current[key], meta[key])
	var result := {"ok":true, "code":meta.kind, "message":"", "draft":draft, "diagnostics":[], "preview":{}, "stages":_stages()}
	if meta.kind != "editable_draft": return result
	var snapshot := patch.library_snapshot()
	if not snapshot.ok: return _failure(snapshot)
	if snapshot.library != current.library: return _stale("library", snapshot.library, current.library)
	var preview := patch.preview(draft, snapshot)
	if not preview.ok: return _failure(preview)
	if Catalog.Definitions.KINDS.has(preview.kind):
		Catalog.Definitions.check(result, preview, snapshot, Catalog.data_root(), reviewing, catalog.maker)
		return _finish(result)
	var checked := _effects.validate(preview.card, preview.kind)
	result.diagnostics = checked.diagnostics
	result["mapping"] = checked.mapping
	result.stages.compile = "passed"
	if not checked.diagnostics.any(func(d): return d.stage == "compile" and d.severity == "error"):
		result.stages.structure = "passed"
		result.stages.effects = "passed"
	if checked.ok:
		# 新建草稿尚无正式目录，不能以同名旧卡的图片冒充用户授权的来源。
		var root:String = "res://.scratch/ai-card-authoring/unpublished/" + meta.draft_id.sha256_text()
		if meta.mode == "modify": root = snapshot.paths[meta.base.id].get_base_dir()
		preview = patch.compiled_preview(preview, checked.card, snapshot)
		if not preview.ok: return _failure(preview)
		if reviewing:
			var target:String = snapshot.paths[meta.base.id] if meta.mode == "modify" else catalog.maker.suggest_path(preview.kind, preview.card)
			var folder := LoadHelper.resolve_path(catalog.maker.schema.export_spec(preview.kind).root).trim_suffix("/")
			var relative := target.trim_prefix(folder + "/")
			if relative == target or Paths.resolve(folder, relative) == "" or target.get_extension().to_lower() != "json":
				return _failure({"code":"unsafe_target", "message":"目标路径无效，请核对卡名和目录"})
			if meta.mode != "modify" and FileAccess.file_exists(target):
				return _failure({"code":"target_exists", "message":"新建目标已存在，请更换名称"})
			root = target.get_base_dir()
			result.target = target
			result.relative = relative
		var cards:Array = snapshot.cards.filter(func(row): return not Catalog.Definitions.KINDS.has(row.kind))
		var refs := _references.validate(preview, {"cards":cards, "root":root, "sources":_sources}, reviewing)
		if reviewing and refs.ok and refs.get("resources_checked", false):
			var report := AiCardLoadCheck.new().validate(refs.candidates, refs.candidate_id, refs.assets)
			result.stages.load = report.status
			result.assets = refs.assets
			result.load_report = report
			refs.ok = report.get("structurally_complete", false)
			if not refs.ok: refs.diagnostics.append_array(report.diagnostics.filter(func(d): return d.severity == "error"))
		elif reviewing:
			refs.ok = false
		result.diagnostics.append_array(refs.diagnostics)
		result.stages.references = "passed"
		if refs.get("resources_checked", false):
			result.stages.resources = "passed"
		result.preview = preview
		result.ok = refs.ok
	else:
		result.ok = false
	return _finish(result)

func _finish(result:Dictionary) -> Dictionary:
	for diagnostic in result.diagnostics:
		if diagnostic.severity == "error": result.stages[diagnostic.stage] = "failed"
		elif result.stages.get(diagnostic.stage) == "passed": result.stages[diagnostic.stage] = "unknown"
	if not result.ok:
		result.code = "validation_failed"
		result.message = "请按诊断修正草稿，再重新预览"
	return result

func _stale(key:String, expected:String, actual:String) -> Dictionary:
	return _failure({"code":"stale_environment", "message":"规则或卡库已变化，请刷新资料并重新比较",
		"path":["metadata", key], "expected":expected, "actual":actual})

func _failure(error:Dictionary) -> Dictionary:
	return {"ok":false, "code":error.code, "message":error.message, "draft":{}, "preview":{},
		"stages":_stages(), "diagnostics":[{"stage":"draft", "severity":"error", "code":error.code, "path":error.get("path", []),
		"expected":error.get("expected", "当前有效的草稿"), "actual":error.get("actual", error.code), "suggestion":error.message}]}
