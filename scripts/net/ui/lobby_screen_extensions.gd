extends RefCounted

## LobbyScreen 的联机扩展挂件协调器（避免膨胀历史超标文件 lobby_screen.gd）：
## 1. 挂载服务器模式公开房间列表浏览器（ServerRoomBrowser）
## 2. 挂载顶层断线重连提示遮罩（DisconnectReconnectOverlay）
## 3. 显示 LAN / P2P / 服务器建房期间的子进程启动等待状态，禁用重复点击建房。
const ServerBrowser = preload("res://scripts/net/ui/server_room_browser.gd")
const ReconnectOverlay = preload("res://scripts/net/ui/disconnect_reconnect_overlay.gd")
const RefreshLogic = preload("res://scripts/net/ui/lobby_screen_refresh.gd")

var browser: VBoxContainer = null
var reconnect_overlay: CanvasLayer = null
var _hosting_since_msec: int = 0
var _refresh_logic = RefreshLogic.new()

func refresh(screen) -> void:
	_refresh_logic.refresh(screen)

func attach(screen) -> void:
	var config: Control = screen.get_node_or_null("Margin/Content/Body/ConfigPanel/ConfigScroll/Config") as Control
	var connection: Control = screen.get_node_or_null("%Connection") as Control
	if config != null and connection != null:
		browser = ServerBrowser.new()
		config.add_child(browser)
		config.move_child(browser, connection.get_index() + 1)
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

func poll(screen) -> void:
	var s = screen.session
	var net_mode := screen.get_node_or_null("%Protocol/NetworkMode") as OptionButton
	var in_room: bool = not s.view.is_empty() or s.authority_host != null or s.transport.is_connected_to_host() or s.transport.is_connecting()
	if browser != null and net_mode != null:
		browser.sync_visibility(net_mode.selected == 1, in_room)
	var host_btn := screen.get_node_or_null("%Connection/Host") as Button
	var booting_local_worker: bool = s.authority_host != null and s.view.is_empty() and s.error.is_empty()
	if booting_local_worker:
		if _hosting_since_msec <= 0:
			_hosting_since_msec = Time.get_ticks_msec()
		var elapsed_sec: int = maxi(1, int((Time.get_ticks_msec() - _hosting_since_msec) / 1000))
		if host_btn != null:
			host_btn.disabled = true
		if net_mode != null and net_mode.selected == 0:
			screen.status.text = "正在启动本机局域网权威房间进程（已等待 %ds，首次准备数据约需数秒，请稍候）…" % elapsed_sec
	else:
		_hosting_since_msec = 0
		if host_btn != null and s.view.is_empty():
			host_btn.disabled = false
