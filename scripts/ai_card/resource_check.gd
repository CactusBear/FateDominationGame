extends RefCounted

const Paths = preload("res://scripts/ai_card/resource_paths.gd")

## resources 仅声明授权标识及目标相对名。sources 由本地持有，按标识限定到单个文件。
static func check(result: Dictionary, context: Dictionary, resources: Array, images: Dictionary, past: Dictionary, publish: bool) -> void:
	var requested := {}
	var plans := []
	var root := str(context.get("root", ""))
	var sources: Dictionary = context.get("sources", {})
	for i in resources.size():
		var entry = resources[i]
		var at := ["resources", i]
		if not entry is Dictionary or not entry.get("id") is String or not entry.get("path") is String or not sources.has(entry.id):
			_problem(result, "unauthorized_image", at, "已授权图片标识与相对路径", entry, "重新选择本地图片")
			continue
		var source: Dictionary = sources[entry.id]
		var full := _image_path(source.root, source.path)
		if full == "" or _image_path(root, entry.path) == "":
			_problem(result, "unsafe_image", at, "授权目录内图片", entry.path, "改用安全的相对图片路径")
			continue
		if requested.has(entry.path):
			_problem(result, "image_conflict", at, "一个目标对应一个来源", entry.path, "合并重复的资源声明")
			continue
		requested[entry.path] = full
	var used := {}
	for path in images:
		var raw = images[path].value
		var required: bool = images[path].required
		var historical: bool = past.has(path) and past[path].value == raw
		if raw == "":
			if required: _missing(result, path, raw, publish and not historical)
			continue
		var target := _image_path(root, raw)
		if target == "":
			_problem(result, "unsafe_image", path, "授权目录内图片", raw, "使用相对文件名并移除目录联接")
			continue
		var key := target.to_lower() if OS.get_name() == "Windows" else target
		if used.has(key) and used[key] != raw:
			_problem(result, "image_conflict", path, used[key], raw, "统一同一路径的大小写")
			continue
		used[key] = raw
		plans.append({"source":requested.get(raw, target),"target":target,"path":raw,"at":path,
			"block":publish and (requested.has(raw) or not historical)})
	for raw in requested:
		if not used.values().has(raw):
			_problem(result, "unused_image", ["resources"], "宿主引用的图片", raw, "移除未引用的资源")
	# 所有目标和来源检查完毕后，才读取文件内容。
	if result.diagnostics.any(func(d): return d.stage == "resources" and d.severity == "error"): return
	var hashes := {}
	var saved := {}
	for plan in plans:
		if saved.has(plan.path): continue
		if not FileAccess.file_exists(plan.source):
			_missing(result, plan.at, plan.path, plan.block)
			continue
		var hash := _hash(plan.source, hashes)
		if hash == "" or (FileAccess.file_exists(plan.target) and _hash(plan.target, hashes) != hash):
			_problem(result, "image_conflict", plan.at, "可读且目标无内容冲突", plan.path, "更换图片名或重新选择来源")
			continue
		saved[plan.path] = true
		result.assets.append({"source":plan.source,"target":plan.target,"path":plan.path,"hash":hash})

static func _image_path(root: String, raw) -> String:
	if not raw is String: return ""
	var ext: String = raw.get_extension().to_lower()
	if ext == "json" or ext not in MatchDataCatalog.EXTENSIONS: return ""
	return Paths.resolve(root, raw)

static func _hash(path: String, cache: Dictionary) -> String:
	if not cache.has(path): cache[path] = FileAccess.get_sha256(path)
	return cache[path]

static func _missing(result: Dictionary, path: Array, raw, block: bool) -> void:
	_problem(result, "missing_image", path, "存在的图片", raw, "补充图片后再发布", "error" if block else "warning")

static func _problem(result: Dictionary, code: String, path: Array, expected, actual, suggestion: String, severity := "error") -> void:
	result.diagnostics.append({"stage":"resources","code":code,"path":path,"expected":expected,
		"actual":actual,"suggestion":suggestion,"severity":severity})
