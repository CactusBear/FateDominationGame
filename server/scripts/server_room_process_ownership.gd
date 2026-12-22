extends RefCounted

## 房间实例标识、短码与 FateProcessOwner 原生工作进程所有权及关闭监督绑定状态机。
## 单向基础模块：不 preload server_room_manager.gd，避免循环依赖。

const AUTHORITY_HOST_MODES = ["lan", "p2p", "dedicated"]
const PROCESS_OWNERSHIP_UNAVAILABLE:String = "原生工作进程所有权验证不可用；禁止启动、恢复或操作未验证的进程，原目录保留"
const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const AtomicReplace = preload("res://scripts/io/atomic_file_replace.gd")
const ValidatedContent = preload("res://scripts/io/validated_file_content.gd")

static func valid_instance_id(value:Variant) -> bool:
	if not value is String or value.length() != 32: return false
	for character in value:
		if character not in "0123456789abcdef": return false
	return true

static func matches_instance(room:Dictionary, pid:int, instance_id:String) -> bool:
	return room.get("pid") == pid and room.get("instance_id") == instance_id and valid_instance_id(instance_id)

## 对外短码不替代内部身份；仅在当前房间集合内做唯一匹配。
static func room_code(id:String) -> String:
	if not valid_instance_id(id): return ""
	var alphabet:String = "ABCDEFGHJKLMNPQR"
	var code:String = ""
	for character in id.left(8):
		code += alphabet["0123456789abcdef".find(character)]
	return code

static func resolve_room(manager, value:String) -> String:
	if value.is_empty(): return ""
	if manager.rooms.has(value): return value
	var found:String = ""
	for id in manager.rooms:
		if room_code(id) == value.to_upper():
			if not found.is_empty(): return ""
			found = id
	return found

static func process_ownership_available(manager) -> bool:
	if not is_instance_valid(manager._process_owner):
		manager._process_owner = null
	if manager._process_owner == null:
		if not ClassDB.class_exists("FateProcessOwner"): return false
		manager._process_owner = ClassDB.instantiate("FateProcessOwner")
	return manager._process_owner != null and manager._process_owner.call("available") == true

static func process_state(manager, room:Dictionary) -> int:
	if manager._process_owner == null or not room.get("process_token") is String: return -1
	return int(manager._process_owner.call("state", room.process_token, int(room.pid)))

static func terminate_process(manager, room:Dictionary) -> bool:
	if manager._process_owner == null or not room.get("process_token") is String: return false
	return manager._process_owner.call("terminate", room.process_token, int(room.pid)) == true

static func release_process(manager, room:Dictionary) -> bool:
	if manager._process_owner == null or not room.get("process_token") is String: return false
	return manager._process_owner.call("release", room.process_token, int(room.pid)) == true

static func instance_binding(manager, id:String) -> Dictionary:
	if not manager.rooms.has(id): return {}
	var room:Dictionary = manager.rooms[id]
	if not valid_instance_id(room.get("instance_id")) or room.get("authority_host_mode") not in AUTHORITY_HOST_MODES: return {}
	return {"room":id,"pid":room.pid,"instance_id":room.instance_id,"authority_host_mode":room.authority_host_mode}

static func binding_matches(manager, binding:Dictionary, require_ready:bool = false) -> bool:
	if not binding.get("room") is String or not manager.rooms.has(binding.room): return false
	var room:Dictionary = manager.rooms[binding.room]
	if not binding.get("pid") is int or not binding.get("instance_id") is String or room.get("id") != binding.room or binding.get("authority_host_mode") not in AUTHORITY_HOST_MODES: return false
	if not matches_instance(room,binding.pid,binding.instance_id) or binding.get("authority_host_mode") != room.get("authority_host_mode"): return false
	if not require_ready: return true
	return room.get("ready",false) and not room.get("supervision_unknown",false) and manager._heartbeat_ready(binding) and binding.pid > 0 and manager.process_identity_verified(binding)

static func process_identity_verified(manager, binding:Dictionary) -> bool:
	if not manager.process_ownership_available():
		manager.error = PROCESS_OWNERSHIP_UNAVAILABLE
		return false
	if not manager.binding_matches(binding) or binding.pid <= 0: return false
	var room:Dictionary = manager.rooms[binding.room]
	if not room.get("process_token") is String: return false
	return manager._process_owner.call("verify", room.process_token, binding.pid) == true

## 仅供可信本机管理员入口组合；不保存、不 release、不撤销房间登记。
## 复用创建时持有的原生句柄；错误/旧实例/UNKNOWN 不能退回裸 PID。
static func terminate_process_for_binding(manager, binding:Dictionary) -> bool:
	if not manager.process_identity_verified(binding): return false
	var room:Dictionary = manager.rooms[binding.room]
	if not manager._terminate_process(room) or manager.process_state_for_binding(binding) != 0: return false
	room.ready = false
	return true

## UNKNOWN 不等于 EXITED；不允许调用方退回裸 PID 判活。
static func process_state_for_binding(manager, binding:Dictionary) -> int:
	if not manager.process_ownership_available() or not manager.binding_matches(binding): return -1
	var room:Dictionary = manager.rooms[binding.room]
	if not room.get("process_token") is String or str(room.process_token).is_empty(): return -1
	return manager._process_state(room)

static func hold_process_supervision(manager, id:String, request_id:String) -> bool:
	if not valid_instance_id(request_id) or manager.process_state_for_binding(manager.instance_binding(id)) != 1: return false
	if manager.rooms[id].get("close_supervision",false) and manager.rooms[id].get("close_request_id") != request_id: return false
	manager.rooms[id]["close_request_id"] = request_id
	manager.rooms[id]["close_supervision"] = true
	return true

## 仅撤销当前绑定的关闭监督，不 release、不终止进程、不改变 ready/error。
## 调用方只在发布失败或完整绑定的最终拒绝后调用；超时/UNKNOWN 不属于拒绝。
static func cancel_process_supervision(manager, binding:Dictionary, request_id:String) -> bool:
	if not manager.binding_matches(binding) or manager.rooms[binding.room].get("close_request_id") != request_id: return false
	manager.rooms[binding.room]["close_supervision"] = false
	manager.rooms[binding.room].erase("close_request_id")
	return true

## 只保留已由真实句柄确认退出、成功 release 的那一个 close 请求身份。
## 此历史证据仅用于最终回执读取，不参与判活、恢复或 terminate。
## 未确认保存的退出证据只授权回执读取，不授权判活、恢复或停止新实例。
static func retired_binding_for_request(manager, id:String, request_id:String) -> Dictionary:
	var binding:Dictionary = manager._retired_close_bindings.get(request_id,{})
	return binding.duplicate(true) if binding.get("room") == id else {}

static func retire_unconfirmed_close(manager, binding:Dictionary, request_id:String) -> bool:
	if not manager.release_process_for_binding(binding,request_id): return false
	manager._retired_close_bindings[request_id] = binding.merged({"request_id":request_id})
	manager.rooms[binding.room].erase("closed_process_binding")
	return true

## 只提供当前已释放实例的请求身份；不证明保存、不返回 retired 未确认档案。
## 所有真实性校验仍由既有精确 request 查询承担，返回值为独立副本。
static func current_closed_binding(manager, id:String) -> Dictionary:
	var closed:Dictionary = manager.rooms.get(id,{}).get("closed_process_binding",{})
	var request_id:Variant = closed.get("request_id")
	if not valid_instance_id(request_id): return {}
	return manager.closed_binding_for_request(id,request_id)

static func closed_binding_for_request(manager, id:String, request_id:String) -> Dictionary:
	var room:Dictionary = manager.rooms.get(id,{})
	var closed:Dictionary = room.get("closed_process_binding",{})
	if room.get("pid") != -1 or room.get("process_token","") != "": return {}
	if closed.get("request_id") != request_id or closed.get("room") != id: return {}
	if closed.get("instance_id") != room.get("instance_id") or closed.get("authority_host_mode") != room.get("authority_host_mode"): return {}
	return closed.duplicate(true)

static func release_process_for_binding(manager, binding:Dictionary, request_id:String) -> bool:
	if not valid_instance_id(request_id) or manager.process_state_for_binding(binding) != 0: return false
	var room:Dictionary = manager.rooms[binding.room]
	if not room.get("close_supervision",false) or room.get("close_request_id") != request_id or not manager._release_process(room): return false
	var closed:Dictionary = binding.duplicate(true)
	closed["request_id"] = request_id
	room.closed_process_binding = closed
	room.pid = -1
	room.process_token = ""
	room.close_supervision = false
	room.erase("close_request_id")
	room.ready = false
	return true

static func valid_ready_report(room:Dictionary, report:Variant) -> bool:
	if not report is Dictionary: return false
	if not report.get("capabilities") is Dictionary: return false
	for key in ["root_transaction_rollback", "can_rollback_now", "execution_trace", "root_transaction_audit", "process_restart_is_rollback"]:
		if not report.capabilities.get(key) is bool: return false
	if report.capabilities.process_restart_is_rollback: return false
	return report.get("ok") == true and report.get("room_id") == room.id and report.get("id") == room.id and report.get("port") == room.port and report.get("pid") == room.pid and report.get("instance_id") == room.instance_id and valid_instance_id(report.instance_id) and report.get("instance") == room.instance_id and report.get("authority_host_mode") == room.authority_host_mode

static func write_configuration(path:String, config:Dictionary) -> bool:
	var temporary:String = path + ".%d.tmp" % OS.get_process_id()
	if not RecoveryPaths.checked(path.get_base_dir(), path, true) or not RecoveryPaths.checked(path.get_base_dir(), temporary, true): return false
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return false
	var encoded: PackedByteArray = JSON.stringify(config).to_utf8_buffer()
	file.store_buffer(encoded)
	file.flush()
	var result:Error = file.get_error()
	file.close()
	if result == OK and RecoveryPaths.checked(path.get_base_dir(), temporary) and RecoveryPaths.checked(path.get_base_dir(), path, true) and ValidatedContent.matches_bytes(temporary, encoded):
		if FileAccess.file_exists(path):
			if AtomicReplace.replace_validated_file(temporary, path, encoded.size()).get("ok", false) == true: return true
		elif not DirAccess.dir_exists_absolute(path) and DirAccess.rename_absolute(temporary, path) == OK:
			return true
	if RecoveryPaths.checked(path.get_base_dir(), temporary): DirAccess.remove_absolute(temporary)
	return false

static func poll_room_supervision(manager, room:Dictionary) -> void:
	if room.pid == -1 and manager.heartbeat_state(room.id).get("close_status") == "completed": return
	var current_state:int = manager._process_state(room)
	if current_state != 1:
		room.supervision_unknown = current_state < 0
		if current_state == 0: room.ready = false
		# 关闭消费者先读取最终回执，再确认退出并 release，不能提前改 PID。
		if room.get("close_supervision",false): return
		if current_state < 0 and int(room.pid) > 0:
			manager.error = manager._startup_failure(room,PROCESS_OWNERSHIP_UNAVAILABLE,"native_state_unknown",current_state) if not room.get("ever_ready",false) else PROCESS_OWNERSHIP_UNAVAILABLE
			return
		if current_state == 0 and int(room.pid) > 0 and room.get("process_token", "") is String and not str(room.process_token).is_empty():
			if room.error.is_empty() and not room.get("ever_ready",false):
				room.error = manager._startup_failure(room,"房间进程在就绪前退出","worker_exit_before_ready",current_state)
				manager.error = room.error
			if manager._release_process(room):
				room.pid = -1
				room.process_token = ""
				return
			room.error = "无法释放已退出房间的进程所有权；保留原目录"
		if room.error.is_empty():
			room.error = "房间进程已经退出" if current_state == 0 or room.pid <= 0 else PROCESS_OWNERSHIP_UNAVAILABLE
		return
	# 能力恢复后复验当前 token/PID/binding，失败保持未知，不走旧启动期限。
	if room.get("supervision_unknown",false):
		if not manager.process_identity_verified(manager.instance_binding(room.id)): return
		room.supervision_unknown = false
	# 未决关闭由回执消费者收尾，不以启动超时或 transient UNKNOWN 强杀。
	if room.get("close_supervision",false): return
	if not room.error.is_empty():
		room.ready = false
		if not manager._terminate_process(room): room.error = "无法停止自己的房间进程；保留所有权与原目录"
		return
	if room.ready:
		room.ever_ready = true
		room.ready_binding = manager.instance_binding(room.id)
		return
	# 曾就绪的同一binding重新确认身份即可恢复监督，不重新消费历史启动期限。
	if room.get("ever_ready",false) and room.get("ready_binding",{}) == manager.instance_binding(room.id):
		room.ready = manager.process_identity_verified(manager.instance_binding(room.id))
		return
	# 先检查墙钟：截止后才看到的报告不能让启动预算失效。
	if manager._startup_now_msec() >= room.deadline:
		room.error = manager._startup_failure(room,"房间启动超时","startup_deadline",current_state)
		manager.error = room.error
		if not manager._terminate_process(room):
			room.error += "；无法停止自己的房间进程；保留所有权与原目录"
			manager.error = room.error
		return
	var path: String = room.directory.path_join("ready.json")
	if FileAccess.file_exists(path):
		var parser := JSON.new()
		# 发布过程中短读不构成完整的无效binding证据；只等既有启动预算，不猜重试期限。
		if parser.parse(FileAccess.get_file_as_string(path)) != OK: return
		var report = parser.data
		if not valid_ready_report(room, report):
			room.error = manager._startup_failure(room,"房间就绪报告无效","ready_report",current_state)
			manager.error = room.error
		else:
			# 日志供审计读取，不同步扫描完整日志阻塞路由；就绪由实例报告确认。
			room.capabilities = report.capabilities.duplicate(true)
			room.ready = manager._process_state(room) == 1 and manager._startup_now_msec() < room.deadline
			if room.ready:
				room.ever_ready = true
				room.ready_binding = manager.instance_binding(room.id)
	if not room.ready and manager._startup_now_msec() >= room.deadline:
		room.error = manager._startup_failure(room,"房间启动超时","ready_report_deadline",manager._process_state(room))
		manager.error = room.error
	if not room.error.is_empty():
		if not manager._terminate_process(room):
			room.error += "；无法停止自己的房间进程；保留所有权与原目录"
			manager.error = room.error

## 只读校验当前绑定实例的公开房间摘要（房主、人数、容量、密码与阶段），不参与授权与判活。
static func read_room_summary(manager, room:Dictionary) -> Dictionary:
	var fallback := {"owner_name": "", "player_count": 0, "capacity": 0, "spectator_count": 0, "password_required": false, "phase": ""}
	var binding:Dictionary = manager.instance_binding(str(room.get("id", "")))
	if binding.is_empty() or not manager.binding_matches(binding):
		return fallback
	var directory:String = str(room.get("directory", ""))
	if directory.is_empty():
		return fallback
	var path:String = directory.path_join("summary.json")
	if not RecoveryPaths.checked(manager.storage_root, path) or not FileAccess.file_exists(path):
		return fallback
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return fallback
	var length:int = file.get_length()
	var text:String = file.get_as_text() if length > 0 and length <= 4096 else ""
	file.close()
	if text.is_empty():
		return fallback
	var parser := JSON.new()
	if parser.parse(text) != OK or not parser.data is Dictionary:
		return fallback
	var data:Dictionary = parser.data
	if data.get("room") != binding.room or data.get("pid") != binding.pid or data.get("instance_id") != binding.instance_id or data.get("authority_host_mode") != binding.authority_host_mode:
		return fallback
	var pcount = data.get("player_count", 0)
	var cap = data.get("capacity", 0)
	var scount = data.get("spectator_count", 0)
	var phase = data.get("phase", "")
	var oname = data.get("owner_name", "")
	var pwd = data.get("password_required", false)
	if typeof(pcount) not in [TYPE_INT, TYPE_FLOAT] or typeof(cap) not in [TYPE_INT, TYPE_FLOAT] or typeof(scount) not in [TYPE_INT, TYPE_FLOAT]:
		return fallback
	if not phase is String or not oname is String or not pwd is bool:
		return fallback
	return {
		"owner_name": oname.strip_edges().left(32),
		"player_count": maxi(0, int(pcount)),
		"capacity": maxi(0, int(cap)),
		"spectator_count": maxi(0, int(scount)),
		"password_required": pwd,
		"phase": phase.left(24),
	}

