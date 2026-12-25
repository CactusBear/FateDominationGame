class_name RoomDataSync
extends RefCounted

## 调用方提供已批准的完整文件清单；本组件不授予数据来源信任。
var timeout_seconds: float = 30.0
var running: bool = false
var complete: bool = false
var error: String = ""
var completed_files: int = 0
## 仅由本机调用方提供，网络清单不能指定读取根。
var local_roots:Array = []
var max_local_files:int = 20000
var _local_candidates:Array = []
var _local_index:int = 0
var _required_hashes:Dictionary = {}
var _required_sizes:Dictionary = {}
const JsonLayout = preload("res://scripts/net/content/json_layout_bytes.gd")
const MAX_LAYOUT_BYTES := 1024 * 1024
const LOCAL_BUDGET_MSEC := 8
var _layout_candidates:Array = []
var _layout_index := 0
var _remaining_json:Dictionary = {}
var assembler = preload("res://scripts/net/content/room_data_assembler.gd").new()
var _session
var _files: Array = []
var _destination: String = ""
var _index: int = 0
var _active_hash: String = ""
var _last_offset: int = -1
var _last_progress: int = 0
var _pinned: Array = []
var _receiver
var _cache
var _cache_root:String = ""
var _revision := 0

func begin(session, destination: String) -> bool:
	cancel()
	complete = false
	error = ""
	completed_files = 0
	if not session.content_approved():
		return _fail("请等待房间批准当前清单后再同步")
	_revision = session.data_revision
	var files: Array = session.room_files
	if not is_finite(timeout_seconds) or timeout_seconds <= 0:
		return _fail("文件同步超时预算无效")
	if DirAccess.dir_exists_absolute(destination) or FileAccess.file_exists(destination):
		return _fail("目标会话目录已存在")
	if not assembler.validate(files, session.blobs.cache.max_file_bytes):
		return _fail(assembler.error)
	_session = session
	_receiver = session.blobs
	_cache = _receiver.cache
	_cache_root = _cache.root
	_files = files.duplicate(true)
	_destination = destination
	_index = 0
	_local_index = 0
	_local_candidates.clear()
	_required_hashes.clear()
	_required_sizes.clear()
	for item in _files:
		_required_hashes[item.hash] = item.size
		_required_sizes[item.size] = true
		if item.path.get_extension().to_lower() == "json" and item.size <= MAX_LAYOUT_BYTES:
			_remaining_json[item.hash] = item.size
	_collect_local_candidates()
	for item in _files:
		if not _pinned.any(func(pin): return pin.key == item.hash):
			_pinned.append({"key":item.hash,"token":_cache.pin(item.hash)})
	running = true
	return true

func poll() -> void:
	if not running:
		return
	if _session.data_revision != _revision or not _session.content_approved():
		_fail("房间内容批准已变化，请重新同步")
		return
	if not is_finite(timeout_seconds) or timeout_seconds <= 0:
		_fail("文件同步超时预算无效")
		return
	if _session.blobs != _receiver or _receiver.cache != _cache or _cache.root != _cache_root:
		_fail("同步过程中缓存实例或目录已改变")
		return
	if not _session.transport.is_connected_to_host():
		_fail("同步过程中连接中断")
		return
	var budget_deadline:int = Time.get_ticks_msec() + LOCAL_BUDGET_MSEC
	while _local_index < _local_candidates.size():
		_precheck_local_file(_local_candidates[_local_index])
		_local_index += 1
		if Time.get_ticks_msec() >= budget_deadline:
			return
	while not _remaining_json.is_empty() and _layout_index < _layout_candidates.size():
		_precheck_local_file(_layout_candidates[_layout_index], true)
		_layout_index += 1
		if Time.get_ticks_msec() >= budget_deadline:
			return
	while _index < _files.size():
		var item: Dictionary = _files[_index]
		if not _active_hash.is_empty():
			var pending_offset:int = _receiver.offset_for(1, _active_hash)
			if pending_offset >= 0:
				if pending_offset != _last_offset:
					_last_offset = pending_offset
					_last_progress = Time.get_ticks_msec()
				if Time.get_ticks_msec() - _last_progress > timeout_seconds * 1000.0:
					_fail("文件同步超时：" + item.path)
				return
		var bytes: PackedByteArray = _cache.fetch(item.hash)
		if bytes.size() == item.size:
			_index += 1
			completed_files = _index
			_active_hash = ""
			if Time.get_ticks_msec() >= budget_deadline:
				return
			continue
		if _active_hash.is_empty():
			if not _session.download_blob(item.hash, item.size):
				_fail("无法请求所需文件：" + item.path)
				return
			_active_hash = item.hash
			_last_offset = 0
			_last_progress = Time.get_ticks_msec()
			return
		_fail("主机拒绝或文件校验失败：" + item.path)
		return
	# 房主的监督心跳也由主循环驱动，组装和发布重试必须分帧让出执行权。
	if not assembler.running and not assembler.start(_destination, _files, _cache):
		_fail(assembler.error)
		return
	assembler.poll()
	if assembler.running:
		return
	if not assembler.complete:
		_fail(assembler.error)
		return
	complete = true
	running = false
	_release_pins()

func install_and_confirm() -> bool:
	if not complete or _session == null or _session.data_revision != _revision or not _session.content_approved():
		return _fail("同步未完成或房间批准版本已变化")
	var session = _session
	var revision := _revision
	if not session.install_room_assets(_destination): return _fail(session.error)
	# 安装发出 changed 信号，期间可能取消同步或切换房间。
	if _session != session or _revision != revision: return false
	if session.request("data_ack", {"revision":revision}) != OK:
		return _fail("未能确认房间内容，请重新同步")
	return true

func cancel() -> void:
	if assembler.running:
		assembler.cancel()
	if _receiver != null and not _active_hash.is_empty():
		_receiver.cancel_blob(1, _active_hash)
	_release_pins()
	_active_hash = ""
	_session = null
	_receiver = null
	_cache = null
	_cache_root = ""
	running = false
	_local_candidates.clear()
	_required_hashes.clear()
	_required_sizes.clear()
	_layout_candidates.clear()
	_layout_index = 0
	_remaining_json.clear()

func _collect_local_candidates() -> void:
	var paths = preload("res://server/scripts/recovery_path_safety.gd")
	if max_local_files <= 0: return
	for declared in local_roots:
		if not declared is String: continue
		var root:String = paths.absolute(declared)
		if root.is_empty() or not paths.checked(root, root): continue
		var pending:Array[String] = [root]
		var visited:int = 0
		while not pending.is_empty() and visited < max_local_files and _local_candidates.size() < max_local_files:
			var directory:String = pending.pop_back()
			visited += 1
			if not paths.checked(root, directory): continue
			var dir := DirAccess.open(directory)
			if dir == null: continue
			for folder in dir.get_directories():
				if not dir.is_link(folder) and not folder.begins_with(".") and pending.size() < max_local_files:
					pending.append(directory.path_join(folder))
			for name in dir.get_files():
				if dir.is_link(name) or _local_candidates.size() >= max_local_files: continue
				var path:String = directory.path_join(name)
				if not paths.checked(root, path): continue
				var file := FileAccess.open(path, FileAccess.READ)
				if file == null: continue
				var size := file.get_length()
				file.close()
				var candidate := {"root":root, "path":path}
				if _required_sizes.has(size): _local_candidates.append(candidate)
				if not _remaining_json.is_empty() and name.get_extension().to_lower() == "json" and size <= MAX_LAYOUT_BYTES and _layout_candidates.size() < max_local_files:
					_layout_candidates.append(candidate)

func _precheck_local_file(candidate:Dictionary, compact_layout := false) -> void:
	var paths = preload("res://server/scripts/recovery_path_safety.gd")
	if not paths.checked(candidate.root, candidate.path): return
	var file := FileAccess.open(candidate.path, FileAccess.READ)
	if file == null: return
	var size := file.get_length()
	if size > _cache.max_file_bytes or (compact_layout and size > MAX_LAYOUT_BYTES) or (not compact_layout and not _required_sizes.has(size)): return
	var bytes:PackedByteArray = file.get_buffer(size)
	file.close()
	if bytes.size() != size or not paths.checked(candidate.root, candidate.path): return
	if compact_layout:
		bytes = JsonLayout.match_layout(bytes, _remaining_json, _required_sizes, MAX_LAYOUT_BYTES)
		if bytes.is_empty(): return
	var hash:String = _cache.digest(bytes)
	if compact_layout and not _remaining_json.has(hash): return
	if _required_hashes.get(hash, -1) != bytes.size(): return
	# store 再验哈希和安全发布；本机损坏或不可用时仍走正常下载。
	if _session.blobs.cache.fetch(hash).size() == bytes.size() or _session.blobs.cache.store(hash, bytes):
		_required_hashes.erase(hash)
		_remaining_json.erase(hash)

func _release_pins() -> void:
	if _cache != null:
		for pin in _pinned:
			_cache.unpin(pin.key, pin.token)
	_pinned.clear()

func _fail(reason: String) -> bool:
	error = reason
	complete = false
	cancel()
	return false
