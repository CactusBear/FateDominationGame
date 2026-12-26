class_name ServerRoomManager
extends RefCounted

const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const Bootstrap = preload("res://server/scripts/server_bootstrap.gd")
const ProcessOwnership = preload("res://server/scripts/server_room_process_ownership.gd")
const RuntimePolicies = preload("res://server/scripts/server_room_runtime_policies.gd")
const RoomRecovery = preload("res://server/scripts/server_room_recovery.gd")

const AUTHORITY_HOST_MODES = ProcessOwnership.AUTHORITY_HOST_MODES
const PROCESS_OWNERSHIP_UNAVAILABLE:String = ProcessOwnership.PROCESS_OWNERSHIP_UNAVAILABLE

var rooms: Dictionary = {}
var error: String = ""
var max_rooms: int = 16
var internal_port_base: int = 52000
var internal_port_count:int = 128
var startup_seconds: float = 30.0
var storage_root: String = "user://server_rooms"
## 本机部署职责，不接受公开 settings 覆盖；LAN/P2P 由房主机器创建此管理器。
var authority_host_mode:String = "dedicated"
var recovery_key_mismatch:String = "reject"
var recovery_inheritance:String = "host_select"
var identity_binding_required:bool = false
## 只由本机主管设置；绝不从恢复配置接受新的批准根。
var approved_data_root:String = ""
var _heartbeat_config:Dictionary = {}
var _heartbeat_instances:Dictionary = {}
## 只授权下一次本机 spawn；不读公开 settings 或历史恢复配置。
var _broadcast_confirmation_capable:bool = false
## 本机 dedicated 自动回收策略；缺配置或0秒关闭。不能来自公开房间 settings。
var room_runtime:Dictionary = {}
var _idle_attempts:Dictionary = {}
var _idle_poll_msec:int = -1000
## 主管私有原生所有者；令牌只存于本机内存，不从恢复文件认领 PID。
var _process_owner:RefCounted
var _retired_close_bindings:Dictionary = {}
var data_settings:Dictionary = {}
var supervisor_timeout_seconds: float = 5.0
var _pulse_msec: int = 0
var _feedback_supervisor = preload('res://server/scripts/feedback_supervisor.gd').new()
var _pulse_version: int = 0

func configure_deployment_broadcast_confirmation(value:Variant) -> bool:
	if not value is bool or _active_runtime_count() != 0:
		error = "播报确认能力须为本机布尔声明，且须先释放既有实例"
		return false
	_broadcast_confirmation_capable = value
	return true

func configure_heartbeat_publication(value:Variant) -> bool: return RuntimePolicies.configure_heartbeat_publication(self, value)
func heartbeat_state(id:String) -> Dictionary: return RuntimePolicies.heartbeat_state(self, id)
func _heartbeat_ready(binding:Dictionary) -> bool: return RuntimePolicies.heartbeat_ready(self, binding)
func _poll_heartbeat(normal_due:bool) -> void: RuntimePolicies.poll_heartbeat(self, normal_due)
func _write_supervisor(room:Dictionary) -> void: RuntimePolicies.write_supervisor(self, room)
func configure_room_runtime(value:Variant) -> bool: return RuntimePolicies.configure_room_runtime(self, value)
static func valid_empty_close_receipt(binding:Dictionary, request_id:String, response:Dictionary) -> bool:
	return RuntimePolicies.valid_empty_close_receipt(binding, request_id, response)
func poll_idle_rooms(console) -> void: RuntimePolicies.poll_idle_rooms(self, console)

func _approved_root() -> String:
	# 批准根是本机部署入口的授权，不得从默认目录或首次 create 推断。
	return approved_data_root

func _active_runtime_count(exclude_id:String = "") -> int: return RoomRecovery.active_runtime_count(self, exclude_id)
func runtime_admission_error(config:Dictionary, exclude_id:String = "") -> String: return RoomRecovery.runtime_admission_error(self, config, exclude_id)
func _safe_recovery_config(id:String, directory:String, config:Dictionary, maintenance:Callable = Callable()) -> bool:
	return RoomRecovery.safe_recovery_config(self, id, directory, config, maintenance)

func configure_server_policy(policy:Dictionary) -> bool:
	error = ""
	# 管理器再次逐字段校验，避免非 CLI 入口绕过约束。
	if not policy.get("authority_host_mode") is String or policy.authority_host_mode not in AUTHORITY_HOST_MODES:
		error = "权威位置策略无效"
		return false
	if not policy.get("recovery_key_mismatch") is String or policy.recovery_key_mismatch != "reject" or not policy.get("recovery_inheritance") is String or policy.recovery_inheritance != "host_select":
		error = "服务端策略字段无效"
		return false
	authority_host_mode = policy.authority_host_mode
	recovery_key_mismatch = policy.recovery_key_mismatch
	recovery_inheritance = policy.recovery_inheritance
	return true

static func valid_instance_id(value:Variant) -> bool: return ProcessOwnership.valid_instance_id(value)
static func matches_instance(room:Dictionary, pid:int, instance_id:String) -> bool: return ProcessOwnership.matches_instance(room, pid, instance_id)
static func room_code(id:String) -> String: return ProcessOwnership.room_code(id)
func resolve_room(value:String) -> String: return ProcessOwnership.resolve_room(self, value)
func process_ownership_available() -> bool: return ProcessOwnership.process_ownership_available(self)
func _process_state(room:Dictionary) -> int: return ProcessOwnership.process_state(self, room)
func _terminate_process(room:Dictionary) -> bool: return ProcessOwnership.terminate_process(self, room)
func _release_process(room:Dictionary) -> bool: return ProcessOwnership.release_process(self, room)
func instance_binding(id:String) -> Dictionary: return ProcessOwnership.instance_binding(self, id)
func binding_matches(binding:Dictionary, require_ready:bool = false) -> bool: return ProcessOwnership.binding_matches(self, binding, require_ready)
func process_identity_verified(binding:Dictionary) -> bool: return ProcessOwnership.process_identity_verified(self, binding)
func terminate_process_for_binding(binding:Dictionary) -> bool: return ProcessOwnership.terminate_process_for_binding(self, binding)
func process_state_for_binding(binding:Dictionary) -> int: return ProcessOwnership.process_state_for_binding(self, binding)
func hold_process_supervision(id:String, request_id:String) -> bool: return ProcessOwnership.hold_process_supervision(self, id, request_id)
func cancel_process_supervision(binding:Dictionary, request_id:String) -> bool: return ProcessOwnership.cancel_process_supervision(self, binding, request_id)
func retired_binding_for_request(id:String, request_id:String) -> Dictionary: return ProcessOwnership.retired_binding_for_request(self, id, request_id)
func retire_unconfirmed_close(binding:Dictionary, request_id:String) -> bool: return ProcessOwnership.retire_unconfirmed_close(self, binding, request_id)
func current_closed_binding(id:String) -> Dictionary: return ProcessOwnership.current_closed_binding(self, id)
func closed_binding_for_request(id:String, request_id:String) -> Dictionary: return ProcessOwnership.closed_binding_for_request(self, id, request_id)
func release_process_for_binding(binding:Dictionary, request_id:String) -> bool: return ProcessOwnership.release_process_for_binding(self, binding, request_id)
static func valid_ready_report(room:Dictionary, report:Variant) -> bool: return ProcessOwnership.valid_ready_report(room, report)
static func write_configuration(path:String, config:Dictionary) -> bool: return ProcessOwnership.write_configuration(path, config)

func create_room(name: String, settings: Dictionary, data_root: String) -> String:
	error = ""
	if approved_data_root.is_empty():
		error = "批准数据根必须由本机部署入口显式提供"
		return ""
	if _active_runtime_count() >= max_rooms:
		error = "运行资源配额不足"
		return ""
	if not process_ownership_available():
		error = PROCESS_OWNERSHIP_UNAVAILABLE
		return ""
	if not RecoveryPaths.checked(data_root, data_root) or not RecoveryPaths.tree(data_root, data_root, [20000]):
		error = "批准数据根必须是无链接的规范本机目录"
		return ""
	if not RecoveryPaths.checked(_approved_root(), data_root):
		error = "数据根不在本机批准范围"
		return ""
	if not DirAccess.dir_exists_absolute(storage_root):
		var storage_absolute:String = RecoveryPaths.absolute(storage_root)
		var approved_parent:String = storage_absolute.get_base_dir()
		while not approved_parent.is_empty() and not DirAccess.dir_exists_absolute(approved_parent):
			var next_parent:String = approved_parent.get_base_dir()
			if next_parent == approved_parent: break
			approved_parent = next_parent
		if approved_parent.is_empty() or not RecoveryPaths.checked(approved_parent, storage_absolute, true) or DirAccess.make_dir_recursive_absolute(storage_absolute) != OK or not RecoveryPaths.checked(storage_root, storage_root):
			error = "房间存储根不可安全建立"
			return ""
	if not RecoveryPaths.checked(storage_root, storage_root):
		error = "房间存储根包含链接或非规范路径"
		return ""
	if authority_host_mode not in AUTHORITY_HOST_MODES:
		error = "权威位置必须显式声明为 lan、p2p 或 dedicated"
		return ""
	if name.strip_edges().is_empty() or max_rooms <= 0 or not is_finite(startup_seconds) or startup_seconds <= 0 or not is_finite(supervisor_timeout_seconds) or supervisor_timeout_seconds <= 1 or internal_port_base <= 0 or internal_port_base > 65535 or internal_port_count <= 0 or internal_port_count > 65536 - internal_port_base:
		error = "房间名称或服务端资源预算无效"
		return ""
	var state = preload("res://scripts/net/session/room_state.gd").new()
	settings = settings.duplicate(true)
	for key in data_settings:
		if key not in ["random_sim_enabled", "random_sim_budget_sec"]:
			error = "服务端数据策略字段无效"
			return ""
		if not settings.has(key): settings[key] = data_settings[key]
	if not state.configure(1, settings):
		error = state.error
		return ""
	var port := -1
	for candidate in range(internal_port_base, internal_port_base + internal_port_count):
		if not rooms.values().any(func(room): return room.get("port") == candidate and (int(room.get("pid",-1)) > 0 or not str(room.get("process_token","")).is_empty())):
			var probe := PacketPeerUDP.new()
			var result:Error = probe.bind(candidate, "127.0.0.1")
			probe.close()
			if result == OK:
				port = candidate
				break
	if port < 0:
		error = "配置的内部端口范围内无可绑定端口"
		return ""
	var admission_error:String = runtime_admission_error({"port":port,"authority_host_mode":authority_host_mode,"data_root":data_root,"supervisor_timeout_seconds":supervisor_timeout_seconds,"recovery_key_mismatch":recovery_key_mismatch,"recovery_inheritance":recovery_inheritance})
	if not admission_error.is_empty():
		error = admission_error
		return ""
	var id: String = Crypto.new().generate_random_bytes(16).hex_encode()
	if rooms.keys().any(func(existing): return room_code(existing) == room_code(id)):
		error = "房间码发生冲突，请重新创建"
		return ""
	var directory := storage_root.path_join(id)
	if DirAccess.dir_exists_absolute(directory) or DirAccess.make_dir_recursive_absolute(directory) != OK:
		error = "无法建立房间专属目录"
		return ""
	var instance_id:String = Crypto.new().generate_random_bytes(16).hex_encode()
	var log_file:String = directory.path_join("engine.%s.log" % instance_id)
	var stored_settings := settings.duplicate(true)
	stored_settings["_gateway_identity_required"] = identity_binding_required
	if stored_settings.has("runtime_guard"):
		stored_settings.runtime_guard = preload("res://scripts/match/rule_budget.gd").encode_json_config(stored_settings.runtime_guard)
	if not write_configuration(directory.path_join("config.json"), {"id": id, "name": name, "settings": stored_settings, "data_root": ProjectSettings.globalize_path(data_root), "directory": ProjectSettings.globalize_path(directory), "port": port, "supervisor_timeout_seconds": supervisor_timeout_seconds, "recovery_key_mismatch":recovery_key_mismatch, "recovery_inheritance":recovery_inheritance, "authority_host_mode":authority_host_mode, "instance_id":instance_id,"room_runtime":room_runtime.duplicate(true),"broadcast_confirmation_capable":_broadcast_confirmation_capable}):
		error = "无法写入房间启动配置"
		return ""
	var arguments:PackedStringArray = Bootstrap.role_scene_arguments("--server-room-worker", PackedStringArray(["--headless", "--audio-driver", "Dummy", "--path", ProjectSettings.globalize_path("res://"), "--log-file", ProjectSettings.globalize_path(log_file)]), PackedStringArray([ProjectSettings.globalize_path(directory.path_join("config.json")), ProjectSettings.globalize_path(_approved_root()), ProjectSettings.globalize_path(storage_root)]))
	if arguments.is_empty():
		error = "房间进程职责场景未声明"
		return ""
	if not process_ownership_available():
		error = PROCESS_OWNERSHIP_UNAVAILABLE
		return ""
	var startup_deadline:int = _startup_now_msec() + int(startup_seconds * 1000.0)
	var spawned:Dictionary = _process_owner.call("spawn", OS.get_executable_path(), arguments)
	var pid:int = int(spawned.get("pid", -1))
	if pid < 0 or not spawned.get("token", "") is String or str(spawned.token).is_empty():
		error = "无法启动房间子进程"
		return ""
	rooms[id] = {"id": id, "name": name, "port": port, "pid": pid, "process_token":str(spawned.get("token", "")), "instance_id":instance_id, "authority_host_mode":authority_host_mode, "directory": directory, "log_file": log_file, "ready": false, "ever_ready": false, "supervision_unknown": false, "error": "", "deadline": startup_deadline}
	return id

func poll() -> void:
	if not process_ownership_available():
		error = PROCESS_OWNERSHIP_UNAVAILABLE
		for room in rooms.values():
			room.supervision_unknown = true
			# 曾就绪实例保持其生命周期身份；能力未知不等于首次启动失败。
		return
	var normal_due:bool = Time.get_ticks_msec() - _pulse_msec >= 1000
	if normal_due:
		_pulse_msec = Time.get_ticks_msec()
	_poll_heartbeat(normal_due)
	for room in rooms.values():
		ProcessOwnership.poll_room_supervision(self, room)
		if authority_host_mode == "dedicated" and room.pid == -1 and str(room.get("process_token", "")).is_empty() and not room.get("close_supervision", false):
			if preload("res://server/scripts/lobby_room_dissolution.gd").recorded(room.directory): rooms.erase(room.id)
	if normal_due and preload('res://scripts/feedback/authority_feedback.gd').enabled():
		_feedback_supervisor.poll(rooms)

func discover_rooms() -> Dictionary: return RoomRecovery.discover_rooms(self)
func _startup_failure(room:Dictionary, reason:String, stage:String, native_state:int) -> String:
	return RoomRecovery.startup_failure(self, room, reason, stage, native_state)

## 只观察指定实例；调用方每帧继续 poll，不重置 deadline、不认领新实例。
## 已成功启动的 ready 不因历史启动 deadline 到期而撤销。
func _startup_now_msec() -> int:
	return Time.get_ticks_msec()

func startup_status(binding:Dictionary) -> String:
	if not binding_matches(binding): return "failed"
	var room:Dictionary = rooms[binding.room]
	if not room.error.is_empty() or room.get("close_supervision",false): return "failed"
	if not process_ownership_available(): return "failed"
	if binding_matches(binding,true): return "ready"
	if room.get("ready",false) or process_state_for_binding(binding) != 1: return "failed"
	return "pending" if _startup_now_msec() < room.deadline else "failed"

func is_ready(id: String) -> bool:
	return binding_matches(instance_binding(id),true)

func recover_room(id:String, expected_pid:int = -2, expected_instance_id:String = "", maintenance:Callable = Callable()) -> bool:
	return RoomRecovery.recover_room(self, id, expected_pid, expected_instance_id, maintenance)

func stop_room(id: String, expected_pid:int = -2, expected_instance_id:String = "") -> bool:
	if not rooms.has(id):
		return false
	if expected_pid != -2 and not matches_instance(rooms[id], expected_pid, expected_instance_id):
		error = "房间进程实例已更换，拒绝过期停止请求"
		return false
	var pid: int = rooms[id].pid
	if pid > 0 and not process_ownership_available():
		error = PROCESS_OWNERSHIP_UNAVAILABLE
		return false
	if pid > 0 and (not _terminate_process(rooms[id]) or not _release_process(rooms[id])):
		error = "无法停止或释放自己的房间进程；保留登记与原目录"
		return false
	rooms.erase(id)
	return true

func close() -> void:
	for id in rooms.keys():
		stop_room(id)

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE: return
	# PREDELETE 中不能再分派 self 的脚本方法；保留原生所有者的强引用。
	# 原生 terminate 校验 token + PID 并操作创建时持有的 OS 句柄，绝不按裸 PID 认领。
	var owner:RefCounted = _process_owner
	if not is_instance_valid(owner): return
	for room in rooms.values():
		var pid:Variant = room.get("pid")
		var token:Variant = room.get("process_token")
		if not pid is int or pid <= 0 or not token is String or token.is_empty(): continue
		# 只有确认自己的进程退出后才 release；失败留给原生所有者 RAII 收尾。
		if owner.call("terminate", token, pid) == true:
			owner.call("release", token, pid)
