extends RefCounted

const FIELDS := ["background_img", "board_img"]

static func references(data: Dictionary) -> Dictionary:
	var result := {}
	for key in FIELDS:
		if valid_path(data.get(key)): result[key] = data[key]
	return result

# 与卡图一样相对于 JSON 所在目录，拒绝同步清单会跳过的隐藏目录。
static func valid_path(raw: Variant) -> bool:
	if not raw is String or raw.get_extension().to_lower() not in ["png", "jpg", "jpeg", "webp"]: return false
	for part in raw.split("/"):
		# 地图在不同系统间同步，统一排除 Windows 短文件名别名。
		if part.contains("~"): return false
		if not part.is_valid_filename() or part.begins_with(".") or part.ends_with(".") or part.strip_edges() != part: return false
		for i in part.length():
			if part.unicode_at(i) < 32: return false
		var stem: String = part.get_slice(".", 0).strip_edges().to_upper()
		if stem in ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]: return false
		if stem.length() == 4 and stem.left(3) in ["COM", "LPT"] and stem[3] in "0123456789¹²³": return false
	return true


static func resolve(raw: Variant, root: String = "") -> String:
	if not valid_path(raw): return ""
	if root.is_empty(): root = LoadHelper.get_data_dir()
	return resolve_from(root, "maps/" + raw)


static func resolve_from(folder: String, relative: String) -> String:
	if not valid_path(relative): return ""
	var path := folder
	var parts := relative.split("/")
	for i in parts.size():
		var part := parts[i]
		var dir := DirAccess.open(path)
		if dir == null or dir.is_link(part): return ""
		# 房间清单按原名精确匹配，大小写不敏感的卷也要核对每一段。
		var names := dir.get_files() if i == parts.size() - 1 else dir.get_directories()
		if not names.has(part): return ""
		path = path.path_join(part)
	return path if FileAccess.file_exists(path) else ""


static func load_texture(raw: Variant, root: String = "") -> Texture2D:
	var path := resolve(raw, root)
	if path.is_empty() and root.is_empty() and not LoadHelper.session_data_dir.is_empty() and not LoadHelper.image_fallback_root.is_empty():
		path = resolve(raw, LoadHelper.image_fallback_root)
	return LoadHelper.load_texture(path)
