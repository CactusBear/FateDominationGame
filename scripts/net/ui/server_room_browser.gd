extends VBoxContainer

## 服务器模式公开房间目录浏览器：独立 ENet 探测连接发送 server_list，
## 展示服务端公开房间列表、搜索过滤与一键带入房间码加入，不污染主 LobbySession。
const Transport = preload("res://scripts/net/transport/enet_transport.gd")

signal join_room_requested(room_code: String)

var _screen = null
var _address_field: LineEdit = null
var _port_box: SpinBox = null
var _room_id_field: LineEdit = null
var _header_label: Label = null
var _search_input: LineEdit = null
var _refresh_btn: Button = null
var _join_btn: Button = null
var _list: ItemList = null
var _hint_label: Label = null
var _probe: Transport = null
var _query_sent: bool = false
var _deadline_msec: int = 0
var _last_host: String = ""
var _last_port: int = 0
var _rooms: Array = []

func configure(screen, address_field: LineEdit, port_box: SpinBox, room_id_field: LineEdit) -> void:
	_screen = screen
	_address_field = address_field
	_port_box = port_box
	_room_id_field = room_id_field
	name = "ServerRoomBrowser"
	visible = false
	add_theme_constant_override("separation", 6)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	add_child(top)

	_header_label = Label.new()
	_header_label.text = "服务器房间列表"
	_header_label.add_theme_color_override("font_color", Color(0.91, 0.804, 0.525, 1.0))
	top.add_child(_header_label)

	_search_input = LineEdit.new()
	_search_input.placeholder_text = "搜索房间名或房间码…"
	_search_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_input.clear_button_enabled = true
	_search_input.text_changed.connect(func(_t: String): _rebuild_list())
	top.add_child(_search_input)

	_refresh_btn = Button.new()
	_refresh_btn.text = "刷新房间列表"
	_refresh_btn.pressed.connect(request_refresh)
	top.add_child(_refresh_btn)

	_join_btn = Button.new()
	_join_btn.text = "加入选中房间"
	_join_btn.disabled = true
	_join_btn.pressed.connect(_join_selected)
	top.add_child(_join_btn)

	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 126)
	_list.item_selected.connect(_on_item_selected)
	_list.item_activated.connect(func(idx: int):
		_on_item_selected(idx)
		_join_selected()
	)
	add_child(_list)

	_hint_label = Label.new()
	_hint_label.theme_type_variation = &"LobbyHelp"
	_hint_label.text = "选择服务端或输入服务器地址后点击「刷新房间列表」，双击房间即可直接加入。"
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_hint_label)

	if _address_field != null:
		_address_field.text_submitted.connect(func(_t: String): if visible: request_refresh())
	if _port_box != null:
		_port_box.value_changed.connect(func(_v: float):
			if visible and _address_field != null and not _address_field.text.strip_edges().is_empty():
				request_refresh()
		)

func sync_visibility(server_mode: bool, in_room: bool) -> void:
	var should_show: bool = server_mode and not in_room
	var became_visible: bool = should_show and not visible
	visible = should_show
	if not should_show:
		_close_probe()
		return
	var host: String = _address_field.text.strip_edges() if _address_field != null else ""
	var port: int = int(_port_box.value) if _port_box != null else 0
	if became_visible or (not host.is_empty() and (host != _last_host or port != _last_port) and _probe == null):
		request_refresh()

func request_refresh() -> void:
	_close_probe()
	if _address_field == null or _port_box == null:
		return
	var host: String = _address_field.text.strip_edges()
	var port: int = int(_port_box.value)
	if host.is_empty() or port < 1 or port > 65535:
		_hint_label.text = "请先填写有效的服务器地址与端口"
		return
	_last_host = host
	_last_port = port
	_probe = Transport.new()
	_probe.message_received.connect(_on_probe_message)
	var err: Error = _probe.connect_to(host, port)
	if err != OK:
		_close_probe()
		_hint_label.text = "无法连接服务器查询房间列表：" + error_string(err)
		return
	_query_sent = false
	_deadline_msec = Time.get_ticks_msec() + 3200
	_refresh_btn.disabled = true
	_refresh_btn.text = "查询中…"
	_hint_label.text = "正在查询 %s:%d 的公开房间…" % [host, port]

func _process(_delta: float) -> void:
	if _probe == null:
		return
	_probe.poll()
	if _probe == null:
		return
	if not _query_sent and _probe.is_connected_to_host():
		_query_sent = true
		_probe.send(1, {"v": 1, "seq": 1, "kind": "server_list", "args": {}}, 0)
	if Time.get_ticks_msec() >= _deadline_msec:
		_close_probe()
		_hint_label.text = "未收到 %s:%d 的房间列表响应，请检查服务端是否已启动且端口一致。" % [_last_host, _last_port]

func _on_probe_message(_sender: int, message: Dictionary) -> void:
	if message.get("kind") == "server_rooms" and message.get("rooms") is Array:
		_rooms = (message.get("rooms") as Array).duplicate(true)
		var sname: String = str(message.get("server_name", "")).strip_edges()
		var motd: String = str(message.get("motd", "")).strip_edges()
		var banner: String = sname if not sname.is_empty() else ("%s:%d" % [_last_host, _last_port])
		if not motd.is_empty():
			banner += " · " + motd
		_header_label.text = "服务器房间列表（%s）" % banner
		_close_probe()
		_rebuild_list()
	elif message.get("kind") == "rejected":
		var reason: String = str(message.get("reason", "服务端拒绝查询"))
		_close_probe()
		_hint_label.text = "查询房间列表失败：" + reason

func _rebuild_list() -> void:
	_list.clear()
	_join_btn.disabled = true
	var keyword: String = _search_input.text.strip_edges().to_lower() if _search_input != null else ""
	var shown: int = 0
	for item in _rooms:
		if not item is Dictionary:
			continue
		var code: String = str(item.get("code", "")).strip_edges()
		if code.is_empty():
			code = str(item.get("id", "")).strip_edges()
		var rname: String = str(item.get("name", "未命名房间")).strip_edges()
		if rname.is_empty():
			rname = "房间"
		var ready: bool = bool(item.get("ready", false))
		var failed: bool = bool(item.get("failed", false))
		if not keyword.is_empty() and not rname.to_lower().contains(keyword) and not code.to_lower().contains(keyword):
			continue
		var state_tag: String = "故障" if failed else ("可加入" if ready else "启动中")
		var label: String = "%s   [房间码: %s]   (%s)" % [rname, code, state_tag]
		_list.add_item(label)
		var idx: int = _list.item_count - 1
		_list.set_item_metadata(idx, {"code": code, "ready": ready, "failed": failed})
		if failed:
			_list.set_item_custom_fg_color(idx, Color(0.88, 0.42, 0.42, 1.0))
		elif not ready:
			_list.set_item_custom_fg_color(idx, Color(0.75, 0.72, 0.58, 1.0))
		shown += 1
	if _rooms.is_empty():
		_hint_label.text = "当前服务器暂无已创建的房间；你可以直接点击上方「创建服务器房间」。"
	elif shown == 0:
		_hint_label.text = "没有匹配「%s」的房间（共 %d 个房间）。" % [_search_input.text.strip_edges(), _rooms.size()]
	else:
		_hint_label.text = "共发现 %d 个房间：单击可填入房间码，双击或点「加入选中房间」直接加入。" % shown
		if _list.item_count == 1:
			_list.select(0)
			_on_item_selected(0)

func _on_item_selected(index: int) -> void:
	if index < 0 or index >= _list.item_count:
		_join_btn.disabled = true
		return
	var meta = _list.get_item_metadata(index)
	if not meta is Dictionary:
		_join_btn.disabled = true
		return
	var code: String = str(meta.get("code", ""))
	if _room_id_field != null and not code.is_empty():
		_room_id_field.text = code
	_join_btn.disabled = code.is_empty() or bool(meta.get("failed", false))

func _join_selected() -> void:
	var selected: PackedInt32Array = _list.get_selected_items()
	if selected.is_empty():
		var typed_code: String = _room_id_field.text.strip_edges() if _room_id_field != null else ""
		if not typed_code.is_empty():
			join_room_requested.emit(typed_code)
		return
	var meta = _list.get_item_metadata(selected[0])
	if not meta is Dictionary:
		return
	var code: String = str(meta.get("code", "")).strip_edges()
	if code.is_empty():
		return
	if _room_id_field != null:
		_room_id_field.text = code
	join_room_requested.emit(code)

func _close_probe() -> void:
	if _probe != null:
		if _probe.message_received.is_connected(_on_probe_message):
			_probe.message_received.disconnect(_on_probe_message)
		_probe.close()
		_probe = null
	_query_sent = false
	_deadline_msec = 0
	if _refresh_btn != null:
		_refresh_btn.disabled = false
		_refresh_btn.text = "刷新房间列表"

func _exit_tree() -> void:
	_close_probe()
