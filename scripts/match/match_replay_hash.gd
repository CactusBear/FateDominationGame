extends RefCounted


static func initial_allocation_next_id(restore: Dictionary) -> int:
	var next_id: int = int(restore.get("header", {}).get("allocation", {}).get("next_id", 1))
	for id in restore.get("bindings", {}):
		next_id = maxi(next_id, int(id) + 1)
	for id in restore.get("deleted", []):
		next_id = maxi(next_id, int(id) + 1)
	return next_id


static func template(pool: Array, name: String):
	for object in pool:
		if object._name == name:
			return object
	return null


static func valid_header(r, header: Dictionary) -> bool:
	if header.has("seat_kinds"):
		if not header.seat_kinds is Dictionary or header.seat_kinds.size() != header.get("players", []).size(): return false
		for pid in header.seat_kinds:
			if not pid is int or not header.get("players", []).has(pid) or header.seat_kinds[pid] not in [r.driver.seats.AI, r.driver.seats.REMOTE, r.driver.seats.LOCAL]: return false
			if header.seat_kinds[pid] == r.driver.seats.LOCAL and pid != header.get("local_id"): return false
	var guard = header.get("runtime_guard", {})
	if not guard is Dictionary or (not guard.is_empty() and not preload("res://scripts/match/rule_budget.gd").new().configure(guard)):
		return false
	for key in ["players", "order"]:
		if not header.get(key) is Array:
			return false
		for id in header[key]:
			if not id is int:
				return false
	for key in ["seed", "local_id"]:
		if not header.get(key) is int:
			return false
	if not header.get("format") is int or int(header.format) != r.LOG_FORMAT:
		return false
	var initial = header.get("initial")
	if not initial is Dictionary or initial.size() != 3 or not initial.get("file") is String or initial.file != r.INITIAL_FILE \
			or not initial.get("sha256") is String or (initial.sha256 as String).length() != 64 \
			or not initial.get("format") is String or initial.format != r.InitialCapture.FORMAT:
		return false
	for key in ["engine", "default_master", "default_servant"]:
		if not header.get(key) is String:
			return false
	if not header.get("assignments") is Dictionary or not header.get("data") is Dictionary:
		return false
	for id in header.assignments:
		var declared = header.assignments[id]
		if not id is int or not declared is Dictionary or not declared.get("master") is String or not declared.get("servant") is String:
			return false
	return true


static func file_hash(r, path:String, maintenance:Callable = Callable()) -> String:
	if not r._tick(maintenance): return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		r.error = "无法校验存档文件: " + path
		return ""
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	var length:int = file.get_length()
	while file.get_position() < length:
		var amount:int = mini(r.MAINTENANCE_CHUNK_BYTES, length - file.get_position())
		var bytes := file.get_buffer(amount)
		if bytes.size() != amount or file.get_error() != OK:
			r.error = "校验读取失败: " + path
			break
		context.update(bytes)
		if not r._tick(maintenance): break
	file.close()
	return context.finish().hex_encode() if r.error.is_empty() else ""


static func engine_script_files(r, root:String, maintenance:Callable = Callable()) -> Array:
	if not r._tick(maintenance): return []
	var dir := DirAccess.open(root)
	if dir == null or dir.list_dir_begin() != OK:
		r.error = "无法枚举规则目录: " + root
		return []
	dir.list_dir_end()
	var result:Array = []
	for entry in ResourceLoader.list_directory(root):
		if not r._tick(maintenance): return []
		if entry.begins_with("."): continue
		var path:String = root.path_join(entry.trim_suffix("/"))
		if entry.ends_with("/"):
			result.append_array(engine_script_files(r, path, maintenance))
			if not r.error.is_empty(): return []
		elif entry.ends_with(".gd"):
			result.append(path)
	result.sort()
	return result


static func engine_script_payload(r, path:String, maintenance:Callable = Callable()) -> Dictionary:
	if not r._tick(maintenance): return {}
	var actual:String = path
	var remap:String = path + ".remap"
	if FileAccess.file_exists(remap):
		var config := ConfigFile.new()
		if config.load(remap) != OK:
			r.error = "规则脚本映射无效: " + path
			return {}
		if not config.has_section_key("remap", "path"):
			r.error = "规则脚本映射目标缺失: " + path
			return {}
		var target = config.get_value("remap", "path")
		if not target is String or not target.begins_with("res://") or target != target.simplify_path() or not target.get_extension() in ["gd", "gdc"]:
			r.error = "规则脚本映射目标无效: " + path
			return {}
		actual = target
	var digest:String = file_hash(r, actual, maintenance)
	if not r.error.is_empty() or digest.is_empty(): return {}
	return {"path": actual, "sha256": digest}


static func engine_hash(r, maintenance:Callable = Callable()) -> String:
	var paths:Array = engine_script_files(r, "res://scripts", maintenance)
	if not r.error.is_empty(): return ""
	for root in ["res://scripts/system/", "res://scripts/match/"]:
		var found:bool = false
		for path in paths:
			if path.begins_with(root):
				found = true
				break
		if not found:
			r.error = "规则指纹缺少必要目录: " + root
			return ""
	if not paths.has("res://scripts/main_menu/game_start.gd"):
		r.error = "规则指纹缺少开局脚本"
		return ""
	var manifest:Dictionary = {"godot": Engine.get_version_info(), "script_payloads": {}}
	for path in paths:
		var payload:Dictionary = engine_script_payload(r, path, maintenance)
		if not r.error.is_empty() or payload.is_empty(): return ""
		manifest.script_payloads[path] = payload
	return r.Journal._digest(var_to_bytes(manifest)).hex_encode()
