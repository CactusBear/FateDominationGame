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
	var source := resources.path_join("data")
	if not DirAccess.dir_exists_absolute(target) and _publish(source, target): return user_root
	# 旧版本没有模式目录。只发布缺失的整组定义，保留玩家已有的内容。
	if DirAccess.dir_exists_absolute(target):
		var root := DirAccess.open(user_root)
		if root == null or root.is_link("data"): return user_root
		for folder in preload("res://scripts/system/match_mode_definition.gd").DEFINITION_DIRS:
			var dest := target.path_join(folder)
			if DirAccess.dir_exists_absolute(dest) or not DirAccess.dir_exists_absolute(source.path_join(folder)): continue
			if not _publish(source.path_join(folder), dest): push_warning("无法安装模式数据 " + folder)
		return user_root
	push_warning("无法初始化个人卡牌目录，暂时读取应用内置数据")
	return resources

static func _publish(source:String, target:String) -> bool:
	var stage := target.get_base_dir().path_join(".cards-" + Crypto.new().generate_random_bytes(12).hex_encode())
	if _copy_tree(source, stage) and DirAccess.rename_absolute(stage, target) == OK: return true
	_discard(stage)
	return DirAccess.dir_exists_absolute(target)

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
