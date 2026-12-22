extends RefCounted

## LobbyScreen 的联机扩展挂件协调器（避免膨胀历史超标文件 lobby_screen.gd）：
## 1. 挂载 B 方案工作台控制器（LobbyWorkbenchUI）
## 2. 挂载服务器模式公开房间列表浏览器（ServerRoomBrowser）到中央工作区
## 3. 挂载顶层断线重连提示遮罩（DisconnectReconnectOverlay）
## 4. 显示 LAN / P2P / 服务器建房期间的子进程启动等待状态，禁用重复点击建房。
const ServerBrowser = preload("res://scripts/net/ui/server_room_browser.gd")
const ReconnectOverlay = preload("res://scripts/net/ui/disconnect_reconnect_overlay.gd")
const RefreshLogic = preload("res://scripts/net/ui/lobby_screen_refresh.gd")
const WorkbenchUI = preload("res://scripts/net/ui/lobby_workbench_ui.gd")

var browser: VBoxContainer = null
var reconnect_overlay: CanvasLayer = null
var workbench = WorkbenchUI.new()
var _hosting_since_msec: int = 0
var _server_connecting_since_msec: int = 0
var _server_connect_action: String = ""
var _server_connect_target: String = ""
var _refresh_logic = RefreshLogic.new()

const SERVER_CONNECT_TIMEOUT_MSEC := 4500

var _last_synced_mode: int = -1

func refresh(screen) -> void:
	_refresh_logic.refresh(screen)
	workbench.refresh(screen)

func attach(screen) -> void:
	workbench.setup(screen)
	var browser_slot: Control = screen.get_node_or_null("%ServerBrowserSlot") as Control
	var config: Control = browser_slot if browser_slot != null else (screen.get_node_or_null("Margin/Content/Body/ConfigPanel/ConfigScroll/Config") as Control)
	var connection: Control = screen.get_node_or_null("%Connection") as Control
	if config != null and connection != null:
		browser = ServerBrowser.new()
		config.add_child(browser)
		if browser_slot == null:
			config.move_child(browser, connection.get_index() + 1)
		else:
			browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
		browser.configure(
			screen,
			screen.get_node_or_null("%Connection/Address") as LineEdit,
			screen.get_node_or_null("%Connection/Port") as SpinBox,
			screen.get_node_or_null("%Protocol/RoomID") as LineEdit
		)
		browser.join_room_requested.connect(func(code: String):
			var room_box := screen.get_node_or_null("%Protocol/RoomID") as LineEdit
			if room_box != null:
				room_box.text = code
			screen._join()
		)
	reconnect_overlay = ReconnectOverlay.new()
	screen.add_child(reconnect_overlay)
	reconnect_overlay.configure(screen.session, false)
	reconnect_overlay.leave_requested.connect(func(): screen._leave())

func mark_host_starting() -> void:
	_hosting_since_msec = Time.get_ticks_msec()

func mark_server_connecting(action_label: String, host: String, port: int) -> void:
	_server_connecting_since_msec = Time.get_ticks_msec()
	_server_connect_action = action_label
	_server_connect_target = "%s:%d" % [host.strip_edges(), port]

func clear_server_connecting() -> void:
	_server_connecting_since_msec = 0
	_server_connect_action = ""
	_server_connect_target = ""

func start_server_request(screen, room_id: String, room_name: String, settings: Dictionary, spectator: bool) -> void:
	var srv_host: String = screen.get_node("%Connection/Address").text.strip_edges()
	var srv_port: int = int(screen.get_node("%Connection/Port").value)
	if srv_host.is_empty() or srv_port < 1 or srv_port > 65535:
		screen.status.text = "当前未配置有效的服务器地址或端口，请先搜索或填写独立服务端地址"
		return
	var player_name: String = screen.get_node("%Connection/Name").text
	var result: Error = screen.session.join_server(srv_host, srv_port, player_name, room_id, room_name, settings, spectator)
	if result == OK:
		var creating: bool = room_id.is_empty()
		mark_server_connecting("创建服务器房间" if creating else "加入服务器房间", srv_host, srv_port)
		screen.status.text = ("正在连接服务器 %s:%d 创建房间…" if creating else "正在连接服务器 %s:%d 加入房间…") % [srv_host, srv_port]
		screen._refresh()
	else:
		screen.status.text = "服务端连接失败：" + error_string(result)

func poll(screen) -> void:
	var s = screen.session
	var net_mode := screen.get_node_or_null("%Protocol/NetworkMode") as OptionButton
	if net_mode != null and net_mode.selected != _last_synced_mode:
		_last_synced_mode = net_mode.selected
		workbench._sync_nav_mode_ui(screen, _last_synced_mode)
	var in_room: bool = not s.view.is_empty() or s.authority_host != null or s.transport.is_connected_to_host() or s.transport.is_connecting()
	if browser != null and net_mode != null:
		browser.sync_visibility(net_mode.selected == 1, in_room)
	# 服务器模式连接超时检测：ENet 无服务端时会一直处于 STATE_CONNECTING，
	# 超过 4.5 秒主动断开并给出清晰提示，而不是永久卡在「正在服务端创建房间 / 正在连接」。
	if _server_connecting_since_msec > 0:
		if not s.view.is_empty() or s.transport.is_connected_to_host() or not s.error.is_empty() or (net_mode != null and net_mode.selected != 1):
			clear_server_connecting()
		elif not s.transport.is_connecting():
			var target_fail := _server_connect_target
			var act_fail := _server_connect_action
			clear_server_connecting()
			screen.status.text = "%s失败：无法连接到服务器 %s，请确认独立服务端已启动且地址端口正确。" % [act_fail, target_fail]
		elif Time.get_ticks_msec() - _server_connecting_since_msec >= SERVER_CONNECT_TIMEOUT_MSEC:
			var target_to := _server_connect_target
			var act_to := _server_connect_action
			clear_server_connecting()
			s.close()
			screen.status.text = "%s失败：服务器 %s 无响应（可能尚未启动独立服务端或端口未开放）。请先启动服务端，或切换到「局域网直连 / 房间码直连」。" % [act_to, target_to]
			if browser != null and browser.visible:
				browser.request_refresh()
			screen._refresh()
	var host_btn := screen.get_node_or_null("%Host") as Button
	var server_host_btn := screen.get_node_or_null("%ServerHostBtn") as Button
	var server_join_btn := screen.get_node_or_null("%ServerJoinBtn") as Button
	var booting_local_worker: bool = s.authority_host != null and s.view.is_empty() and s.error.is_empty()
	var connecting_server: bool = _server_connecting_since_msec > 0
	if server_host_btn != null:
		server_host_btn.disabled = connecting_server
	if server_join_btn != null:
		server_join_btn.disabled = connecting_server
	if booting_local_worker or connecting_server:
		if booting_local_worker and _hosting_since_msec <= 0:
			_hosting_since_msec = Time.get_ticks_msec()
		if host_btn != null:
			host_btn.disabled = true
		if booting_local_worker and net_mode != null and net_mode.selected == 0:
			var elapsed_sec: int = maxi(1, int((Time.get_ticks_msec() - _hosting_since_msec) / 1000))
			screen.status.text = "正在启动本机局域网权威房间进程（已等待 %ds，首次准备数据约需数秒，请稍候）…" % elapsed_sec
	else:
		_hosting_since_msec = 0
		if host_btn != null and s.view.is_empty():
			host_btn.disabled = false
	workbench.poll(screen)
