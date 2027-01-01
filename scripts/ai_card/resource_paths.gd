extends RefCounted

## Windows 开发环境可能将整个 user:// 联接到另一块盘。只解析引擎指定的
## 用户目录本身，固定真实根目录。其父目录、目标和所有制卡子路径仍禁止链接。
static func authoring_root() -> String:
	var user := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if OS.get_name() == "Windows" and not resolve(user.get_base_dir(), "probe").is_empty():
		var parent := DirAccess.open(user.get_base_dir())
		if parent != null and parent.is_link(user.get_file()):
			var target := parent.read_link(user.get_file()).replace("\\", "/")
			if not resolve(target, "probe").is_empty() and DirAccess.dir_exists_absolute(target):
				user = target
	return user.path_join("ai_card_authoring")

## root 必须来自本地授权，不从卡面、模型或资源清单取值。
## 可返回尚不存在的发布目标。调用方应在锁内、每次读写前重新解析。
static func resolve(root: String, relative: String) -> String:
	if not MatchDataCatalog.safe_path(relative) or not root.is_absolute_path(): return ""
	if root.contains("\\"): root = root.replace("\\", "/")
	if root.begins_with("res://") or root.begins_with("user://"):
		root = ProjectSettings.globalize_path(root)
	var path := root.path_join(relative)
	var drive := ""
	if path.begins_with("/") and not path.begins_with("//"):
		drive = "/"
	elif path.length() >= 3 and path.substr(1, 2) == ":/" and path[0].to_lower() >= "a" and path[0].to_lower() <= "z":
		drive = path.left(3)
	else: return ""
	var parts := path.trim_prefix(drive).split("/")
	for part in parts:
		if not _valid_segment(part): return ""
	# 从卷根开始，连同授权目录本身一起检查。发现链接就停止，不打开它。
	var parent := drive
	for part in parts:
		var dir := DirAccess.open(parent)
		if dir == null: return ""
		if dir.is_link(part): return ""
		parent = parent.path_join(part)
		if not dir.dir_exists(part):
			if parent != path and dir.file_exists(part): return ""
			return path
	return "" # 文件目标不能是目录

static func _valid_segment(part: String) -> bool:
	if not part.is_valid_filename() or part.ends_with(".") or part.strip_edges() != part: return false
	for i in part.length():
		if part.unicode_at(i) < 32: return false
	if OS.get_name() == "Windows":
		var stem := part.get_slice(".", 0).strip_edges().to_upper()
		if stem in ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]: return false
		if stem.length() == 4 and stem.left(3) in ["COM", "LPT"] and stem[3] in "0123456789¹²³": return false
		if part.contains("~"): return false # 防止使用 8.3 短名绕开目标冲突检查
	return true
