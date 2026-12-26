extends RefCounted

## 房间配额准入校验、历史落盘房间发现、启动失败只读诊断投影与崩溃子进程原地恢复重启。
## 单向依赖 server_room_process_ownership.gd，不反向 preload server_room_manager.gd。

const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const Bootstrap = preload("res://server/scripts/server_bootstrap.gd")
const ProcessOwnership = preload("res://server/scripts/server_room_process_ownership.gd")

static func active_runtime_count(manager, exclude_id:String = "") -> int:
	var count:int = 0
	for id in manager.rooms:
		if id == exclude_id: continue
		var room:Dictionary = manager.rooms[id]
		# 运行中、启动中、关闭中未释放，以及无法证明释放的 UNKNOWN 都计入。
		if int(room.get("pid", -1)) > 0 or not str(room.get("process_token", "")).is_empty(): count += 1
	return count

static func runtime_admission_error(manager, config:Dictionary, exclude_id:String = "") -> String:
	if manager.approved_data_root.is_empty(): return "批准数据根必须由本机部署入口显式提供"
	if manager.max_rooms <= 0 or not is_finite(manager.startup_seconds) or manager.startup_seconds <= 0 or not is_finite(manager.supervisor_timeout_seconds) or manager.supervisor_timeout_seconds <= 1 or manager.internal_port_base <= 0 or manager.internal_port_base > 65535 or manager.internal_port_count <= 0 or manager.internal_port_count > 65536 - manager.internal_port_base or manager.authority_host_mode not in ProcessOwnership.AUTHORITY_HOST_MODES:
		return "服务端当前资源预算无效"
	if manager._active_runtime_count(exclude_id) >= manager.max_rooms: return "运行资源配额不足"
	var port_value = config.get("port")
	if typeof(port_value) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(port_value)) or floor(float(port_value)) != port_value or int(port_value) < manager.internal_port_base or int(port_value) >= manager.internal_port_base + manager.internal_port_count:
		return "端口不在当前批准范围"
	if config.get("authority_host_mode") != manager.authority_host_mode: return "部署模式与当前策略不一致"
	for id in manager.rooms:
		var registered:Dictionary = manager.rooms[id]
		if id != exclude_id and (int(registered.get("pid",-1)) > 0 or not str(registered.get("process_token","")).is_empty()) and registered.get("port") == int(port_value):
			return "内部端口与未释放实例冲突"
	if typeof(config.get("supervisor_timeout_seconds")) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(config.supervisor_timeout_seconds)) or float(config.supervisor_timeout_seconds) != manager.supervisor_timeout_seconds:
		return "监督预算与当前策略不一致"
	for key in ["recovery_key_mismatch", "recovery_inheritance"]:
		if config.get(key) != manager.get(key): return "恢复安全策略与当前策略不一致"
	var data_root = config.get("data_root")
	if not data_root is String or not RecoveryPaths.checked(manager.approved_data_root, data_root) or not RecoveryPaths.tree(manager.approved_data_root, data_root, [20000]):
		return "数据根不在当前批准安全路径"
	return ""

static func safe_recovery_config(manager, id:String, directory:String, config:Dictionary, maintenance:Callable = Callable()) -> bool:
	return ProcessOwnership.valid_instance_id(id) and RecoveryPaths.same(directory, manager.storage_root.path_join(id)) and RecoveryPaths.checked(manager.storage_root, directory) and config.get("directory") is String and RecoveryPaths.same(config.directory, directory) and config.get("data_root") is String and RecoveryPaths.checked(manager._approved_root(), config.data_root) and RecoveryPaths.tree(manager._approved_root(), config.data_root, [20000], 0, maintenance) and RecoveryPaths.checked(directory, directory.path_join("config.json")) and RecoveryPaths.checked(directory, directory.path_join("recovery.json"), true) and RecoveryPaths.checked(directory, directory.path_join("matches"), true)

static func discover_rooms(manager) -> Dictionary:
	var result:Dictionary = {"registered":[],"errors":{}}
	if manager.approved_data_root.is_empty():
		result.errors["approved_data_root"] = "批准数据根必须由本机部署入口显式提供；原目录保留"
		return result
	if not DirAccess.dir_exists_absolute(manager.storage_root): return result
	if not RecoveryPaths.checked(manager.storage_root, manager.storage_root):
		result.errors["storage_root"] = "存储根不安全；原目录保留"
		return result
	var storage := DirAccess.open(manager.storage_root)
	for id in DirAccess.get_directories_at(manager.storage_root):
		if manager.rooms.has(id): continue
		if storage.is_link(id):
			result.errors[id] = "不从链接目录恢复房间"
			continue
		var directory:String = manager.storage_root.path_join(id)
		if not ProcessOwnership.valid_instance_id(id) or not RecoveryPaths.checked(manager.storage_root, directory):
			result.errors[id] = "房间目录名称或路径无效；原目录保留"
			continue
		var recovery:String = directory.path_join("recovery.json")
		if preload("res://server/scripts/lobby_room_dissolution.gd").recorded(directory): continue
		if not FileAccess.file_exists(recovery): continue
		if not RecoveryPaths.checked(directory, recovery) or not RecoveryPaths.checked(directory, directory.path_join("config.json")):
			result.errors[id] = "恢复文件或配置为链接；原目录保留"
			continue
		var parser := JSON.new()
		var path:String = directory.path_join("config.json")
		if not FileAccess.file_exists(path) or parser.parse(FileAccess.get_file_as_string(path)) != OK or not parser.data is Dictionary:
			result.errors[id] = "房间配置不可读"
			continue
		var config:Dictionary = parser.data
		if not manager._safe_recovery_config(id, directory, config):
			result.errors[id] = "恢复配置越过批准路径或包含链接；原目录保留"
			continue
		if config.get("authority_host_mode") not in ProcessOwnership.AUTHORITY_HOST_MODES or not ProcessOwnership.valid_instance_id(config.get("instance_id")):
			result.errors[id] = "旧房间缺少显式权威位置或实例标识，需管理员迁移；原目录保留"
			continue
		var port_value = config.get("port")
		if config.get("id") != id or not config.get("name") is String or typeof(port_value) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(port_value)) or floor(float(port_value)) != port_value or port_value < 1 or port_value > 65535:
			result.errors[id] = "房间配置身份、路径或端口无效"
			continue
		var validation = preload("res://scripts/net/session/lobby_session.gd").new()
		var valid:bool = validation.load_recovery_state(recovery)
		validation.close()
		if not valid:
			result.errors[id] = "恢复状态无效"
			continue
		manager.rooms[id] = {"id":id,"name":config.name,"port":int(port_value),"pid":-1,"instance_id":config.instance_id,"authority_host_mode":config.authority_host_mode,"directory":directory,"log_file":directory.path_join("engine.%s.log" % config.instance_id),"ready":false,"error":"等待原成员恢复","deadline":0}
		result.registered.append(id)
	return result

## 仅失败出口的只读投影；不扫描日志/配置，不持久化诊断状态，不授权READY或关闭。
## 原PID在terminate/release之前写入错误文本，句柄撤销后仍可定位创建实例。
static func startup_failure(manager, room:Dictionary, reason:String, stage:String, native_state:int) -> String:
	var report_path:String = str(room.directory).path_join("ready.json")
	var report_status:String = "missing"
	if FileAccess.file_exists(report_path):
		report_status = "path_rejected"
		if RecoveryPaths.checked(manager.storage_root,report_path):
			var file := FileAccess.open(report_path,FileAccess.READ)
			if file == null:
				report_status = "read_failed"
			else:
				# 当前READY是固定小报告；过大输入只诊断，不在失败出口制造大dump/长读取。
				var text:String = file.get_as_text() if file.get_length() <= 16384 else ""
				report_status = "oversized" if file.get_length() > 16384 else "parse_error"
				file.close()
				var parser := JSON.new()
				if report_status != "oversized" and parser.parse(text) == OK:
					var report = parser.data
					report_status = "invalid_schema_or_capabilities"
					if report is Dictionary:
						if ProcessOwnership.valid_ready_report(room,report):
							report_status = "valid_but_not_accepted"
						else:
							for field in [["ok",true],["room_id",room.id],["id",room.id],["pid",room.pid],["port",room.port],["instance_id",room.instance_id],["instance",room.instance_id],["authority_host_mode",room.authority_host_mode]]:
								if report.get(field[0]) != field[1]:
									report_status = "mismatch_" + field[0]
									break
	var native_label:String = "UNKNOWN"
	if native_state == 0: native_label = "EXITED"
	elif native_state == 1: native_label = "RUNNING"
	return "%s；stage=%s role=--server-room-worker room=%s pid=%d instance=%s mode=%s native_state=%s ready_report=%s report_path=%s" % [reason,stage,room.id,int(room.pid),room.instance_id,room.authority_host_mode,native_label,report_status,report_path]

## Guard original registration after native network callbacks; never authorize replacement.
static func recovery_binding_current(manager, binding:Dictionary, room:Dictionary) -> bool:
	return manager.binding_matches(binding) and is_same(manager.rooms.get(binding.get("room")),room) and not room.get("close_supervision",false)

## 仅重启已经落盘的房间子进程；不删除房间目录、配置或既有存档。
## 对局状态恢复由房间工作进程的恢复入口负责，本方法不伪造恢复成功。
static func recover_room(manager, id:String, expected_pid:int = -2, expected_instance_id:String = "", maintenance:Callable = Callable()) -> bool:
	manager.error = ""
	if manager.approved_data_root.is_empty():
		manager.error = "批准数据根必须由本机部署入口显式提供"
		return false
	if not manager.process_ownership_available():
		manager.error = ProcessOwnership.PROCESS_OWNERSHIP_UNAVAILABLE
		return false
	if not manager.rooms.has(id):
		manager.error = "房间不存在"
		return false
	var room:Dictionary = manager.rooms[id]
	if preload("res://server/scripts/lobby_room_dissolution.gd").recorded(room.directory):
		manager.error = "房间已经解散"
		return false
	if room.get("close_supervision",false):
		manager.error = "房间安全关闭仍受监督，禁止替换进程实例"
		return false
	if expected_pid != -2 and not ProcessOwnership.matches_instance(room, expected_pid, expected_instance_id):
		manager.error = "房间进程实例已更换，拒绝过期恢复请求"
		return false
	if int(room.pid) > 0:
		var previous_state:int = manager._process_state(room)
		if previous_state != 0:
			manager.error = "房间仍在运行" if previous_state == 1 else ProcessOwnership.PROCESS_OWNERSHIP_UNAVAILABLE
			return false
	# Callback false is sticky: tree's void maintenance seam cannot clear cancellation.
	var recovery_binding:Dictionary = manager.instance_binding(id)
	var cancelled:Array[bool] = [false]
	var service:Callable = func():
		if maintenance.is_valid() and maintenance.call() != true: cancelled[0] = true
	service.call()
	if cancelled[0] or not recovery_binding_current(manager, recovery_binding, room):
		manager.error = "恢复请求已取消或实例已更换；原存档保留"
		return false
	var config_path:String = str(room.directory).path_join("config.json")
	if not RecoveryPaths.checked(manager.storage_root, config_path):
		manager.error = "恢复配置路径不安全；原存档保留"
		return false
	if not FileAccess.file_exists(config_path):
		manager.error = "房间启动配置不存在"
		return false
	var config = JSON.parse_string(FileAccess.get_file_as_string(config_path))
	if config is Dictionary:
		# 只有已确认EXITED并成功release才能申请替代实例。
		if int(room.pid) > 0 or not str(room.get("process_token", "")).is_empty():
			if manager._process_state(room) != 0 or not manager._release_process(room):
				manager.error = "旧进程所有权未释放；原存档保留"
				return false
			room.pid = -1
			room.process_token = ""
			recovery_binding = manager.instance_binding(id)
		var admission_error:String = manager.runtime_admission_error(config)
		if not admission_error.is_empty():
			manager.error = admission_error + "；原存档保留，需管理员迁移"
			return false
	if not config is Dictionary or not manager._safe_recovery_config(id, str(room.directory), config, service):
		manager.error = "恢复配置越过批准路径或包含链接；原存档保留"
		return false
	if not config is Dictionary or config.get("id") != id or config.get("port") != room.port or config.get("instance_id") != room.instance_id or config.get("authority_host_mode") != room.authority_host_mode:
		manager.error = "房间启动配置与登记信息不一致"
		return false
	service.call()
	if cancelled[0] or not recovery_binding_current(manager, recovery_binding, room):
		manager.error = "恢复请求已取消或实例已更换；原存档保留"
		return false
	var probe := PacketPeerUDP.new()
	if probe.bind(int(room.port), "127.0.0.1") != OK:
		probe.close()
		manager.error = "房间原内部端口仍被占用"
		return false
	probe.close()
	var instance_id:String = Crypto.new().generate_random_bytes(16).hex_encode()
	config.instance_id = instance_id
	config.room_runtime = manager.room_runtime.duplicate(true)
	# 恢复的权限取当前组合根声明，旧 config 的 true 永远不是能力来源。
	config.broadcast_confirmation_capable = manager._broadcast_confirmation_capable
	if not manager._safe_recovery_config(id, str(room.directory), config, service):
		manager.error = "恢复路径在发布配置前失效；原存档保留"
		return false
	service.call()
	if cancelled[0] or not recovery_binding_current(manager, recovery_binding, room):
		manager.error = "恢复请求已取消或实例已更换；原存档保留"
		return false
	var final_admission:String = manager.runtime_admission_error(config)
	if not final_admission.is_empty():
		manager.error = final_admission + "；原存档保留，需管理员迁移"
		return false
	if not ProcessOwnership.write_configuration(config_path, config):
		manager.error = "恢复启动配置发布失败；原存档保留"
		return false
	# 必须在创建进程之前删除旧报告，避免删掉新进程已发布的 ready。
	var ready_path:String = str(room.directory).path_join("ready.json")
	if FileAccess.file_exists(ready_path) and DirAccess.remove_absolute(ready_path) != OK:
		config.instance_id = room.instance_id
		ProcessOwnership.write_configuration(config_path, config)
		manager.error = "无法清除过期就绪报告"
		return false
	var log_file:String = str(room.directory).path_join("engine.%s.log" % instance_id)
	var arguments:PackedStringArray = Bootstrap.role_scene_arguments("--server-room-worker", PackedStringArray(["--headless", "--audio-driver", "Dummy", "--path", ProjectSettings.globalize_path("res://"), "--log-file", ProjectSettings.globalize_path(log_file)]), PackedStringArray([ProjectSettings.globalize_path(config_path), ProjectSettings.globalize_path(manager._approved_root()), ProjectSettings.globalize_path(manager.storage_root)]))
	if arguments.is_empty():
		config.instance_id = room.instance_id
		ProcessOwnership.write_configuration(config_path, config)
		manager.error = "房间进程职责场景未声明；原存档保留"
		return false
	var startup_deadline:int = manager._startup_now_msec() + int(manager.startup_seconds * 1000.0)
	var spawned:Dictionary = manager._process_owner.call("spawn", OS.get_executable_path(), arguments)
	var pid:int = int(spawned.get("pid", -1))
	if pid < 0 or not spawned.get("token", "") is String or str(spawned.token).is_empty():
		config.instance_id = room.instance_id
		ProcessOwnership.write_configuration(config_path, config)
		manager.error = "无法重启房间子进程"
		return false
	if int(room.pid) > 0 and room.get("process_token", "") is String and not str(room.process_token).is_empty() and not manager._release_process(room):
		manager._process_owner.call("terminate", spawned.token, pid)
		manager._process_owner.call("release", spawned.token, pid)
		config.instance_id = room.instance_id
		ProcessOwnership.write_configuration(config_path, config)
		manager.error = "旧进程所有权释放失败；恢复失败关闭"
		return false
	room.pid = pid
	room.process_token = str(spawned.get("token", ""))
	room.instance_id = instance_id
	room.log_file = log_file
	room.ready = false
	room.ever_ready = false
	room.erase("ready_binding")
	room.supervision_unknown = false
	room.error = ""
	room.deadline = startup_deadline
	manager.rooms[id] = room
	return true
