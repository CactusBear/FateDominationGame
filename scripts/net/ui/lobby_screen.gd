extends Control

const Session = preload("res://scripts/net/session/lobby_session.gd")
const Forms = preload("res://scripts/net/ui/lobby_screen_forms.gd")
const SelectionFlow = preload("res://scripts/net/ui/lobby_selection_flow.gd")
var session = Session.new()
var _selection_flow: Control
var cache = session.blobs.cache
var _data_sync = preload("res://scripts/net/content/room_data_sync.gd").new()
var _sync_revision: int = 0
var _synced_revision: int = 0
var room_data_directory: String = ""
var _local_data_root: String = ""
var modes: Array = []
var _local_modes:Array = []
var _ready_state := false
var _owner := false
var _selected_member: int = 0
var _entering_match: bool = false
var _session_transferred: bool = false
var _p2p = preload("res://scripts/net/p2p/p2p_invite.gd").new()
var _signal = preload("res://scripts/net/p2p/p2p_signal_client.gd").new()
var _service_picker = preload("res://scripts/net/ui/room_service_picker.gd").new()
var _invite_target: int = 0
var _shown_guard_config: Dictionary = {}
var _shown_simulation_config:Dictionary = {}
var _selected_archive:String = ""
var _auto_sync_revision:int = -1
var _server_archives
var identity_key_path:String = "user://net_identity/private.pem"
var identity_profile_path:String = "user://net_identity/profile.json"
var _saved_identity_profile:Dictionary = {}
@onready var content: VBoxContainer = $Margin/Content
@onready var status: Label = %Status
@onready var mode: OptionButton = %Settings/Mode
@onready var ai: SpinBox = %Settings/AI

var _leaving := false
var _quit_after_leave := false
var _return_to_menu_after_leave := false
var _previous_auto_quit := true

func _notification(what:int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_node_ready() and not _session_transferred:
		_quit_after_leave = true
		_leave()

func _ready() -> void:
	_previous_auto_quit = get_tree().auto_accept_quit
	get_tree().auto_accept_quit = false
	session.lobby_dissolved.connect(func():
		_service_picker.reset_room()
		_reset_data_sync()
		status.text = "房主已解散房间，你已返回联机大厅"
	)
	Forms.load_identity_preferences(self)
	%Identity/Username.focus_exited.connect(_remember_username)
	%Identity/Username.text_changed.connect(_username_changed)
	%ServerAdmin/Send.pressed.connect(func(): session.request("server_admin_command",{"command":%ServerAdmin/Command.text}))
	session.server_admin_result_received.connect(func(response:Dictionary): status.text = JSON.stringify(response))
	%Identity/Apply.pressed.connect(func():
		if _prepare_identity(): status.text = "正在登记身份资料" if session.transport.is_connected_to_host() else "身份资料已准备，连接服务端后登记"
	)
	%RoomPassword/Apply.pressed.connect(func():
		session.request("room_password",{"password":%RoomPassword/Input.text})
	)
	_signal.room_created.connect(_on_signal_created)
	_signal.rejected.connect(_on_rejected)
	session.changed.connect(_refresh)
	_server_archives = preload("res://scripts/net/ui/server_archive_picker.gd").new()
	add_child(_server_archives)
	_server_archives.configure(self,session,$RestoreSeatPanel)
	session.rejected.connect(_on_rejected)
	session.inheritance_ticket_received.connect(_on_inheritance_ticket_received)
	%InheritIdentity.pressed.connect(_show_identity_inheritance)
	session.server_notice_received.connect(func(text:String): status.text = "服务器通知：" + text)
	%Connection/Host.pressed.connect(_host)
	%Connection/Join.pressed.connect(_join)
	%Reconnect.pressed.connect(_reconnect)
	%Ready.pressed.connect(_ready_clicked)
	%Leave.pressed.connect(_leave)
	%BackToMainMenu.pressed.connect(_back_to_main_menu)
	%ClearCache.pressed.connect(_clear_cache)
	%Sync.pressed.connect(_sync_data)
	%Data.pressed.connect(_show_room_data)
	%Archives/Restore.pressed.connect(func():
		if session.authority_host == null:
			_server_archives.open_list()
			return
		var directory:String = session.authority_host.recent_archive_directory()
		$ArchivePicker.current_dir = directory if not directory.is_empty() else ProjectSettings.globalize_path(session.archive_root)
		$ArchivePicker.popup_centered_clamped(Vector2i(1100,760),0.85)
	)
	$ArchivePicker.file_selected.connect(func(path:String):
		if path.get_extension() != "fatesave":
			status.text = "请选择 .fatesave 存档文件"
			return
		_selected_archive = path
		_prepare_archive_restore()
	)
	$RestoreSeatPanel.restore_selected.connect(_restore_archive)
	$RoomDataPanel.applied.connect(func(directory):
		room_data_directory = directory
		_refresh()
	)
	$RoomDataPanel.check_finished.connect(_refresh)
	%Start.pressed.connect(_request_broadcast_match.bind("start"))
	%BeginMatch.pressed.connect(_request_broadcast_match.bind("begin_match"))
	%Selection/Choose.pressed.connect(_choose_master)
	_selection_flow = SelectionFlow.new()
	add_child(_selection_flow)
	_selection_flow.choose_master_requested.connect(func(seat: int, master_name: String): session.request("choose_master", {"seat": seat, "name": master_name}))
	_selection_flow.summon_ready_requested.connect(func(): session.request("summon_ready", {}))
	_selection_flow.roll_dice_requested.connect(func(seat: int): session.request("roll_dice", {"seat": seat}))
	_selection_flow.begin_match_requested.connect(_request_broadcast_match.bind("begin_match"))
	%OpenVisualSelection.pressed.connect(_selection_flow.reopen)
	%Members.item_selected.connect(_select_member)
	%Transfer.pressed.connect(func(): session.request("transfer", {"target": _selected_member}))
	%Kick.pressed.connect(func(): session.request("kick", {"target": _selected_member}))
	mode.item_selected.connect(_mode_changed)
	ai.value_changed.connect(_ai_changed)
	%Guard/Fields/Apply.pressed.connect(_apply_guard_config)
	%Simulation/Apply.pressed.connect(_apply_simulation_config)
	%Protocol/NetworkMode.item_selected.connect(_network_mode_changed)
	%Advanced.toggled.connect(func(_enabled:bool): _refresh_advanced())
	%P2P/Buttons/Invite.pressed.connect(_new_invite)
	%P2P/Buttons/Apply.pressed.connect(_apply_answer)
	%P2P/Buttons/Copy.pressed.connect(func():
		if not %P2P/Output.text.is_empty():
			DisplayServer.clipboard_set(%P2P/Output.text)
	)
	var file := FileAccess.open(LoadHelper.get_data_dir().path_join("selection_modes.json"), FileAccess.READ)
	if file == null:
		status.text = "无法读取选人模式"
		return
	var declared = JSON.parse_string(file.get_as_text())
	if not declared is Dictionary or not declared.get("modes") is Array:
		status.text = "选人模式数据无效"
		return
	modes = declared.modes
	_local_modes = modes.duplicate(true)
	for item in modes:
		mode.add_item(str(item.get("name", "")))
	_mode_changed(0)
	add_child(_service_picker)
	_service_picker.setup(%P2P/Signaling/Server,%P2P/Signaling/Room)
	_service_picker.connection_approved.connect(func(joining:bool):
		if %Protocol/NetworkMode.selected!=3:return
		if joining: _join()
		else: _host()
	)
	_service_picker.renew_requested.connect(func():
		if _signal.renew_code()!=OK:status.text="无法更换房间码，联机服务未连接"
	)
	_signal.code_expired.connect(func():
		_service_picker.expired();status.text="邀请已过期，可以更换房间码。已连接的玩家不受影响。"
	)
	%Protocol/NetworkMode.select(3)
	_network_mode_changed(3)
	if not session.view.is_empty():
		_refresh()

func _process(delta: float) -> void:
	session.poll(delta)
	$IdentityInheritancePanel.refresh_context()
	$RestoreSeatPanel.refresh_context()
	%InheritIdentity.disabled = not $IdentityInheritancePanel.can_manage(session, _selected_member)
	_refresh_reconnect()
	if session.connection_driver != _p2p:
		_p2p.poll()
	if _invite_target != 0 and %P2P/Output.text.is_empty():
		var code: String = _p2p.export_code(_invite_target)
		if not code.is_empty():
			%P2P/Output.text = code
		elif not _p2p.error.is_empty():
			status.text = _p2p.error
	if not session._host and session.view.get("phase") == "restoring" and not session.room_files.is_empty() and session.data_revision > 0 and _auto_sync_revision != session.data_revision and not _data_sync.running:
		_auto_sync_revision = session.data_revision
		_sync_data()
	if _data_sync.running:
		_data_sync.poll()
		status.text = "正在同步房间数据：%d / %d" % [_data_sync.completed_files, session.room_files.size()]
		if not _data_sync.running:
			if _data_sync.complete and _sync_revision == session.data_revision and session.install_room_assets(room_data_directory):
				_synced_revision = _sync_revision
				session.request("data_ack", {"revision": _sync_revision})
				status.text = "房间数据同步完成"
			else:
				if _data_sync.error.is_empty():
					_data_sync.error = session.error if not session.error.is_empty() else "内容安装未完成或房间版本已改变，请重新下载"
				status.text = _data_sync.error
			_refresh()
	_refresh_signal_status()
	var background:String = $RoomDataPanel.background_status()
	if not background.is_empty() and not $RoomDataPanel.visible: status.text = background
	if not session.lan_restore_result.is_empty(): status.text = session.lan_restore_result

func _sync_data() -> void:
	# 当前点击不影响后台内容检查任务。
	if session._host or session.data_revision <= 0 or _data_sync.running or _synced_revision == session.data_revision:
		return
	_sync_revision = session.data_revision
	room_data_directory = "user://rooms/%s/data" % str(Time.get_ticks_usec())
	_data_sync.local_roots = [LoadHelper.get_data_dir()]
	if not _data_sync.begin(session, session.room_files, room_data_directory):
		status.text = _data_sync.error
	_refresh()

func _capacity() -> int:
	if not session.view.is_empty(): return int(session.view.get("settings", {}).get("capacity", 0))
	if mode.selected < 0 or mode.selected >= modes.size():
		return 0
	var declared: Dictionary = modes[mode.selected]
	var rules = load(str(declared.script)).new()
	return rules.capacity(GameStart.get_masters_can_use(), GameStart.get_servants_can_use(), declared)

func _network_mode_changed(index: int) -> void:
	var server := index == 1
	var p2p := index in [2, 3]
	var signaling := index == 3
	%Protocol/RoomName.visible = server
	%Protocol/RoomID.visible = server
	%Settings/BindLabel.visible = not server and not p2p
	%Settings/BindAddress.visible = not server and not p2p
	%Connection/Address.visible = not p2p
	%Connection/Port.visible = not p2p
	%P2P.visible = p2p
	%P2P/Signaling.visible = signaling
	%P2P/Output.visible = not signaling
	%P2P/Input.visible = not signaling
	%P2P/Buttons.visible = not signaling
	%P2P/Help.text = "粘贴朋友的邀请即可加入；使用同一联机服务时也可输入短房间码。" if signaling else "房主发送邀请内容，对方加入后发回回复，房主点击接收回复。每位玩家需要单独邀请。"
	%Connection/Host.text = "创建直连房间" if p2p else ("创建服务器房间" if server else "创建局域网房间")
	_refresh_advanced()

func _refresh_advanced() -> void:
	var expanded:bool = %Advanced.button_pressed
	%Protocol/NetworkMode.set_item_disabled(2,not expanded and %Protocol/NetworkMode.selected!=2)
	%Guard.visible = expanded
	%Simulation.visible = expanded
	%P2P/STUN.visible = expanded
	var lan:bool = %Protocol/NetworkMode.selected == 0
	%Settings/BindLabel.visible = expanded and lan
	%Settings/BindAddress.visible = expanded and lan
	%ServerAdmin.visible = expanded and session.identity_authenticated and session.identity_is_admin

func _on_rejected(reason: String) -> void:
	status.text = reason
	$IdentityInheritancePanel.request_failed()

func _reconnect() -> void:
	var result:Error = session.reconnect_after_worker_crash()
	if result != OK: session.error = "无法重新连接：" + error_string(result)
	_refresh_reconnect()

func _on_inheritance_ticket_received(_member:int) -> void:
	if session.transport.is_connected_to_host() or session.transport.is_connecting():
		status.text = "身份继承已授权，正在切换连接"
		session.transport.close()
	call_deferred("_activate_inheritance_ticket")

func _activate_inheritance_ticket() -> void:
	if not session.activate_inheritance_ticket():
		status.text = "身份继承凭据尚未可以安全启用"
		return
	var result:Error = session.reconnect()
	if result != OK:
		session.error = "身份继承重连失败：" + error_string(result)
		status.text = session.error
		return
	status.text = "正在恢复原有房间席位"
	_refresh_reconnect()

func _refresh_reconnect() -> void:
	var lost:bool = session.resume_connection_lost()
	%Reconnect.visible = lost and session.reconnect_available()
	%Reconnect.disabled = not session.can_reconnect()
	if not lost: return
	if not session.lan_restore_result.is_empty():
		status.text = session.lan_restore_result
	else:
		status.text = "正在重新连接" if session.is_reconnecting() or session.transport.is_connecting() else "与房主连接中断"
		if not session.error.is_empty(): status.text += "\n" + session.error
	for action in ["Data","Sync","Start","Ready","Transfer","Kick","BeginMatch"]:
		get_node("%"+action).disabled = true
	%Selection/Choose.disabled = true

func _on_signal_created(code: String) -> void:
	_service_picker.created(code,_signal.service_url())
	status.text = "房间已创建，可以复制邀请给朋友"

func _refresh_signal_status() -> void:
	# 回环权威席位不等于联机注册；最后覆盖普通大厅刷新，保留首个失败。
	if %Protocol/NetworkMode.selected != 3 or session.connection_driver != _signal:
		return
	if session.identity_authenticated and not session.view.get("members",[]).is_empty() and not _signal.room_code.is_empty(): _service_picker.remember(_signal.service_url())
	if not _signal.error.is_empty():
		status.text = "联机连接失败：" + _signal.error
	elif _signal.room_code.is_empty():
		var diagnostic: Dictionary = _signal.diagnostics()
		status.text = "正在等待联机建房回执" if diagnostic.request_sent else "正在连接联机服务，尚未取得房间码"

func _ice_configuration() -> Dictionary:
	var servers: Array = []
	for value in %P2P/STUN.text.split(",", false):
		var address: String = value.strip_edges()
		if not address.is_empty():
			servers.append({"urls": address})
	return {"iceServers": servers}

func _new_invite() -> void:
	if session.authority_host == null or session.connection_driver != _p2p:
		return
	if not _p2p.configure_timeout(_signal.handshake_seconds):
		status.text = _p2p.error
		return
	_invite_target = _p2p.offer()
	%P2P/Output.text = ""
	status.text = "正在收集直连地址" if _invite_target > 1 else "无法创建邀请码"

func _apply_answer() -> void:
	if session.authority_host == null or session.connection_driver != _p2p:
		return
	status.text = "正在建立 P2P 直连" if _p2p.accept_answer(%P2P/Input.text.strip_edges()) else "应答码无效、已使用或不属于此房间"

func _initialize_local_owner() -> void:
	_local_data_root = LoadHelper.get_data_dir()
	# worker 自行配置选人并发布过滤快照；UI 不再执行或发布权威状态。
	_owner = true

func _mode_changed(_index: int) -> void:
	ai.max_value = maxi(0, _capacity() - 1)

func _read_guard_config() -> Dictionary:
	return Forms.read_guard_config(self)

func _apply_guard_config() -> void:
	var result := _read_guard_config()
	if not result.ok:
		status.text = result.error
		return
	session.request("settings", {"changes":{"runtime_guard":result.config}})

func _read_simulation_config() -> Dictionary:
	return Forms.read_simulation_config(self)

func _apply_simulation_config() -> void:
	var result:Dictionary = _read_simulation_config()
	if not result.ok:
		status.text = result.error
		return
	session.request("settings", {"changes":result.config})

func _refresh_guard_config(view:Dictionary) -> void:
	Forms.refresh_guard_config(self, view)

static func username_error(value:String) -> String:
	return Forms.username_error(value)

func _prepare_identity() -> bool:
	return Forms.prepare_identity(self)

func _remember_username() -> void:
	Forms.remember_username(self)

func _username_changed(value:String) -> void:
	Forms.username_changed(self, value)

func _validate_username() -> bool:
	return Forms.validate_username(self)

func _host() -> void:
	if %Protocol/NetworkMode.selected == 3 and not _service_picker.prepare(false):
		status.text = "请确认联机服务；公网地址必须使用 wss://"
		return
	if not _validate_username(): return
	if not _prepare_identity(): return
	var budget := _read_guard_config()
	if not budget.ok:
		status.text = budget.error
		return
	var simulation:Dictionary = _read_simulation_config()
	if not simulation.ok:
		status.text = simulation.error
		return
	_reset_data_sync()
	var capacity := _capacity()
	if capacity <= 0:
		status.text = "当前数据无法创建房间"
		return
	var settings := {"capacity": capacity, "minimum": 1, "selection_mode": str(modes[mode.selected].id), "ai_count": int(ai.value), "spectator_limit": capacity}
	settings["runtime_guard"] = budget.config
	settings.merge(simulation.config)
	# 此组合根固定移交正式 v2，拥有真实播报确认消费者。
	# 本机部署必须先于 LAN/P2P（包括联机）主机创建；不替远端服务器声明。
	if %Protocol/NetworkMode.selected != 1 and not session.configure_deployment_broadcast_confirmation(true):
		status.text = "部署播报确认能力配置失败，未创建房间；请检查会话状态"
		return
	if %Protocol/NetworkMode.selected == 3:
		var result: Error = _signal.host(_service_picker.active_url, session, %Connection/Name.text, settings, _ice_configuration())
		if result == OK:
			_initialize_local_owner()
			status.text = "正在连接联机服务"
			_refresh()
		else:
			status.text = "联机创建失败：" + error_string(result)
		return
	if %Protocol/NetworkMode.selected == 2:
		session.close()
		_p2p.close()
		var p2p_result: Error = _p2p.link.open(1, _ice_configuration())
		if p2p_result == OK:
			p2p_result = session.host_authority_peer(_p2p.link.peer, %Connection/Name.text, settings)
		if p2p_result != OK:
			status.text = "P2P 创建失败：" + error_string(p2p_result)
			return
		session.connection_driver = _p2p
		_initialize_local_owner()
		_new_invite()
		_refresh()
		return
	if %Protocol/NetworkMode.selected == 1:
		var server_result: Error = session.join_server(%Connection/Address.text, int(%Connection/Port.value), %Connection/Name.text, "", %Protocol/RoomName.text, settings)
		status.text = "正在服务端创建房间" if server_result == OK else "服务端连接失败：" + error_string(server_result)
		return
	var result: Error = session.host_authority(int(%Connection/Port.value), %Connection/Name.text, settings, %Settings/BindAddress.text)
	_owner = result == OK
	if _owner:
		_initialize_local_owner()
	status.text = "房间已创建" if result == OK else "无法监听端口：" + error_string(result)
	_refresh()

func _show_room_data() -> void:
	if session.view.get("phase") != "lobby" or (session._host and not _owner):
		return
	if not $RoomDataPanel._preparing and not $RoomDataPanel._validation.running and not $RoomDataPanel._server_pending and not $RoomDataPanel._awaiting_risk_confirmation:
		$RoomDataPanel.configure(session, _local_data_root if session._host else LoadHelper.get_data_dir(), modes[mode.selected])
	$RoomDataPanel.popup_centered()

func _prepare_archive_restore() -> void:
	if _selected_archive.is_empty(): return
	var source:String = _selected_archive
	_selected_archive = ""
	var reason:String = $RestoreSeatPanel.open_archive(session, source)
	if not reason.is_empty(): status.text = reason

## 正式 UI 明确具备播报消费能力；声明失败不发送开局请求。
func _declare_broadcast_ui() -> bool:
	if session.declare_broadcast_confirmation(true): return true
	status.text = "播报确认能力声明失败，未请求开局或恢复；请检查会话状态"
	return false

func _request_broadcast_match(kind: String) -> void:
	if not _declare_broadcast_ui(): return
	var sent: Error = session.request(kind, {})
	if sent != OK: status.text = "开局请求发送失败：" + error_string(sent)

func _restore_archive(source:String, selected:Dictionary) -> void:
	await _server_archives.submit_selected(source,selected)

func _join() -> void:
	var network_mode:int = %Protocol/NetworkMode.selected
	if (network_mode == 1 and %Protocol/RoomID.text.strip_edges().is_empty()) or (network_mode == 3 and %P2P/Signaling/Room.text.strip_edges().is_empty()):
		status.text = "请输入房间码"
		return
	if network_mode == 3 and not _service_picker.prepare(true):
		status.text = "请确认邀请地址；公网地址必须使用 wss://"
		return
	if not _validate_username(): return
	if not _prepare_identity(): return
	session.join_password = %RoomPassword/Input.text
	_reset_data_sync()
	_owner = false
	if %Protocol/NetworkMode.selected == 3:
		var result: Error = _signal.join(_service_picker.active_url, _service_picker.wire_code(%P2P/Signaling/Room.text), session, %Connection/Name.text, %Connection/Spectator.button_pressed, _ice_configuration())
		status.text = "正在自动建立 P2P 直连" if result == OK else "联机加入失败：" + error_string(result)
		return
	if %Protocol/NetworkMode.selected == 2:
		session.close()
		_p2p.close()
		if not _p2p.configure_timeout(_signal.handshake_seconds):
			status.text = _p2p.error
			return
		if not _p2p.accept_offer(%P2P/Input.text.strip_edges(), _ice_configuration()):
			status.text = "邀请码或 STUN 配置无效"
			return
		var p2p_result: Error = session.join_peer(_p2p.link.peer, %Connection/Name.text, %Connection/Spectator.button_pressed)
		if p2p_result != OK:
			status.text = "P2P 加入失败：" + error_string(p2p_result)
			return
		session.connection_driver = _p2p
		_invite_target = 1
		%P2P/Output.text = ""
		status.text = "正在生成应答码，生成后请发回房主"
		return
	var result: Error
	if %Protocol/NetworkMode.selected == 1:
		var id: String = %Protocol/RoomID.text.strip_edges()
		if id.is_empty():
			status.text = "请输入房间码"
			return
		result = session.join_server(%Connection/Address.text, int(%Connection/Port.value), %Connection/Name.text, id, "", {}, %Connection/Spectator.button_pressed)
	else:
		result = session.join(%Connection/Address.text, int(%Connection/Port.value), %Connection/Name.text, %Connection/Spectator.button_pressed)
	status.text = "正在连接" if result == OK else "连接失败：" + error_string(result)

func _ready_clicked() -> void:
	if not _ready_state and not _local_content_ready():
		status.text = _start_block_reason()
		return
	_ready_state = not _ready_state
	session.request("ready", {"ready": _ready_state})

func _local_content_ready() -> bool:
	for member in session.view.get("members", []):
		if member.id == session.peer_id(): return member.get("data_synced", false)
	return false

func _start_block_reason() -> String:
	var view:Dictionary = session.view
	if view.is_empty(): return "请先创建或加入房间"
	if session.data_revision <= 0: return "房主需先打开本局内容，检查并采用所选内容"
	if _data_sync.running: return "正在自动准备本局内容，完成后才能准备" if _owner else "正在下载本局内容，完成后才能准备"
	if _sync_revision == session.data_revision and not _data_sync.error.is_empty():
		return ("本局内容自动准备失败：" if _owner else "本局内容下载失败：") + _data_sync.error + ("\n修正问题后点击重试准备本局内容" if _owner else "\n修正问题后可重新点击下载，未完成前不能准备")
	if not _local_content_ready(): return "正在自动准备本局内容，完成后才能准备" if _owner else "请先点击下载本局内容，完成后才能准备"
	var missing:PackedStringArray = []
	for member in view.get("members", []):
		if member.spectator: continue
		if not member.connected: missing.append(member.name + "已掉线")
		elif not member.get("data_synced", false): missing.append(member.name + "未下载本局内容")
		elif not member.ready: missing.append(member.name + "未准备")
	if not missing.is_empty(): return "暂不能开始选人：" + "、".join(missing)
	if not view.get("can_start", false): return "暂不能开始选人，请检查房间人数与内容检查状态"
	return "全员已准备，房主可以开始选人"

func _ai_changed(value: float) -> void:
	if _owner:
		session.request("settings", {"changes": {"ai_count": int(value)}})

func _refresh() -> void:
	_refresh_advanced()
	Forms.persist_authenticated_identity(self)
	var server_lines:PackedStringArray = []
	for key in ["server_name","motd"]:
		var text:String = session.server_info.get(key, "")
		if not text.is_empty(): server_lines.append(text)
	%ServerInfo.text = "\n".join(server_lines)
	%ServerInfo.tooltip_text = %ServerInfo.text
	%ServerInfo.visible = not server_lines.is_empty()
	var p2p_host: bool = session.authority_host != null and session.connection_driver == _p2p
	%P2P/Buttons/Invite.disabled = not p2p_host
	%P2P/Buttons/Apply.disabled = not p2p_host
	if _data_sync.running and _sync_revision != session.data_revision:
		_data_sync.cancel()
	%Sync.disabled = session.view.is_empty() or session._host or session.data_revision <= 0 or _data_sync.running or _synced_revision == session.data_revision
	var members: ItemList = %Members
	members.clear()
	var view: Dictionary = session.view
	var authority_mode:String = str(view.get("authority_host_mode", ""))
	var is_dedicated_authority:bool = authority_mode == "dedicated"
	var displayed:Array = session.server_data.get("modes", []) if is_dedicated_authority else _local_modes
	if not displayed.is_empty() and modes != displayed:
		modes = displayed.duplicate(true)
		mode.clear()
		for declaration in modes: mode.add_item(declaration.name)
	if not view.is_empty():
		for index in range(modes.size()):
			if modes[index].id == view.get("settings", {}).get("selection_mode"): mode.select(index)
		ai.max_value = maxi(0, _capacity() - 1)
	if is_dedicated_authority and %Protocol/NetworkMode.selected != 1:
		%Protocol/NetworkMode.select(1)
		_network_mode_changed(1)
	_owner = not view.is_empty() and view.get("owner") == session.peer_id()
	%Sync.visible = not _owner or not _data_sync.error.is_empty()
	%Sync.text = "重试准备本局内容" if _owner else "下载本局内容"
	if _owner and not session._host and view.get("phase") == "lobby" and session.data_revision > 0 and not session.room_files.is_empty() and _synced_revision != session.data_revision and not _data_sync.running:
		if _sync_revision != session.data_revision or _data_sync.error.is_empty():
			call_deferred("_sync_data")
	%RoomPassword/Apply.disabled = not _owner or view.get("phase") != "lobby"
	%RoomPassword/State.text = "已设置密码" if view.get("password_required",false) else "无密码"
	%Archives.visible = view.is_empty() or (_owner and view.get("phase") == "lobby")
	%Archives/Restore.disabled = not $RestoreSeatPanel.can_restore(session) or $RoomDataPanel._preparing or $RoomDataPanel._validation.running or _data_sync.running
	%Archives/Path.tooltip_text = ProjectSettings.globalize_path(session.archive_root)
	if not session.server_room_id.is_empty():
		%Protocol/RoomID.text = session.server_room_code
	%Data.disabled = view.get("phase") != "lobby" or (session._host and not _owner)
	%Data.text = "本局内容" if session._host or (is_dedicated_authority and _owner) else "分享我的内容"
	var local_can_ready := false
	for member in view.get("members", []):
		var state := "已准备" if member.ready else "未准备"
		if not member.spectator and not member.get("data_synced", false): state = "未下载本局内容"
		if not member.connected:
			state = "已掉线"
		var role: String = "观战" if member.spectator else "玩家"
		if member.id == view.owner:
			role = "房主"
		members.add_item("%s  %s  %s" % [member.name, role, state])
		members.set_item_metadata(members.item_count - 1, member.id)
		if member.id == _selected_member:
			members.select(members.item_count - 1)
		if member.id == session.peer_id():
			_ready_state = member.ready
			local_can_ready = member.connected and not member.spectator
	var count: int = int(view.get("settings", {}).get("ai_count", 0))
	for i in range(count):
		members.add_item("AI %d" % (i + 1))
		members.set_item_metadata(members.item_count - 1, 0)
	if view.get("phase") == "restoring":
		status.text = "存档已读取，正在准备本局内容。" if not _local_content_ready() else ("请点击准备；所有参战玩家准备后进入对局。" if local_can_ready and not _ready_state else "正在等待参战玩家准备。")
	%Ready.disabled = not local_can_ready or view.get("phase") not in ["lobby", "restoring"] or (not _ready_state and not _local_content_ready())
	%Ready.tooltip_text = _start_block_reason() if not _local_content_ready() else ""
	%Ready.text = "取消准备" if _ready_state else "准备"
	mode.disabled = not view.is_empty()
	ai.editable = view.is_empty() or (_owner and view.get("phase") == "lobby")
	if not view.is_empty():
		ai.set_value_no_signal(count)
	_refresh_guard_config(view)
	%Start.disabled = not _owner or not view.get("can_start", false)
	%Start.tooltip_text = _start_block_reason()
	if view.get("phase") == "lobby":
		status.text = "已连接房间 · 你拥有房间管理权" if _owner else "已连接房间 · 等待房主开始选人"
		if session._host and session.require_room_data and session._rules_revision != session.data_revision:
			status.text = "请打开房间数据，选择条目并校验应用"
		elif session._host and session.require_room_data and session.data_revision == 0:
			status.text = "请打开房间数据，选择条目并校验应用"
	_update_management()
	var selection: Dictionary = session.selection_view
	%Selection.visible = not selection.is_empty()
	var picker: OptionButton = %Selection/Master
	picker.clear()
	for item in selection.get("choices", []):
		picker.add_item(item.label)
		picker.set_item_metadata(picker.item_count - 1, item)
	%Selection/Choose.disabled = picker.item_count == 0
	if selection.get("complete", false):
		status.text = "御主选择完成，从者已抽取。抽取结果不公示。"
	if _data_sync.running:
		status.text = "正在同步房间数据：%d / %d" % [_data_sync.completed_files, session.room_files.size()]
	elif session.data_revision > 0 and not session._host:
		status.text = "房间数据同步完成" if _synced_revision == session.data_revision else "房间数据已更新，请同步后继续"
	if view.get("phase") == "lobby": status.text = _start_block_reason()
	%BeginMatch.disabled = not _owner or not selection.get("complete", false) or view.get("phase") != "selecting" or not view.get("data_ready", true)
	if is_instance_valid(_selection_flow):
		_selection_flow.sync(view, selection, session.self_id, _owner, _entering_match or not view.get("data_ready", true))
	_refresh_reconnect()
	_refresh_signal_status()
	if not session.lan_restore_result.is_empty(): status.text = session.lan_restore_result
	if not _entering_match and _can_enter_match():
		_entering_match = true
		call_deferred("_enter_match")

func _can_enter_match() -> bool:
	return session.match_connection_live() and not session.read_match().is_empty()

func _enter_match() -> void:
	if not is_inside_tree() or not _can_enter_match():
		_entering_match = false
		return
	var tree := get_tree()
	var overlay = preload("res://scripts/selection/visual/battle_loading_overlay.gd").present(tree, "正在进入联机战局", "正在同步房间战局数据…")
	var scene: PackedScene = await overlay.load_scene_threaded("res://assets/scenes/game_scene/battle_board_v2.tscn", "正在加载战板场景…", 0.25, 0.88) if is_instance_valid(overlay) else load("res://assets/scenes/game_scene/battle_board_v2.tscn") as PackedScene
	if not is_inside_tree() or not _can_enter_match():
		if is_instance_valid(overlay): overlay.queue_free()
		_entering_match = false
		return
	if scene == null:
		if is_instance_valid(overlay): overlay.queue_free()
		_entering_match = false
		status.text = "无法加载对局场景"
		return
	if is_instance_valid(overlay):
		overlay.set_status("正在展开战场界面…", 0.94)
		await overlay.ensure_rendered()
	var board = scene.instantiate()
	board.network_session = session
	_session_transferred = true
	set_process(false)
	session.changed.disconnect(_refresh)
	tree.root.add_child(board)
	tree.current_scene = board
	if is_instance_valid(overlay):
		overlay.finish_and_fade(2)
	queue_free()

func _choose_master() -> void:
	var picker: OptionButton = %Selection/Master
	if picker.selected < 0:
		return
	var choice: Dictionary = picker.get_item_metadata(picker.selected)
	session.request("choose_master", {"seat": choice.seat, "name": choice.name})

func _select_member(index: int) -> void:
	_selected_member = int(%Members.get_item_metadata(index))
	_update_management()

func _update_management() -> void:
	var target: Dictionary = {}
	for member in session.view.get("members", []):
		if member.id == _selected_member:
			target = member
	var allowed: bool = _owner and not target.is_empty() and _selected_member != session.view.get("owner", 0)
	%Kick.disabled = not allowed
	%Transfer.disabled = not allowed or not target.get("connected", false) or target.get("spectator", true)
	%InheritIdentity.disabled = not $IdentityInheritancePanel.can_manage(session, _selected_member)
	$IdentityInheritancePanel.refresh_context()

func _show_identity_inheritance() -> void:
	if not $IdentityInheritancePanel.can_manage(session, _selected_member):
		return
	for member in session.view.get("members", []):
		if member.id == _selected_member:
			$IdentityInheritancePanel.open_for(session, _selected_member, str(member.name))
			return

func _back_to_main_menu() -> void:
	if _leaving: return
	_remember_username()
	if session.view.is_empty() and session.authority_host == null and not session.transport.is_connected_to_host():
		session.close()
		_signal.close()
		_p2p.close()
		get_tree().change_scene_to_file(GameStart.MAIN_MENU_SCENE)
		return
	_return_to_menu_after_leave = true
	_leave()

func _leave() -> void:
	if _leaving: return
	_leaving = true
	var departing_host = session.authority_host
	if session.authority_host != null and session.view.get("phase") == "lobby":
		var host = session.authority_host
		var pending:Array = host.notify_lobby_departure()
		var deadline := Time.get_ticks_msec() + 1800
		while Time.get_ticks_msec() < deadline and pending.any(func(peer): return host.gateway.transport._connected_peers.has(peer)):
			await get_tree().process_frame
	_service_picker.reset_room()
	_reset_data_sync()
	session.close()
	_signal.close()
	_p2p.close()
	_invite_target = 0
	%P2P/Output.text = ""
	_owner = false
	_ready_state = false
	status.text = "已离开房间"
	_refresh()
	if (_quit_after_leave or _return_to_menu_after_leave) and departing_host != null:
		var progress:Dictionary = departing_host.close_progress()
		while progress.get("state") in ["processing", "saved", "room_state_saved", "exited"]:
			status.text = "正在关闭房间：" + str(progress.get("reason", "等待权威回执"))
			await get_tree().process_frame
			progress = departing_host.close_progress()
		if not progress.get("released", false):
			_quit_after_leave = false
			_return_to_menu_after_leave = false
			status.text = "房间关闭尚未确认：" + str(progress.get("reason", "状态未知"))
	_leaving = false
	if _quit_after_leave:
		get_tree().quit()
	elif _return_to_menu_after_leave:
		_return_to_menu_after_leave = false
		get_tree().change_scene_to_file(GameStart.MAIN_MENU_SCENE)

func _reset_data_sync() -> void:
	$IdentityInheritancePanel.close_panel()
	$RestoreSeatPanel.close_panel()
	$RoomDataPanel.reset_selection()
	$RoomDataPanel.hide()
	_data_sync.cancel()
	_auto_sync_revision = -1
	_sync_revision = 0
	_synced_revision = 0
	room_data_directory = ""

func _exit_tree() -> void:
	if is_node_ready(): _remember_username()
	get_tree().auto_accept_quit = _previous_auto_quit
	_data_sync.cancel()
	if _signal.room_created.is_connected(_on_signal_created):
		_signal.room_created.disconnect(_on_signal_created)
	if _signal.rejected.is_connected(_on_rejected):
		_signal.rejected.disconnect(_on_rejected)
	if session.rejected.is_connected(_on_rejected):
		session.rejected.disconnect(_on_rejected)
	if not _session_transferred:
		session.close()
		_signal.close()
		_p2p.close()

func _clear_cache() -> void:
	var removed: int = cache.clear_unused()
	var usage: Dictionary = cache.usage()
	status.text = "已清理缓存 %d，保留使用中 %d" % [removed, usage.pinned]
