extends RefCounted

# 安装到临时目录后再一次发布。校验子进程与主进程可同时首次启动。
static var _base := ""

static func base_dir() -> String:
	if _base.is_empty():
		var resources := OS.get_executable_path().get_base_dir().get_base_dir().path_join("Resources")
		_base = install(resources, OS.get_user_data_dir())
	return _base

static func install(resources:String, user_root:String) -> String:
	var target := user_root.path_join("data")
	if DirAccess.dir_exists_absolute(target): return user_root
	var stage := user_root.path_join(".cards-" + Crypto.new().generate_random_bytes(12).hex_encode())
	if _copy_tree(resources.path_join("data"), stage):
		if DirAccess.rename_absolute(stage, target) == OK: return user_root
	_discard(stage)
	if DirAccess.dir_exists_absolute(target): return user_root
	push_warning("无法初始化个人卡牌目录，暂时读取应用内置数据")
	return resources

static func _copy_tree(source:String, dest:String) -> bool:
	var dir := DirAccess.open(source)
	if dir == null or DirAccess.make_dir_absolute(dest) != OK: return false
	for name in dir.get_files():
		if dir.is_link(name) or DirAccess.copy_absolute(source.path_join(name), dest.path_join(name)) != OK: return false
	for name in dir.get_directories():
		if dir.is_link(name) or not _copy_tree(source.path_join(name), dest.path_join(name)): return false
	return true

static func _discard(path:String) -> void:
	var dir := DirAccess.open(path)
	if dir == null: return
	for name in dir.get_files(): DirAccess.remove_absolute(path.path_join(name))
	for name in dir.get_directories():
		if not dir.is_link(name): _discard(path.path_join(name))
	DirAccess.remove_absolute(path)
