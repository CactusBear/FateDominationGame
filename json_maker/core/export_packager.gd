class_name JsonMakerExportPackager
extends RefCounted

## 负责卡牌文件扫描、读写、路径与卡包推导、图片收集/暂存/搬运（含双面卡 faces、
## 内联攻击牌、res:// 保留、缺失旧原图降级警告、pending_images 同名异图隔离）与 zip 打包。

const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp"]
const PENDING_PREFIX := "res://json_maker/pending_images/"

var _maker_ref:WeakRef
var _maker:
	get: return _maker_ref.get_ref()


func _init(maker) -> void:
	_maker_ref = weakref(maker)


func res_path(p:String) -> String:
	return LoadHelper.resolve_path(p)


func abs_path(p:String) -> String:
	return ProjectSettings.globalize_path(p) if p.begins_with("res://") or p.begins_with("user://") else p


func ensure_dir(folder:String) -> void:
	DirAccess.make_dir_recursive_absolute(abs_path(folder))


func list_files(kind_id:String) -> Array:
	var spec:Dictionary = _maker.schema.export_spec(kind_id)
	var root := str(spec.get("root", ""))
	if root == "":
		return []
	root = res_path(root)
	var mode := str(spec.get("file", "folder"))
	if mode == "named":
		var path := root.path_join(str(spec.get("file_name", "")))
		return [{"path": path, "shown": str(spec.get("shown", kind_id))}] if FileAccess.file_exists(path) else []
	var out:Array = []
	_scan_json(root, mode, out)
	out.sort_custom(func(a, b): return str(a.path) < str(b.path))
	return out


func read_json(path:String):
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func export_text(data, style:Dictionary = {}) -> String:
	var indent := str(style.get("indent", "\t"))
	var text := JSON.stringify(_whole_numbers(data), indent, false, true) + "\n"
	if bool(style.get("crlf", false)):
		text = text.replace("\n", "\r\n")
	return text


func text_style(path:String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(path)
	var text := bytes.get_string_from_utf8()
	var indent := "\t"
	var at := text.find("\n")
	while at != -1 and at + 1 < text.length():
		var ch := text[at + 1]
		if ch == "\t":
			break
		if ch == " ":
			var n := 0
			while at + 1 + n < text.length() and text[at + 1 + n] == " ":
				n += 1
			indent = " ".repeat(n)
			break
		at = text.find("\n", at + 1)
	return {"indent": indent, "crlf": text.find("\r\n") != -1}


func save_file(target:String, payload, kind:String, style:Dictionary = {}) -> Dictionary:
	var found:Array = _maker.validate(payload, kind)
	if not found.is_empty():
		return {"ok": false, "error": str(found[0]), "count": found.size()}
	var folder := target.get_base_dir()
	ensure_dir(folder)
	var abs := ProjectSettings.globalize_path(target) if target.begins_with("res://") else target
	var file := FileAccess.open(abs, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "写不进去"}
	file.store_string(export_text(payload, style))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK: return {"ok":false,"error":error_string(write_error)}
	_maker.validator.invalidate_identity_index()
	return {"ok": true, "path": target}


func infer_pack(kind_id:String, json_path:String) -> String:
	var spec:Dictionary = _maker.schema.export_spec(kind_id)
	var fallback := str(spec.get("pattern_defaults", {}).get("pack", "origin"))
	var root := str(spec.get("root", ""))
	if root == "" or json_path == "":
		return fallback
	var norm_root := res_path(root).trim_suffix("/") + "/"
	var norm_path := json_path.replace("\\", "/")
	if norm_path.begins_with(norm_root):
		var rel := norm_path.trim_prefix(norm_root)
		var parts := rel.split("/", false)
		if parts.size() >= 3:
			return parts[0]
	return fallback


func suggest_path(kind_id:String, data:Dictionary, pack_override:String = "") -> String:
	var spec:Dictionary = _maker.schema.export_spec(kind_id)
	var root := str(spec.get("root", ""))
	if root == "":
		return ""
	root = res_path(root)
	if str(spec.get("file", "")) == "named":
		return root.path_join(str(spec.get("file_name", "")))
	if str(spec.get("file", "")) == "file":
		var name := str(data.get(spec.get("identity", ""), "")).strip_edges()
		return root.path_join(name + ".json") if name != "" else ""
	var folder := folder_for(kind_id, data, pack_override)
	if folder == "":
		return ""
	return root.path_join(folder).path_join(folder.get_file() + ".json")


func folder_for(kind_id:String, data:Dictionary, pack_override:String = "") -> String:
	var spec:Dictionary = _maker.schema.export_spec(kind_id)
	var identity := str(data.get(spec.get("identity", ""), "")).strip_edges()
	if identity == "":
		return ""
	var pattern := str(spec.get("folder_name", "{identity}"))
	var values:Dictionary = spec.get("pattern_defaults", {}).duplicate()
	for key in data:
		if data[key] is String and str(data[key]).strip_edges() != "":
			values[str(key)] = str(data[key]).strip_edges()
	if pack_override.strip_edges() != "":
		values["pack"] = pack_override.strip_edges()
	values["identity"] = identity
	if pattern.find("{serial}") != -1:
		values["serial"] = serial_for(str(spec.get("root", "")), identity, int(spec.get("serial_digits", 5)))
	return fill_pattern(pattern, values)


func fill_pattern(pattern:String, values:Dictionary) -> String:
	var out := pattern
	var at := out.find("{")
	while at != -1:
		var end := out.find("}", at)
		if end == -1:
			break
		var key := out.substr(at + 1, end - at - 1)
		if str(values.get(key, "")) == "":
			return ""
		out = out.substr(0, at) + str(values[key]) + out.substr(end + 1)
		at = out.find("{", at + str(values[key]).length())
	return out


func serial_for(root:String, identity:String, digits:int) -> String:
	var biggest := 0
	var dir := DirAccess.open(res_path(root))
	if dir != null:
		for name in dir.get_directories():
			var cut := name.find("_")
			if cut <= 0 or not name.substr(0, cut).is_valid_int():
				continue
			if name.substr(cut + 1) == identity:
				return name.substr(0, cut)
			biggest = maxi(biggest, name.substr(0, cut).to_int())
	return str(biggest + 1).pad_zeros(digits)


## 把卡里（含子牌、faces、内联攻击牌、自定义牌）引用的图片放进 folder 并改写引用：
## - 合法公共 res:// 资源（非 pending_images）原样保留（如 command_spell.card_img）；
## - 未变更的旧裸文件名在磁盘缺失时记入 missing_legacy（规范级警告，不阻断保存，D5）；
## - 新选本地路径若缺失记入 missing 并中止复制，防止写出半套文件。
func place_images(data, kind_id:String, folder:String, from_folder:String) -> Dictionary:
	var result := {"placed": [], "missing": [], "missing_legacy": [], "errors": []}
	var spec:Dictionary = _maker.schema.export_spec(kind_id)
	var new_folder := folder.get_file()
	var prefix := fill_pattern(str(spec.get("sub_image_prefix", "")), {"folder": new_folder})
	var plan:Array = []
	for hit in images_of(data, kind_id):
		var obj:Dictionary = hit.obj
		var field:Dictionary = hit.field
		var name := str(obj[field.key])
		var bare := name.get_file() == name
		if bare and FileAccess.file_exists(folder.path_join(name)):
			continue
		if not bare and name.begins_with("res://") and not name.begins_with(PENDING_PREFIX):
			if FileAccess.file_exists(name):
				continue
			result.missing.append(name)
			continue
		var source := ""
		var target_base := ""
		if not bare and FileAccess.file_exists(name):
			source = name
			var values := {"folder": new_folder, "identity": str(obj.get(hit.spec.get("identity", ""), ""))}
			target_base = fill_pattern(str(field.get("file_name", "{identity}")), values)
			if target_base == "":
				target_base = name.get_file().get_basename()
			if int(hit.get("face_index", -1)) >= 0:
				target_base = target_base + "_face" + str(int(hit.face_index) + 1)
			if not bool(hit.is_root):
				target_base = prefix + target_base
		elif bare and from_folder != "" and FileAccess.file_exists(from_folder.path_join(name)):
			source = from_folder.path_join(name)
			target_base = name.get_basename()
		elif bare:
			result.missing_legacy.append(name)
			continue
		else:
			result.missing.append(name)
			continue
		plan.append({"obj": obj, "key": field.key, "source": source, "base": target_base})
	if not result.missing.is_empty():
		return result
	for step in plan:
		ensure_dir(folder)
		var target := _free_name(folder, str(step.base), str(step.source))
		if not FileAccess.file_exists(folder.path_join(target)) and DirAccess.copy_absolute(abs_path(str(step.source)), abs_path(folder.path_join(target))) != OK:
			result.errors.append(str(step.obj[step.key]))
			continue
		step.obj[step.key] = target
		result.placed.append(target)
	return result


func images_of(data, kind_id:String) -> Array:
	var out:Array = []
	_images_walk(data, _maker.schema.export_spec(kind_id), true, -1, out)
	for hit in _maker.schema.custom_cards(data, _maker.ops):
		_images_walk(hit.card, _maker.schema.export_spec(str(hit.kind)), false, -1, out)
	return out


func _images_walk(obj, spec:Dictionary, is_root:bool, face_index:int, out:Array) -> void:
	if not obj is Dictionary:
		return
	for field in spec.get("fields", []):
		if str(field.get("control", "")) == "image" and str(obj.get(field.key, "")) != "":
			out.append({"obj": obj, "field": field, "spec": spec, "is_root": is_root, "face_index": face_index})
	if obj.get("faces") is Array:
		for fi in obj.faces.size():
			if obj.faces[fi] is Dictionary:
				_images_walk(obj.faces[fi], spec, is_root, fi, out)
	var lists:Array = []
	for item in spec.get("lists", []):
		lists.append([obj, item])
	for group in spec.get("groups", []):
		if obj.get(group.key) is Dictionary:
			for item in group.get("lists", []):
				lists.append([obj[group.key], item])
	for pair in lists:
		var owner:Dictionary = pair[0]
		var item:Dictionary = pair[1]
		if not owner.get(item.key) is Array:
			continue
		var child_spec:Dictionary = _maker.schema.export_spec(str(item.get("item", "")))
		var inline_spec:Dictionary = _maker.schema.export_spec(str(item.get("inline_item", ""))) if str(item.get("inline_item", "")) != "" else {}
		for child in owner[item.key]:
			if not child is Dictionary:
				continue
			var use_spec := child_spec if not child_spec.is_empty() else inline_spec
			if not use_spec.is_empty():
				_images_walk(child, use_spec, false, -1, out)


func card_files(data, kind_id:String, json_path:String) -> Array:
	var out:Array = [json_path]
	var folder := json_path.get_base_dir()
	for hit in images_of(data, kind_id):
		var raw := str(hit.obj[hit.field.key])
		var p := raw if raw.begins_with("res://") else folder.path_join(raw)
		if FileAccess.file_exists(p) and not out.has(p):
			out.append(p)
	return out


## 导出当前编辑内容，避免切换目录后混入另一份同名模式或覆盖源文件。
func zip_mode(mode:Dictionary, style:Dictionary, target:String, root:String) -> Dictionary:
	var snapshot := MatchSaveContent.collect(root)
	if not snapshot.ok: return snapshot
	var id := str(mode.get("id", ""))
	var file := "game_modes/%s.json" % id
	if not snapshot.jsons.has(file) or JSON.parse_string(snapshot.jsons[file].get_string_from_utf8()) != mode:
		snapshot.jsons[file] = export_text(mode, style).to_utf8_buffer()
	var selected := preload("res://scripts/system/match_mode_definition.gd").resolve_snapshot(snapshot.jsons, id)
	if not selected.ok: return selected
	var paths := [file, "maps/%s.json" % mode.map, "rulesets/%s.json" % mode.ruleset, "selection_modes.json"]
	if mode.card_pool != "all": paths.append("card_pools/%s.json" % mode.card_pool)
	paths.append_array(selected.cards.keys())
	var entries := {}
	var catalog := MatchDataCatalog.new()
	var folders := {"card_backs":true}
	for path in paths:
		entries[path] = snapshot.jsons[path]
		# 独立卡目录还包含按命名约定读取的立绘。平铺卡只取自身引用，避免带入池外卡图。
		var folder: String = path.get_base_dir()
		if folder.contains("/"):
			folders[folder] = true
			continue
		var doc: Dictionary = selected.cards[path] if selected.cards.has(path) else JSON.parse_string(entries[path].get_string_from_utf8())
		for asset in catalog.referenced_paths(root, path, doc):
			if asset != path: entries[asset] = null
	for path in snapshot.manifest:
		if path.get_extension().to_lower() not in IMAGE_EXTS: continue
		var parent: String = path.get_base_dir()
		while not parent.is_empty():
			if folders.has(parent):
				entries[path] = null
				break
			parent = parent.get_base_dir()
	return _zip_entries(entries, target, root, snapshot.manifest)


func zip_files(files:Array, zip_path:String, base:String) -> Dictionary:
	if files.is_empty():
		return {"ok": false, "error": "没有要打包的文件"}
	var entries := {}
	var base_abs := abs_path(base).replace("\\", "/").trim_suffix("/")
	for f in files:
		var file_abs := abs_path(str(f)).replace("\\", "/")
		var entry := file_abs.trim_prefix(base_abs + "/") if file_abs.begins_with(base_abs + "/") else file_abs.get_file()
		if entries.has(entry) and entries[entry] != f: return {"ok":false,"error":"ZIP 内文件重名：" + entry}
		entries[entry] = f
	return _zip_entries(entries, zip_path)


func _zip_entries(entries:Dictionary, zip_path:String, root:String = "", manifest:Dictionary = {}) -> Dictionary:
	ensure_dir(zip_path.get_base_dir())
	var zip := ZIPPacker.new()
	var target := abs_path(zip_path)
	var temporary := target + ".tmp-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if zip.open(temporary) != OK: return {"ok":false,"error":"无法创建 ZIP"}
	var success := true
	for entry in entries:
		# JSON 直接使用预检快照，图片逐个读取并核对，不在内存保留整套素材。
		var bytes = entries[entry]
		if not bytes is PackedByteArray:
			var source: String = root.path_join(entry) if bytes == null else bytes
			bytes = FileAccess.get_file_as_bytes(source)
			if FileAccess.get_open_error() != OK or (not manifest.is_empty() and MatchSaveContent.digest_hex(bytes) != manifest.get(entry)):
				zip.close()
				DirAccess.remove_absolute(temporary)
				return {"ok":false,"error":"导出时文件缺失或已变化：" + entry}
		if not MatchDataCatalog.safe_path(entry) or zip.start_file(entry) != OK:
			success = false
			break
		var written := zip.write_file(bytes)
		if zip.close_file() != OK or written != OK:
			success = false
			break
	if zip.close() != OK or not success or DirAccess.rename_absolute(temporary, target) != OK:
		DirAccess.remove_absolute(temporary)
		return {"ok":false,"error":"ZIP 写入失败，请检查目标路径和磁盘空间"}
	return {"ok":true,"path":zip_path,"count":entries.size()}


func zip_base(kind_id:String, json_path:String) -> String:
	var spec:Dictionary = _maker.schema.export_spec(kind_id)
	var layout := str(spec.get("zip_layout", "project"))
	var folder := json_path.get_base_dir()
	var root := res_path(str(spec.get("root", "")))
	match layout:
		"flat":
			return folder
		"folder":
			return folder.get_base_dir()
		"root":
			if str(spec.get("root", "")) != "" and folder.begins_with(root):
				return root
			return folder.get_base_dir()
	if json_path.begins_with(LoadHelper.get_base_dir()):
		return LoadHelper.get_base_dir()
	if str(spec.get("root", "")) != "" and folder.begins_with(root):
		return root.get_base_dir()
	return folder.get_base_dir()


func images_near(path:String) -> Array:
	var folder := path.get_base_dir() if path.ends_with(".json") else path
	return _images_in(folder)


## 暂存/复制图片：同名异图自动分配唯一文件名（不再误拒，D8）。
func copy_image(source:String, folder:String, slot_tag:String = "") -> Dictionary:
	if not FileAccess.file_exists(source):
		return {"ok": false, "error": "找不到这张图"}
	var ext := source.get_extension().to_lower()
	if not IMAGE_EXTS.has(ext):
		return {"ok": false, "error": "只接受图片文件"}
	ensure_dir(folder)
	var stem := source.get_file().get_basename()
	if slot_tag != "":
		var clean_tag := slot_tag.replace("/", "_").replace(":", "_").replace(" ", "_")
		stem = clean_tag + "__" + stem
	var file_name := _free_name(folder, stem, source)
	var target := folder.path_join(file_name)
	if not FileAccess.file_exists(target):
		var err := DirAccess.copy_absolute(abs_path(source), abs_path(target))
		if err != OK:
			return {"ok": false, "error": "复制图片失败"}
	return {"ok": true, "file_name": file_name, "path": target}


func _free_name(folder:String, base:String, source:String) -> String:
	var ext := "." + source.get_extension().to_lower()
	var bytes := FileAccess.get_file_as_bytes(source)
	var n := 1
	while true:
		var name := base + ext if n == 1 else base + "_" + str(n) + ext
		var p := folder.path_join(name)
		if not FileAccess.file_exists(p) or FileAccess.get_file_as_bytes(p) == bytes:
			return name
		n += 1
	return base + ext


func _whole_numbers(value):
	if value is float and value == floor(value) and is_finite(value):
		return int(value)
	if value is Dictionary:
		var out := {}
		for key in value:
			out[key] = _whole_numbers(value[key])
		return out
	if value is Array:
		var out:Array = []
		for item in value:
			out.append(_whole_numbers(item))
		return out
	return value


func _scan_json(folder:String, mode:String, out:Array) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var path := folder.path_join(name)
		if dir.current_is_dir():
			var json_path := path.path_join(name + ".json")
			if FileAccess.file_exists(json_path):
				out.append({"path": json_path, "shown": _shown_of_json(json_path, name)})
			else:
				_scan_json(path, mode, out)
		elif name.ends_with(".json"):
			# 同时兼容历史平铺文件（如 data/command_spells/normal_command_spell.json）
			out.append({"path": path, "shown": _shown_of_json(path, name.get_basename())})
		name = dir.get_next()


func _shown_of_json(json_path:String, fallback:String) -> String:
	var data = read_json(json_path)
	if data is Dictionary:
		for key in ["shown_master_name", "shown_servant_name", "shown_attack_name", "shown_name", "shown_skill_name"]:
			if str(data.get(key, "")) != "":
				return str(data[key])
	return fallback


func _images_in(folder:String) -> Array:
	var out:Array = []
	var dir := DirAccess.open(folder)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir() and IMAGE_EXTS.has(name.get_extension().to_lower()):
			out.append(folder.path_join(name))
		name = dir.get_next()
	out.sort()
	return out
