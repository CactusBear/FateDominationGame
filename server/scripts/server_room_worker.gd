extends Node

var _system_signals
## 存档文件扩展名（D90.19-35）。
const ARCHIVE_EXTENSION := "fatesave"
const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const ConsoleChannel = preload("res://server/scripts/server_console_channel.gd")
const RoomManager = preload("res://server/scripts/server_room_manager.gd")
const WorkerContent = preload("res://server/scripts/server_room_worker_content.gd")
const WorkerRecovery = preload("res://server/scripts/server_room_worker_recovery.gd")

var session = preload("res://scripts/net/session/lobby_session.gd").new()
var _data_approval = preload("res://server/scripts/server_data_approval.gd").new()
var _control = preload("res://server/scripts/server_room_control.gd").new()
var _archives = preload("res://server/scripts/server_archive_service.gd").new()
var _directory: String = ""
var _room_id: String = ""
var _authority_host_mode:String = ""
var _supervisor_timeout_msec: int = 0
var _supervisor_seen_msec: int = 0
var _supervisor_version: int = -1
var _supervisor_close_attempted:bool = false
var _supervisor_loss_result:Dictionary = {}
var _supervisor_loss_published:bool = false
var _recovery_attempted: bool = false
var _lan_identity_bridge
var _startup_pins:Array = []
var _copy_source_root:String = ""
var _copied_origin:Dictionary = {}
var _origin_snapshot:String = ""
var _idle_publish_msec:int = -1000
var _summary_publish_msec:int = -1000
var _summary_signature:String = ""
var _supervisor_poll_msec:int = -1000
var _control_poll_msec:int = -1000
var recovery_copy_max_bytes:int = 2 * 1024 * 1024 * 1024
var recovery_copy_max_file_bytes:int = 64 * 1024 * 1024
const RECOVERY_COPY_CHUNK_BYTES:int = 64 * 1024

## 仅本机业务组合根注入；没有确认消费者的 worker 保持 Session 默认 false。
## 不读取 settings、窗口状态或 controllers 来猜测能力。
func configure_deployment_broadcast_confirmation(value:Variant) -> bool:
	if not value is bool: return false
	return session.declare_broadcast_confirmation(value)

func _ready() -> void:
	Engine.max_fps = 60 # 限帧避免无头子进程空转扫盘拖慢前台
	var stage:String = _startup_begin("signal_protection")
	_system_signals = preload("res://server/scripts/server_process_signals.gd").create()
	if _system_signals == null or not _system_signals.protect_worker():
		_fail("房间子进程信号保护不可用", stage)
		return
	stage = _startup_next(stage, "launch_arguments")
	var arguments := OS.get_cmdline_user_args()
	arguments.erase("--server-room-worker")
	if arguments.size() != 3:
		_startup_result(stage, -1)
		push_error("房间子进程需要本机配置路径")
		get_tree().quit(2)
		return
	stage = _startup_next(stage, "configuration")
	# 授权根来自本机主管参数，不信任 config 中自报的批准根。
	if not RecoveryPaths.checked(arguments[2], arguments[0]):
		_fail("房间启动配置不在主管批准目录", stage)
		return
	var config = JSON.parse_string(FileAccess.get_file_as_string(arguments[0]))
	if not config is Dictionary or not config.get("data_root") is String or not config.get("directory") is String or not config.get("settings") is Dictionary or not config.get("id") is String or not _valid_integer(config.get("port"), 1, 65535):
		_fail("房间启动配置无效", stage)
		return
	var recovery_state_path:String = config.directory.path_join("recovery.json")
	var has_recovery_state:bool = FileAccess.file_exists(recovery_state_path)
	var recovery_digest:String = FileAccess.get_sha256(recovery_state_path) if has_recovery_state else ""
	if not RoomManager.valid_instance_id(config.id) or not RecoveryPaths.same(config.directory, arguments[2].path_join(config.id)) or not RecoveryPaths.same(arguments[0], config.directory.path_join("config.json")) or not RecoveryPaths.checked(arguments[2], config.directory) or (not has_recovery_state and (not RecoveryPaths.checked(arguments[1], config.data_root) or not RecoveryPaths.tree(arguments[1], config.data_root, [20000]))):
		_fail("房间目录或数据根越过批准范围或包含链接", stage)
		return
	for child in ["control", "cache", "data", "preflight", "matches", "recovery.json", "stored_jsons.dat", "ready.json", "ready.json.tmp", "summary.json", "summary.json.tmp"]:
		if not RecoveryPaths.checked(config.directory, config.directory.path_join(child), true):
			_fail("房间内部路径不安全：" + child, stage)
			return
	if config.get("authority_host_mode") not in RoomManager.AUTHORITY_HOST_MODES or not RoomManager.valid_instance_id(config.get("instance_id")):
		_fail("权威位置或进程实例未显式声明", stage)
		return
	if not _control.empty_policy.configure(config.get("room_runtime",{})):
		_fail("房间无人等待配置无效", stage)
		return
	_authority_host_mode = config.authority_host_mode
	# 顶层本机启动配置由批准组合根提供；不是公开房间设置或远端声明。
	if not configure_deployment_broadcast_confirmation(config.get("broadcast_confirmation_capable", false)):
		_fail("本机播报确认消费能力声明无效", stage)
		return
	if config.get("recovery_key_mismatch", "reject") != "reject" or config.get("recovery_inheritance", "host_select") != "host_select":
		_fail("房间恢复策略无效", stage)
		return
	# 复用管理通道的随机实例，不另建一套管理凭据。
	_control.instance_id = config.instance_id
	_control.room_id = config.id
	_control.authority_host_mode = config.authority_host_mode
	if _authority_host_mode == "lan": session.restore_failed_closed.connect(_publish_lan_restore_refusal)
	session.authority_host_mode = config.authority_host_mode
	stage = _startup_next(stage, "settings")
	# 本机配置中的专用策略由网关覆盖写入，不进入公开房间设置。
	var identity_required = config.settings.get("_gateway_identity_required",false)
	if not identity_required is bool:
		_fail("房间身份策略无效", stage)
		return
	# LAN/P2P 永不接受无密钥绑定旧档或身份策略降级。
	if _authority_host_mode in ["lan", "p2p"]: identity_required = true
	config.settings.erase("_gateway_identity_required")
	var decoded:Dictionary = preload("res://scripts/net/session/room_state.gd").decode_json_settings(config.settings)
	if not decoded.ok:
		_fail(decoded.error, stage)
		return
	config.settings = decoded.settings
	var root: String = config.data_root
	if typeof(config.get("supervisor_timeout_seconds")) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(config.supervisor_timeout_seconds)) or config.supervisor_timeout_seconds <= 1:
		_fail("主管心跳预算无效", stage)
		return
	_directory = config.directory
	_control.directory = _directory.path_join("control")
	_control.session = session
	_control.restore_snapshot = _prepare_manual_restore_snapshot
	_control.restore_transaction = _restore_manual_match
	_archives.configure(session,_control,arguments[2])
	session.archive_requested.connect(_archives.receive)
	_control.shutdown_ready.connect(_shutdown_after_control)
	# 四模式强制录制（D90.19-45/50）：不再读录制开关；存档文件名里带房间名（D90.19-52）。
	session.archive_root = config.directory.path_join("matches")
	session.archive_label = str(config.get("name", ""))
	# 先以强制认证策略读取旧档；既有 schema/身份/固定数据检查失败即关闭。
	# recovery_state_path 在 host() 前清空，禁止空大厅覆盖旧档。
	var isolated: String = config.directory.path_join("data")
	if has_recovery_state:
		stage = _startup_next(stage, "recovery_precheck")
		session._identity_binding_required = identity_required
		if not session.load_recovery_state(recovery_state_path):
			_fail("恢复文件无效，原档保留：" + session.error, stage)
			return
		config.settings = session.room.settings.duplicate(true)
		var approved := WorkerContent.approved_root(config.directory, session.room_files)
		var archive_data:String = preload("res://server/scripts/archive_restore_content.gd").root_for_files(config.directory,session.room_files)
		if not approved.is_empty() and DirAccess.dir_exists_absolute(approved): isolated = approved
		elif not archive_data.is_empty() and DirAccess.dir_exists_absolute(archive_data): isolated = archive_data
		root = isolated
		# 读取模式或加载规则之前，固定副本必须通过完整树和逐文件校验。
		if not WorkerContent.matches_listing(_directory, isolated, session.room_files) or not WorkerContent.validate_fixed(RoomDataValidator.new(), session, isolated, session.room_files, config.settings, true):
			_fail("恢复固定数据副本缺失或校验失败", stage)
			return
	_room_id = config.id
	_supervisor_timeout_msec = int(config.supervisor_timeout_seconds * 1000.0)
	var prepared:Dictionary = WorkerContent.prepare_and_load(self, config, root, isolated, has_recovery_state, arguments, stage)
	if not prepared.get("ok", false): return
	stage = prepared.stage
	var modes:Dictionary = prepared.modes
	var mode:Dictionary = prepared.mode
	var entries:Array = prepared.entries
	var base:Array = prepared.base
	var plan:Dictionary = prepared.plan
	var shared_cache:bool = prepared.shared_cache
	var masters:Array = prepared.masters
	var servants:Array = prepared.servants
	session.recovery_state_path = ""
	stage = _startup_next(stage, "host")
	if session.host(int(config.port), "服务端", config.settings, "127.0.0.1") != OK:
		_fail(session.error, stage)
		return
	stage = _startup_next(stage, "recovery_binding")
	session.dedicated = true
	session._identity_binding_required = identity_required
	var recovered_state:bool = has_recovery_state and session.load_recovery_state(recovery_state_path)
	if has_recovery_state and not recovered_state:
		_fail("房间恢复文件无效，拒绝覆盖既有状态", stage)
		return
	if recovered_state and (session.room_files != plan.files or FileAccess.get_sha256(recovery_state_path) != recovery_digest):
		_fail("恢复文件在启动校验期间变化，拒绝发布", stage)
		return
	if not recovered_state: session.recovery_state_path = recovery_state_path
	session.dedicated = true
	session.selection_modes = modes.modes.duplicate(true)
	if not recovered_state:
		session.room.members.erase(1)
		session.room.owner = 0
	stage = _startup_next(stage, "selection_configuration")
	if not WorkerContent.register_modes(session, isolated):
		_fail(session.error, stage)
		return
	session.configure_selection(mode, masters, servants)
	stage = WorkerContent.publish_and_install(self, plan, isolated, shared_cache, has_recovery_state, stage)
	if stage.is_empty(): return
	session.require_room_data = true
	stage = _startup_next(stage, "startup_pin_release")
	_release_startup_pins()
	stage = _startup_next(stage, "identity_bridge")
	if _authority_host_mode in ["lan","p2p"]:
		_lan_identity_bridge = preload("res://server/scripts/lan_worker_identity_bridge.gd").new()
		if not _lan_identity_bridge.configure(_control,session):
			_fail("LAN 认证连接观察通道不可用", stage)
			return
	session._rules_revision = session.data_revision
	# config.directory 是启动时已校验的本机房间目录，不由批准网络请求提供。
	stage = _startup_next(stage, "data_approval")
	_data_approval.configure(session, root, entries, base, config.directory.path_join("preflight"))
	stage = _startup_next(stage, "transaction_audit")
	# 事务审计只在内存（D90.19-25）：不再写 transactions.<实例>.log；本阶段只保留阶段名供启动观察。
	stage = _startup_next(stage, "ready_publication")
	var report := FileAccess.open(config.directory.path_join("ready.json.tmp"), FileAccess.WRITE)
	if report == null:
		_fail("无法写出房间就绪报告", stage)
		return
	report.store_string(JSON.stringify({"ok": true, "id": config.id, "room_id":config.id, "pid": OS.get_process_id(), "port": int(config.port), "instance":_control.instance_id, "instance_id":_control.instance_id, "authority_host_mode":_authority_host_mode, "capabilities":_capabilities()}))
	report.flush()
	var report_error:Error = report.get_error()
	report.close()
	if report_error != OK or DirAccess.rename_absolute(config.directory.path_join("ready.json.tmp"), config.directory.path_join("ready.json")) != OK:
		_fail("无法发布房间就绪报告", stage)
		return
	_startup_result(stage, 0)
	BugFeedback.bind_worker(session,config.directory,_control.instance_id)
	_publish_room_summary(true)
	print("SERVER_ROOM_READY ", config.id)
	_supervisor_seen_msec = Time.get_ticks_msec()

func _publish_lan_restore_refusal() -> void: WorkerRecovery.publish_lan_restore_refusal(self)
func _close_after_supervisor_loss() -> void: WorkerRecovery.close_after_supervisor_loss(self)
func _authenticated_recovery_ready() -> bool: return WorkerRecovery.authenticated_recovery_ready(self)
func _try_restore_match() -> void: await WorkerRecovery.try_restore_match(self)
func _prepare_recovery_snapshot() -> String: return WorkerRecovery.prepare_recovery_snapshot(self)
func _prepare_manual_restore_snapshot(source:String, archive_id:String) -> String: return WorkerRecovery.prepare_manual_restore_snapshot(self, source, archive_id)
func _restore_manual_match(snapshot:String) -> bool: return await WorkerRecovery.restore_manual_match(self, snapshot)
func _copy_recovery_archive(source:String, destination:String) -> bool: return WorkerRecovery.copy_recovery_archive(self, source, destination)

func _load_process_content(data_root: String, cache_path: String) -> void:
	# 固定副本是该房间进程的运行环境；失败关闭或退出也不恢复旧根。
	var stage:String = _startup_begin("content_environment")
	preload("res://scripts/system/global/content_environment.gd").install(data_root, cache_path)
	stage = _startup_next(stage, "rules_reload")
	LoadGame.reload_game()
	_startup_result(stage, 0)

## 仅已有engine日志：1进入、0真实调用/门禁完成、-1既有拒绝出口。
## stage只由启动代码中的固定字面量给出；不输出参数、耗时或错误载荷。
## void调用的0只表示返回，不替代后续校验，也不授权READY。
func _startup_begin(stage:String) -> String:
	_startup_result(stage, 1)
	return stage

func _startup_next(stage:String, next_stage:String) -> String:
	_startup_result(stage, 0)
	return _startup_begin(next_stage)

func _startup_result(stage:String, result:int) -> void:
	print("SERVER_ROOM_STARTUP stage=", stage, " result=", result)

func _process(delta: float) -> void:
	var now:int = Time.get_ticks_msec()
	if not _directory.is_empty() and _supervisor_seen_msec > 0:
		if now - _supervisor_poll_msec >= 100:
			_supervisor_poll_msec = now
			var path := _directory.path_join("supervisor.json")
			var parser := JSON.new()
			var pulse = null
			if FileAccess.file_exists(path) and parser.parse(FileAccess.get_file_as_string(path)) == OK: pulse = parser.data
			if pulse is Dictionary and pulse.get("id") == _room_id and pulse.get("pid") == OS.get_process_id() and pulse.get("instance_id") == _control.instance_id and _valid_integer(pulse.get("version"), 0, 9007199254740991) and pulse.version > _supervisor_version:
				_supervisor_version = int(pulse.version)
				_supervisor_seen_msec = now
				if not ConsoleChannel.saved_close_receipt(_supervisor_loss_result):
					_supervisor_close_attempted = false
					_supervisor_loss_result.clear()
					_supervisor_loss_published = false
		if now - _supervisor_seen_msec > _supervisor_timeout_msec or ConsoleChannel.saved_close_receipt(_supervisor_loss_result):
			_close_after_supervisor_loss()
			# 保存拒绝/发布未知时仍收管理请求，但不继续推进失去监督的对局。
			_control.poll()
			return
	if session.transport.is_connected_to_host():
		session.poll(delta)
		if session.room.phase != "dissolved": _data_approval.poll()
	if now - _summary_publish_msec >= 1000:
		_summary_publish_msec = now
		_publish_room_summary(false)
	if _authority_host_mode == "dedicated" and not _control.empty_policy.config.is_empty():
		_control.observe_empty(now)
		if now - _idle_publish_msec >= 1000:
			_idle_publish_msec = now
			RoomManager.write_configuration(_directory.path_join("idle.json"),_control.idle_state(now))
	if now - _control_poll_msec >= 50:
		_control_poll_msec = now
		_control.poll()
		if _lan_identity_bridge != null: _lan_identity_bridge.poll()
	preload("res://server/scripts/lobby_room_dissolution.gd").poll_worker(self, now)
	if not _recovery_attempted and session.room.phase == "restoring" and not session.match_authority.started:
		_try_restore_match()

func _release_startup_pins() -> void:
	for key in _startup_pins: session.blobs.cache.unpin(key)
	_startup_pins.clear()

var _dissolution_deadline: int = 0

func _publish_room_summary(force:bool = false) -> void:
	if _directory.is_empty() or session == null or session.room == null:
		return
	var owner_id:int = int(session.room.owner)
	var owner_name := ""
	if owner_id > 0 and session.room.members.has(owner_id) and session.room.members[owner_id] is Dictionary:
		owner_name = str(session.room.members[owner_id].get("name", "")).strip_edges().left(32)
	var players := 0
	var spectators := 0
	for m in session.room.members.values():
		if not m is Dictionary:
			continue
		if bool(m.get("spectator", false)):
			spectators += 1
		else:
			players += 1
	var ai_count:int = int(session.room.settings.get("ai_count", 0))
	var capacity:int = int(session.room.settings.get("capacity", 0))
	var summary := {
		"room": _room_id,
		"pid": OS.get_process_id(),
		"instance_id": _control.instance_id,
		"authority_host_mode": _authority_host_mode,
		"owner_name": owner_name,
		"player_count": players + ai_count,
		"capacity": capacity,
		"spectator_count": spectators,
		"password_required": not session.room_password.verifier.is_empty(),
		"phase": str(session.room.phase),
	}
	var sig := JSON.stringify(summary)
	if not force and sig == _summary_signature:
		return
	if RoomManager.write_configuration(_directory.path_join("summary.json"), summary):
		_summary_signature = sig

func _shutdown_after_control() -> void:
	set_process(false)
	get_tree().quit(0)

static func _valid_integer(value:Variant, minimum:int, maximum:int) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and is_finite(float(value)) and floor(float(value)) == value and value >= minimum and value <= maximum

func _capabilities() -> Dictionary:
	# 接口能力不等于当前存在完整检查点，ready 不伪造某次跳过/恢复成功。
	return {"root_transaction_rollback":EffectManager.has_method("runtime_guard_root_effect") and EffectManager.has_method("skip_runtime_guard"),
		"can_rollback_now":EffectManager.can_rollback_runtime_guard(),
		"execution_trace":_script_has_method(preload("res://scripts/system/global/game_log.gd"), "all_func_calls"),
		"root_transaction_audit":_script_has_method(preload("res://scripts/match/match_journal.gd"), "audit_event"),
		"process_restart_is_rollback":false}

static func _script_has_method(script:GDScript, method_name:String) -> bool:
	for method in script.get_script_method_list():
		if method.get("name") == method_name: return true
	return false

func _fail(reason: String, stage:String = "") -> void:
	if not stage.is_empty(): _startup_result(stage, -1)
	push_error(reason)
	_release_startup_pins()
	_data_approval.close()
	session.close()
	get_tree().quit(1)

func _exit_tree() -> void:
	_release_startup_pins()
	if _system_signals != null:
		_system_signals.disable()
		_system_signals = null
	_data_approval.close()
	session.close()
	if not _directory.is_empty():
		# 只移除本实例报告；旧进程晚退出不能删掉新进程的 ready。
		var path:String = _directory.path_join("ready.json")
		var report = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		if report is Dictionary and report.get("pid") == OS.get_process_id() and report.get("instance_id") == _control.instance_id:
			DirAccess.remove_absolute(path)
