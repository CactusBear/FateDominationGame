class_name RecoveryPathSafety
extends RefCounted

## 授权检查不是路径修复；任何非规范输入直接拒绝。
static func absolute(path:String) -> String:
	if path.is_empty() or "\\" in path: return ""
	# globalize_path 可能规范化虚拟路径，必须在调用前拒绝点段和重复分隔。
	if path.begins_with("res://") or path.begins_with("user://"):
		var relative:String = path.substr(path.find("://") + 3).trim_suffix("/")
		if not relative.is_empty():
			for part in relative.split("/", true):
				if not component(part): return ""
	else:
		var raw:String = path
		if raw.length() >= 3 and raw[1] == ":" and raw[2] == "/":
			raw = raw.substr(3)
		elif raw.begins_with("/") and not raw.begins_with("//"):
			raw = raw.substr(1)
		else: return ""
		raw = raw.trim_suffix("/")
		if not raw.is_empty():
			for part in raw.split("/", true):
				if not component(part): return ""
	var native:String = ProjectSettings.globalize_path(path)
	if not native.is_absolute_path(): return ""
	if OS.get_name() == "Windows" and not (native.length() >= 3 and native[1] == ":" and native[2] == "/"): return ""
	var body:String = native
	if body.length() >= 3 and body[1] == ":" and body[2] == "/":
		if body[0].to_lower() not in "abcdefghijklmnopqrstuvwxyz": return ""
		body = body.substr(3)
	elif body.begins_with("/") and not body.begins_with("//"):
		body = body.substr(1)
	else:
		return ""
	# 根目录末尾斜线允许；内部重复斜线、点段不允许。
	body = body.trim_suffix("/")
	if body.is_empty(): return native
	for part in body.split("/", true):
		if not component(part): return ""
	return native.trim_suffix("/")

static func component(part:String) -> bool:
	if part.is_empty() or part in [".", ".."] or part.ends_with(".") or part.ends_with(" "): return false
	for character in part:
		if character.unicode_at(0) < 32 or character in "/\\:<>\"|?*": return false
	var stem:String = part.split(".")[0].to_upper()
	if stem in ["CON", "PRN", "AUX", "NUL", "CLOCK$", "CONIN$", "CONOUT$"]: return false
	if stem.length() == 4 and (stem.begins_with("COM") or stem.begins_with("LPT")) and stem[3] in "123456789¹²³": return false
	return true

static func same(left:String, right:String) -> bool:
	var a:String = absolute(left)
	var b:String = absolute(right)
	if a.is_empty() or b.is_empty(): return false
	if OS.get_name() == "Windows": return a.to_lower() == b.to_lower()
	return a == b

static func contained(root:String, path:String) -> bool:
	var a:String = absolute(root)
	var b:String = absolute(path)
	if a.is_empty() or b.is_empty(): return false
	if OS.get_name() == "Windows":
		a = a.to_lower()
		b = b.to_lower()
	return b == a or b.begins_with(a.trim_suffix("/") + "/")

## 所有祖先逐层检查，不只检查房间最后一层；不可检查的祖先失败关闭。
## allow_missing 只用于还未创建的内部写入目标，不能用于读取源。
static func checked(root:String, path:String, allow_missing:bool = false) -> bool:
	if not contained(root, path): return false
	var target:String = absolute(path)
	var authorized_root:String = absolute(root)
	if target.is_empty() or authorized_root.is_empty(): return false
	var filesystem_root:String = "/"
	if target.length() >= 3 and target[1] == ":" and target[2] == "/":
		filesystem_root = target.substr(0, 3)
	# 一个调用内只打开文件系统根；不持有跨调用批准或 DirAccess。
	var directory := DirAccess.open(filesystem_root)
	if directory == null: return false
	var trusted_user_root:String = absolute(OS.get_user_data_dir().replace("\\", "/"))
	var current:String = target
	while current != filesystem_root:
		var same_trusted_user_root:bool = not trusted_user_root.is_empty() and same(current, trusted_user_root) and contained(trusted_user_root, authorized_root)
		# 绝对路径是 API 原生支持的，不拼接、不修复、不解析链接。
		if directory.is_link(current) and not same_trusted_user_root: return false
		if not allow_missing and not directory.file_exists(current) and not directory.dir_exists(current):
			return false
		var parent:String = current.get_base_dir()
		if parent.length() == 2 and parent[1] == ":": parent += "/"
		if parent == current or parent.is_empty(): return false
		current = parent
	# 保留授权根必须存在；根本身也不省略检查。
	return not directory.is_link(filesystem_root) and directory.dir_exists(authorized_root)

static func tree(root:String, directory:String, remaining:Array, depth:int = 0, maintenance:Callable = Callable()) -> bool:
	if maintenance.is_valid(): maintenance.call()
	if depth > 128 or remaining.size() != 1 or remaining[0] <= 0 or not checked(root, directory): return false
	var target_root:String = absolute(root)
	var target_dir:String = absolute(directory)
	if target_root.is_empty() or target_dir.is_empty(): return false
	var fs_root:String = "/"
	if target_dir.length() >= 3 and target_dir[1] == ":" and target_dir[2] == "/":
		fs_root = target_dir.substr(0, 3)
	var fs_dir := DirAccess.open(fs_root)
	if fs_dir == null or fs_dir.is_link(fs_root): return false
	return _tree_fast(target_dir, remaining, depth, maintenance, fs_dir)

static func _tree_fast(directory:String, remaining:Array, depth:int, maintenance:Callable, fs_dir:DirAccess) -> bool:
	if depth > 128 or remaining[0] <= 0: return false
	var dir := DirAccess.open(directory)
	if dir == null: return false
	dir.include_hidden = true
	dir.include_navigational = false
	if dir.list_dir_begin() != OK: return false
	var name:String = dir.get_next()
	while not name.is_empty():
		if maintenance.is_valid(): maintenance.call()
		remaining[0] -= 1
		if remaining[0] < 0 or not component(name) or dir.is_link(name):
			dir.list_dir_end()
			return false
		var child:String = directory.path_join(name)
		if fs_dir.is_link(child):
			dir.list_dir_end()
			return false
		if dir.current_is_dir():
			if not fs_dir.dir_exists(child) or not _tree_fast(child, remaining, depth + 1, maintenance, fs_dir):
				dir.list_dir_end()
				return false
		elif not fs_dir.file_exists(child):
			dir.list_dir_end()
			return false
		name = dir.get_next()
	dir.list_dir_end()
	return true
## 若传入路径位于本机 user:// 之下，且系统把 OS.get_user_data_dir() 重定向为目录联接/符号链接（例如 AppData\Roaming\FateDomination -> E:\...），
## 将该受信根前缀展开为其无重解析点的真实物理目录，使原生 C++ GDExtension（拒绝任何重解析点祖先）与 GDScript 落到同一真实磁盘路径。
static func resolve_trusted_user_root(path:String) -> String:
	var canonical:String = absolute(path)
	if canonical.is_empty(): return ""
	var user_root:String = absolute(OS.get_user_data_dir().replace("\\", "/"))
	if user_root.is_empty() or not contained(user_root, canonical): return canonical
	var fs_root:String = "/"
	if user_root.length() >= 3 and user_root[1] == ":" and user_root[2] == "/":
		fs_root = user_root.substr(0, 3)
	var dir := DirAccess.open(fs_root)
	if dir == null or not dir.is_link(user_root): return canonical
	var link_target:String = dir.read_link(user_root).replace("\\", "/")
	if link_target.begins_with("//?/"): link_target = link_target.substr(4)
	elif link_target.begins_with("/??/"): link_target = link_target.substr(4)
	var resolved_root:String = absolute(link_target)
	if resolved_root.is_empty(): return canonical
	if same(canonical, user_root): return resolved_root
	var suffix:String = canonical.substr(user_root.trim_suffix("/").length())
	return absolute(resolved_root.trim_suffix("/") + suffix)
