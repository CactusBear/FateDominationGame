extends RefCounted

## 房间子进程冷启动内容目录扫描、Blob 缓存填充、隔离数据装配校验与固定资产发布。
## 单向辅助模块：不反向 preload server_room_worker.gd。

const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")

static func prepare_and_load(worker, config:Dictionary, root:String, isolated:String, has_recovery_state:bool, arguments:PackedStringArray, stage:String) -> Dictionary:
	stage = worker._startup_next(stage, "selection_mode")
	var modes = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("selection_modes.json")))
	if not modes is Dictionary or not modes.get("modes") is Array:
		worker._fail("服务端本机选人配置无效", stage)
		return {"ok":false}
	var mode: Dictionary = {}
	for candidate in modes.modes:
		if candidate is Dictionary and candidate.get("id") == config.settings.get("selection_mode"):
			mode = candidate
	if mode.is_empty():
		worker._fail("服务端未声明所选选人模式", stage)
		return {"ok":false}
	var entries: Array = []
	var base: Array = []
	var plan: Dictionary = {}
	if has_recovery_state:
		stage = worker._startup_next(stage, "recovery_plan")
		# load_recovery_state 已完成 schema、整数、身份和座位校验。
		plan = {"ok":true, "files":worker.session.room_files.duplicate(true), "sources":[]}
	else:
		stage = worker._startup_next(stage, "catalog_scan")
		var catalog = preload("res://scripts/net/content/data_catalog.gd").new()
		var scanned_entries: Array = catalog.scan(root, "server").filter(func(entry): return entry.category != "command_spells")
		if not catalog.errors.is_empty():
			worker._fail("\n".join(catalog.errors), stage)
			return {"ok":false}
		stage = worker._startup_next(stage, "data_plan")
		entries = scanned_entries
		for path in catalog._files(root, "card_backs") + catalog._files(root, "command_spells") + ["selection_modes.json"]:
			if path.get_extension() not in catalog.EXTENSIONS: continue
			base.append({"provider": "server", "path": path, "hash": FileAccess.get_sha256(root.path_join(path)), "size": FileAccess.get_file_as_bytes(root.path_join(path)).size()})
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
		if not RecoveryPaths.checked(root, root.path_join(plan.sources[index].path)):
			worker._fail("批准数据源路径在读取前失效", stage)
			return {"ok":false}
		if shared_cache:
			if not worker.session.blobs.cache.register_verified_source(plan.files[index].hash, arguments[1], root.path_join(plan.sources[index].path), plan.files[index].size):
				worker._fail(worker.session.blobs.cache.error, stage)
				return {"ok":false}
		else:
			var bytes := FileAccess.get_file_as_bytes(root.path_join(plan.sources[index].path))
			if not worker.session.blobs.cache.store(plan.files[index].hash, bytes):
				worker._fail(worker.session.blobs.cache.error, stage)
				return {"ok":false}
	stage = worker._startup_next(stage, "data_assembly")
	var assembler = preload("res://scripts/net/content/room_data_assembler.gd").new()
	var validator = preload("res://scripts/net/validation/room_data_validator.gd").new()
	if DirAccess.dir_exists_absolute(isolated):
		# 重启只复用逐文件校验仍完整的目录；不覆盖或删除未知残留。
		if not RecoveryPaths.tree(worker._directory, isolated, [20000]) or not validator.validate(isolated, plan.files):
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
	if not RecoveryPaths.tree(worker._directory, isolated, [20000]) or not validator.validate(isolated, plan.files):
		worker._fail("\n".join(validator.errors), stage)
		return {"ok":false}
	stage = worker._startup_next(stage, "fixed_source_registration")
	if shared_cache:
		# 房间数据仍为独立副本。运行/恢复只从逐文件验证的固定副本取字节，
		# 不再依赖可变 provider；同 hash 的另一相对路径可提供相同内容。
		for item in plan.files:
			if not worker.session.blobs.cache.register_verified_source(item.hash, worker._directory, isolated.path_join(item.path), item.size):
				worker._fail("固定数据只读登记失败：" + worker.session.blobs.cache.error, stage)
				return {"ok":false}
	stage = worker._startup_next(stage, "process_content")
	worker._load_process_content(isolated, config.directory.path_join("stored_jsons.dat"))
	stage = worker._startup_next(stage, "roster")
	var masters: Array = GameStart.get_masters_can_use()
	var servants: Array = GameStart.get_servants_can_use()
	if masters.is_empty() or servants.is_empty():
		worker._fail("房间数据缺少可用阵容", stage)
		return {"ok":false}
	return {"ok":true, "stage":stage, "modes":modes, "mode":mode, "entries":entries, "base":base, "plan":plan, "shared_cache":shared_cache, "masters":masters, "servants":servants}

static func publish_and_install(worker, plan:Dictionary, isolated:String, shared_cache:bool, has_recovery_state:bool, stage:String) -> String:
	stage = worker._startup_next(stage, "blob_publication")
	for file in plan.files:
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
