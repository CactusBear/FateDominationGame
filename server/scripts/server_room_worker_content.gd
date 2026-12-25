extends RefCounted

## 房间子进程冷启动内容目录扫描、Blob 缓存填充、隔离数据装配校验与固定资产发布。
## 单向辅助模块：不反向 preload server_room_worker.gd。

const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const Modes = preload("res://scripts/system/match_mode_definition.gd")
const Snapshot = preload("res://server/scripts/archive_content_snapshot.gd")
const Content = preload("res://scripts/match/save_content.gd")

static func approved_root(directory:String, files:Array) -> String:
	var address := Snapshot.root_for_files(directory, files)
	if address.is_empty(): return ""
	return directory.path_join("approved").path_join(address.get_file()).path_join("validation-data")

# 先原子发布校验副本，再让 apply_room_data 在最终目录逐文件重验并提交恢复清单。
static func retain_approval(directory:String, task:RoomValidationTask) -> bool:
	var target := approved_root(directory, task.approved_files)
	if not RecoveryPaths.checked(directory, target, true): return false
	if not DirAccess.dir_exists_absolute(target):
		var source := task.directory.path_join("validation-data")
		if not RecoveryPaths.tree(directory.path_join("preflight"), source, [20000]): return false
		if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK: return false
		if DirAccess.rename_absolute(source, target) != OK: return false
	if not matches_listing(directory, target, task.approved_files): return false
	task.directory = target.get_base_dir()
	return true

static func matches_listing(directory:String, root:String, files:Array) -> bool:
	if not RecoveryPaths.tree(directory, root, [20000]): return false
	var listing := Content.list_files(root)
	var names := files.map(func(file): return file.path)
	names.sort()
	return listing.ok and listing.files == names

# 专服建房时客户端还没有权威目录。优先标准模式，只有一个候选时也可唯一确定。
static func bind_creation_mode(root: String, settings: Dictionary) -> bool:
	var choices := Modes.local_choices(root).filter(func(choice): return choice.ok)
	var requested = settings.get("game_mode", "standard")
	if not settings.has("game_mode") and choices.size() == 1: requested = choices[0].mode.id
	for choice in choices:
		if choice.mode.id == requested:
			settings.game_mode = requested
			settings.selection_mode = choice.mode.selection
			return true
	return false

static func validate_fixed(validator: RoomDataValidator, session, directory: String, files: Array, settings: Dictionary, recovering: bool) -> bool:
	var mode: String = settings.get("game_mode", "standard")
	if recovering and session.room.phase == "restoring" and mode == "standard":
		var choice := preload("res://scripts/system/global/default_match_rules.gd").IDENTITY.duplicate()
		choice.selection = settings.selection_mode
		return validator.validate(directory, files, mode, session._recovery_bindings.size(), choice)
	return validator.validate(directory, files, mode)


static func prepare_and_load(worker, config:Dictionary, root:String, isolated:String, has_recovery_state:bool, arguments:PackedStringArray, stage:String) -> Dictionary:
	stage = worker._startup_next(stage, "selection_mode")
	var catalog = preload("res://scripts/net/content/data_catalog.gd").new()
	if not has_recovery_state and worker._authority_host_mode == "dedicated" and not bind_creation_mode(root, config.settings):
		worker._fail("无法确定专服开局模式，请提供有效的标准模式或唯一候选", stage)
		return {"ok":false}
	var content := catalog.base_content(root, "server", config.settings.get("selection_mode", ""), has_recovery_state)
	if not content.ok:
		worker._fail(content.error, stage)
		return {"ok":false}
	var modes: Dictionary = content.modes
	var mode: Dictionary = content.mode
	var entries: Array = []
	var base: Array = content.files
	var plan: Dictionary = {}
	if has_recovery_state:
		stage = worker._startup_next(stage, "recovery_plan")
		# 重新批准仅可使用固定副本内原先登记的文件，不能重新扫描外部候选目录。
		var approved := {}
		for file in worker.session.room_files: approved[file.path] = file.hash
		var fixed := catalog.base_content(isolated, "server", mode.id)
		if not fixed.ok:
			worker._fail(fixed.error, stage)
			return {"ok":false}
		base = fixed.files.filter(func(file): return approved.get(file.path) == file.hash)
		for entry in catalog.scan(isolated, "server"):
			if entry.category != "command_spells" and entry.files.all(func(file): return approved.get(file.path) == file.hash):
				entries.append(entry)
		# load_recovery_state 已完成 schema、整数、身份和座位校验。
		plan = {"ok":true, "files":worker.session.room_files.duplicate(true), "sources":[]}
	else:
		stage = worker._startup_next(stage, "catalog_scan")
		var scanned_entries: Array = catalog.scan(root, "server").filter(func(entry): return entry.category != "command_spells")
		if not catalog.errors.is_empty():
			worker._fail("\n".join(catalog.errors), stage)
			return {"ok":false}
		stage = worker._startup_next(stage, "data_plan")
		entries = scanned_entries
		plan = preload("res://scripts/net/content/room_data_plan.gd").new().build(entries, base)
		if not plan.ok:
			worker._fail(plan.error, stage)
			return {"ok":false}
	# 与 empty-room 共用 room_runtime 契约，但不读取/改变无人关闭策略。
	stage = worker._startup_next(stage, "cache_policy")
	var runtime_policy = config.get("room_runtime", {})
	if not runtime_policy is Dictionary or not runtime_policy.get("shared_cache", false) is bool:
		worker._fail("共享缓存策略无效", stage)
		return {"ok":false}
	var shared_cache: bool = worker._authority_host_mode == "dedicated" and runtime_policy.get("shared_cache", false)
	if shared_cache:
		# 只由主管的批准 storage_root 派生，不信任 config 自报缓存目录。
		if not worker.session.blobs.cache.configure_shared_root(arguments[2]):
			worker._fail(worker.session.blobs.cache.error, stage)
			return {"ok":false}
	else:
		worker.session.blobs.cache.root = config.directory.path_join("cache")
	stage = worker._startup_next(stage, "cache_population")
	for index in range(plan.files.size()):
		if has_recovery_state: continue
		# store 自身可能触发预算淘汰，先 pin；失败出口统一释放。
		worker.session.blobs.cache.pin(plan.files[index].hash)
		worker._startup_pins.append(plan.files[index].hash)
		var src_path: String = root.path_join(plan.sources[index].path)
		if not RecoveryPaths.checked(root, src_path):
			worker._fail("批准数据源路径在读取前失效", stage)
			return {"ok":false}
		# 无论是否启用跨进程共享缓存，本机启动阶段先把已校验源登记为只读来源，
		# 跳过把 97MB 额外复制进房间 cache/ 的双重落盘，组装完成后再重绑到隔离副本 isolated。
		if not worker.session.blobs.cache.register_verified_source(plan.files[index].hash, arguments[1], src_path, plan.files[index].size, true):
			worker._fail(worker.session.blobs.cache.error, stage)
			return {"ok":false}
	stage = worker._startup_next(stage, "data_assembly")
	var assembler = preload("res://scripts/net/content/room_data_assembler.gd").new()
	var validator = preload("res://scripts/net/validation/room_data_validator.gd").new()
	if DirAccess.dir_exists_absolute(isolated):
		# 重启只复用逐文件校验仍完整的目录；不覆盖或删除未知残留。
		if not RecoveryPaths.tree(worker._directory, isolated, [20000]) or not validate_fixed(validator, worker.session, isolated, plan.files, config.settings, has_recovery_state):
			worker._fail("房间已有数据目录不完整，拒绝覆盖恢复：" + "\n".join(validator.errors), stage)
			return {"ok":false}
	elif has_recovery_state:
		worker._fail("固定主机数据副本缺失，拒绝从候选 provider 重建", stage)
		return {"ok":false}
	else:
		if not assembler.assemble(isolated, plan.files, worker.session.blobs.cache):
			worker._fail(assembler.error, stage)
			return {"ok":false}
	stage = worker._startup_next(stage, "data_validation")
	if not RecoveryPaths.tree(worker._directory, isolated, [20000]) or not validate_fixed(validator, worker.session, isolated, plan.files, config.settings, has_recovery_state):
		worker._fail("\n".join(validator.errors), stage)
		return {"ok":false}
	stage = worker._startup_next(stage, "fixed_source_registration")
	# 房间数据为独立固定副本：运行/恢复一律从逐文件验证的固定副本 isolated 取字节，不再依赖可变源目录。
	for item in plan.files:
		if not worker.session.blobs.cache.register_verified_source(item.hash, worker._directory, isolated.path_join(item.path), item.size, true):
			worker._fail("固定数据只读登记失败：" + worker.session.blobs.cache.error, stage)
			return {"ok":false}
	stage = worker._startup_next(stage, "process_content")
	worker._load_process_content(isolated, config.directory.path_join("stored_jsons.dat"))
	stage = worker._startup_next(stage, "roster")
	var selected: Dictionary = validator.selected_mode
	if selected.mode.selection != mode.id:
		worker._fail("对局模式与选人声明不一致", stage)
		return {"ok":false}
	var masters := Modes.roster(selected, "master", GameStart.get_masters_can_use())
	var servants := Modes.roster(selected, "servant", GameStart.get_servants_can_use())
	if masters.is_empty() or servants.is_empty():
		worker._fail("房间数据缺少可用阵容", stage)
		return {"ok":false}
	var selector = preload("res://scripts/selection/selection_catalog.gd").registered_script(mode.script).new()
	var capacity: int = selector.capacity(masters, servants, mode)
	if capacity < selected.mode.players.max:
		worker._fail("已加载的角色不足以支持对局模式人数", stage)
		return {"ok":false}
	config.settings.capacity = int(selected.mode.players.max)
	config.settings.minimum = int(selected.mode.players.min)
	return {"ok":true, "stage":stage, "modes":modes, "mode":mode, "entries":entries, "base":base, "plan":plan, "shared_cache":shared_cache, "masters":masters, "servants":servants}


static func register_modes(session, directory: String) -> bool:
	if session.room.phase != "lobby": return true
	return session.configure_game_modes(Modes.local_choices(directory))

static func publish_and_install(worker, plan:Dictionary, isolated:String, shared_cache:bool, has_recovery_state:bool, stage:String) -> String:
	stage = worker._startup_next(stage, "blob_publication")
	for file in plan.files:
		if worker.session.has_method("publish_verified_blob"):
			if worker.session.publish_verified_blob(file.hash, int(file.size)) != file.hash:
				worker._fail("无法发布批准内容", stage)
				return ""
		else:
			var fixed_bytes:PackedByteArray = worker.session.blobs.cache.fetch(file.hash) if shared_cache or not has_recovery_state else FileAccess.get_file_as_bytes(isolated.path_join(file.path))
			if worker.session.publish_blob(fixed_bytes) != file.hash:
				worker._fail("无法发布批准内容", stage)
				return ""
	# 显式启用预检配置的房间，初始目录仅作为候选；恢复也不能绕过批准。
	stage = worker._startup_next(stage, "room_asset_installation")
	if has_recovery_state:
		if not worker.session.install_room_assets(isolated):
			worker._fail(worker.session.error, stage)
			return ""
	elif not worker.session.room.settings.has("random_sim_enabled"):
		if not worker.session.set_room_files(plan.files) or not worker.session.install_room_assets(isolated):
			worker._fail(worker.session.error, stage)
			return ""
	return stage
