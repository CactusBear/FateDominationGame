extends VBoxContainer

## 服务器模式公开房间目录浏览器：独立 ENet 探测连接发送 server_list，
## 展示服务端公开房间卡片（房间名 / 房间码 / 房主 / 人数 / 密码标记 / 状态），支持搜索与一键加入。
const Transport = preload("res://scripts/net/transport/enet_transport.gd")
const Style = preload("res://scripts/net/ui/lobby_style.gd")

signal join_room_requested(room_code: String)

var _screen = null
var _address_field: LineEdit = null
var _port_box: SpinBox = null
var _room_id_field: LineEdit = null
var _header_label: Label = null
var _search_input: LineEdit = null
var _refresh_btn: Button = null
var _join_btn: Button = null
var _scroll: ScrollContainer = null
var _rows: VBoxContainer = null
var _hint_label: Label = null
var _probe: Transport = null
var _query_sent: bool = false
var _deadline_msec: int = 0
var _last_host: String = ""
var _last_port: int = 0
var _rooms: Array = []
var _selected_code: String = ""
var _selected_failed: bool = false
var _server_reachable: bool = false
var _last_probe_error: String = ""

func configure(screen, address_field: LineEdit, port_box: SpinBox, room_id_field: LineEdit) -> void:
	_screen = screen
	_address_field = address_field
	_port_box = port_box
	_room_id_field = room_id_field
	name = "ServerRoomBrowser"
	visible = false
	add_theme_constant_override("separation", 10)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	add_child(top)

	_header_label = Label.new()
	_header_label.text = "公开房间"
	_header_label.add_theme_font_size_override("font_size", 22)
	_header_label.add_theme_color_override("font_color", Style.GOLD_LIGHT)
	top.add_child(_header_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)

	_search_input = LineEdit.new()
	_search_input.placeholder_text = "搜索房名、房主或房间码…"
	_search_input.custom_minimum_size = Vector2(240, 0)
	_search_input.clear_button_enabled = true
	_search_input.text_changed.connect(func(_t: String): _rebuild_list())
	top.add_child(_search_input)

	_refresh_btn = Button.new()
	_refresh_btn.text = "刷新"
	_refresh_btn.pressed.connect(request_refresh)
	top.add_child(_refresh_btn)

	_join_btn = Button.new()
	_join_btn.text = "加入选中"
	_join_btn.theme_type_variation = &"LobbyPrimary"
	_join_btn.disabled = true
	_join_btn.pressed.connect(_join_selected)
	top.add_child(_join_btn)

	var col_header := _build_column_header()
	add_child(col_header)

	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(0, 220)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)

	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 6)
	_scroll.add_child(_rows)

	_hint_label = Label.new()
	_hint_label.theme_type_variation = &"LobbyHelp"
	_hint_label.text = "选择服务端后点击「刷新」，双击或点击「加入选中」即可进入房间。"
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_hint_label)

	if _address_field != null:
		_address_field.text_submitted.connect(func(_t: String): if visible: request_refresh())
	if _port_box != null:
		_port_box.value_changed.connect(func(_v: float):
			if visible and _address_field != null and not _address_field.text.strip_edges().is_empty():
				request_refresh()
		)

func _build_column_header() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Style.flat_box(Color(0.024, 0.04, 0.08, 0.65), Color(Style.GOLD, 0.16), 1, 2, 14.0, 7.0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	panel.add_child(row)
	var defs := [
		["房间 / 房主", 0, true],
		["房间码", 110, false],
		["人数", 88, false],
		["状态", 118, false],
	]
	for d in defs:
		var lbl := Label.new()
		lbl.text = str(d[0])
		lbl.add_theme_font_size_override("font_size", 13)
		lbl.add_theme_color_override("font_color", Style.MUTED)
		if bool(d[2]):
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			lbl.custom_minimum_size = Vector2(float(d[1]), 0)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(lbl)
	return panel

func sync_visibility(server_mode: bool, in_room: bool, browsing: bool = false) -> void:
	var should_show: bool = server_mode and (not in_room or browsing)
	if _join_btn.visible == browsing:
		_join_btn.visible = not browsing
		if should_show: _rebuild_list()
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
		_server_reachable = false
		_last_probe_error = "尚未填写有效的服务器地址与端口"
		_rooms.clear()
		_render_no_server_state(_last_probe_error, "请先点击上方「搜索服务端」发现局域网服务端，或在高级设置中填写服务器 IP 与端口。")
		return
	_last_host = host
	_last_port = port
	_probe = Transport.new()
	_probe.message_received.connect(_on_probe_message)
	var err: Error = _probe.connect_to(host, port)
	if err != OK:
		_close_probe()
		_server_reachable = false
		_last_probe_error = preload("res://scripts/net/ui/lobby_screen_forms.gd").server_connect_error(host, port, err)
		_rooms.clear()
		_render_no_server_state(_last_probe_error, "请确认已启动独立服务端（FateServer），或点击上方「搜索服务端」/ 切换到「局域网直连」建房。")
		return
	_query_sent = false
	_deadline_msec = Time.get_ticks_msec() + 3200
	_refresh_btn.disabled = true
	_refresh_btn.text = "查询中…"
	_hint_label.text = "正在连接服务器 %s:%d 查询公开房间…" % [host, port]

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
		var queried := _query_sent
		_close_probe()
		_server_reachable = false
		_last_probe_error = ("服务器 %s:%d 未返回房间列表" if queried else "连接服务器 %s:%d 超时（UDP 无响应）") % [_last_host, _last_port]
		_rooms.clear()
		var detail := "已建立 UDP 连接，请确认对方运行的是兼容版本的 FateDomination 独立服务端。" if queried else "请确认 FateDomination 独立服务端已启动，且 UDP 端口在防火墙中开放。"
		_render_no_server_state(_last_probe_error, detail)

func _on_probe_message(_sender: int, message: Dictionary) -> void:
	if message.get("kind") == "server_rooms" and message.get("rooms") is Array:
		_server_reachable = true
		_last_probe_error = ""
		_rooms = (message.get("rooms") as Array).duplicate(true)
		var sname: String = str(message.get("server_name", "")).strip_edges()
		var motd: String = str(message.get("motd", "")).strip_edges()
		var banner: String = sname if not sname.is_empty() else ("%s:%d" % [_last_host, _last_port])
		if not motd.is_empty():
			banner += " · " + motd
		_header_label.text = "公开房间（%s）" % banner
		_close_probe()
		_rebuild_list()
	elif message.get("kind") in ["error", "rejected"]:
		var reason: String = str(message.get("reason", "服务端拒绝查询"))
		_server_reachable = false
		_last_probe_error = "服务端拒绝查询：" + reason
		_close_probe()
		_rooms.clear()
		_render_no_server_state(_last_probe_error, "请检查服务器状态或地址配置后重试。")

func is_server_known_offline() -> bool:
	return not _server_reachable and _probe == null and not _last_probe_error.is_empty()

func last_offline_reason() -> String:
	return _last_probe_error

func _render_no_server_state(title: String, detail: String) -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	_selected_code = ""
	_selected_failed = false
	_join_btn.disabled = true
	_header_label.text = "公开房间（未连接到服务端）"
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", Style.card_style(false, true))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)
	var badge_row := HBoxContainer.new()
	badge_row.add_theme_constant_override("separation", 8)
	badge_row.add_child(Style.badge("无可用服务器", "err"))
	var t_lbl := Label.new()
	t_lbl.text = title
	t_lbl.add_theme_font_size_override("font_size", 16)
	t_lbl.add_theme_color_override("font_color", Style.IVORY)
	t_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	badge_row.add_child(t_lbl)
	box.add_child(badge_row)
	var d_lbl := Label.new()
	d_lbl.text = detail
	d_lbl.add_theme_font_size_override("font_size", 13)
	d_lbl.add_theme_color_override("font_color", Style.PALE)
	d_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(d_lbl)
	_rows.add_child(card)
	_hint_label.text = title + "。"

func _rebuild_list() -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	var keyword: String = _search_input.text.strip_edges().to_lower() if _search_input != null else ""
	var shown: int = 0
	var matched_items: Array = []
	var still_present := false
	for item in _rooms:
		if not item is Dictionary:
			continue
		var code: String = str(item.get("code", "")).strip_edges()
		if code.is_empty():
			code = str(item.get("id", "")).strip_edges()
		var rname: String = str(item.get("name", "未命名房间")).strip_edges()
		if rname.is_empty():
			rname = "房间"
		var owner_name: String = str(item.get("owner_name", "")).strip_edges()
		if not keyword.is_empty() and not rname.to_lower().contains(keyword) and not code.to_lower().contains(keyword) and not owner_name.to_lower().contains(keyword):
			continue
		matched_items.append(item)
		if code == _selected_code:
			still_present = true
	if not still_present:
		_selected_code = ""
		_selected_failed = false
		if _join_btn.visible and matched_items.size() == 1:
			var only: Dictionary = matched_items[0]
			_selected_code = str(only.get("code", only.get("id", ""))).strip_edges()
			_selected_failed = bool(only.get("failed", false))
			if _room_id_field != null and not _selected_code.is_empty():
				_room_id_field.text = _selected_code
				_room_id_field.text_changed.emit(_selected_code)
	for item in matched_items:
		_rows.add_child(_build_room_row(item))
		shown += 1
	_join_btn.disabled = _selected_code.is_empty() or _selected_failed
	if _rooms.is_empty():
		var empty := Label.new()
		empty.text = "当前服务器暂无公开房间。"
		empty.add_theme_font_size_override("font_size", 15)
		empty.add_theme_color_override("font_color", Style.MUTED)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.custom_minimum_size = Vector2(0, 88)
		empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_rows.add_child(empty)
		_hint_label.text = "暂无房间，稍后点击「刷新」。"
	elif shown == 0:
		_hint_label.text = "没有匹配「%s」的房间（共 %d 个）。" % [_search_input.text.strip_edges(), _rooms.size()]
	else:
		_hint_label.text = ("共 %d 个房间，当前仅可浏览。" if not _join_btn.visible else "共 %d 个房间：单击选中填入房间码，双击直接加入。") % shown

func _build_room_row(item: Dictionary) -> PanelContainer:
	var code: String = str(item.get("code", "")).strip_edges()
	if code.is_empty():
		code = str(item.get("id", "")).strip_edges()
	var rname: String = str(item.get("name", "未命名房间")).strip_edges()
	if rname.is_empty():
		rname = "房间"
	var owner_name: String = str(item.get("owner_name", "")).strip_edges()
	var player_count: int = int(item.get("player_count", 0))
	var capacity: int = int(item.get("capacity", 0))
	var spectator_count: int = int(item.get("spectator_count", 0))
	var pwd_required: bool = bool(item.get("password_required", false))
	var ready: bool = bool(item.get("ready", false))
	var failed: bool = bool(item.get("failed", false))
	var phase: String = str(item.get("phase", ""))

	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 62)
	if _join_btn.visible: card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.add_theme_stylebox_override("panel", Style.card_style(code == _selected_code, failed))
	card.gui_input.connect(func(ev: InputEvent):
		if not _join_btn.visible: return
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_selected_code = code
			_selected_failed = failed
			if _room_id_field != null and not code.is_empty():
				_room_id_field.text = code
				_room_id_field.text_changed.emit(code)
			_join_btn.disabled = code.is_empty() or failed
			_rebuild_list()
			if ev.double_click and not failed:
				join_room_requested.emit(code)
	)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(row)

	var main_col := VBoxContainer.new()
	main_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	main_col.add_theme_constant_override("separation", 2)
	main_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(main_col)

	var title_line := HBoxContainer.new()
	title_line.add_theme_constant_override("separation", 8)
	title_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_col.add_child(title_line)

	var name_lbl := Label.new()
	name_lbl.text = rname
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.custom_minimum_size = Vector2(40, 0)
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.add_theme_font_size_override("font_size", 18)
	name_lbl.add_theme_color_override("font_color", Style.IVORY)
	title_line.add_child(name_lbl)

	if pwd_required:
		title_line.add_child(Style.badge("需密码", "warn"))

	var owner_lbl := Label.new()
	owner_lbl.text = ("房主：" + owner_name) if not owner_name.is_empty() else "房主：待房主接入"
	owner_lbl.add_theme_font_size_override("font_size", 13)
	owner_lbl.add_theme_color_override("font_color", Style.MUTED)
	main_col.add_child(owner_lbl)

	var code_lbl := Label.new()
	code_lbl.text = code
	code_lbl.custom_minimum_size = Vector2(110, 0)
	code_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	code_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	code_lbl.add_theme_font_size_override("font_size", 16)
	code_lbl.add_theme_color_override("font_color", Style.GOLD_LIGHT)
	row.add_child(code_lbl)

	var count_lbl := Label.new()
	var count_text := ("%d / %d" % [player_count, capacity]) if capacity > 0 else (str(player_count) if player_count > 0 else "—")
	if spectator_count > 0:
		count_text += " (+%d)" % spectator_count
	count_lbl.text = count_text
	count_lbl.custom_minimum_size = Vector2(88, 0)
	count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	count_lbl.add_theme_font_size_override("font_size", 15)
	count_lbl.add_theme_color_override("font_color", Style.PALE)
	row.add_child(count_lbl)

	var state_text := "故障" if failed else ("启动中" if not ready else ("对局中" if phase == "playing" else ("选人中" if phase == "selecting" else ("恢复中" if phase == "restoring" else "等待中"))))
	var state_tone := "err" if failed else ("warn" if not ready else ("info" if phase in ["playing", "selecting", "restoring"] else "ok"))
	var st_wrap := HBoxContainer.new()
	st_wrap.custom_minimum_size = Vector2(118, 0)
	st_wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	st_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var st_badge := Style.badge(state_text, state_tone)
	st_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	st_wrap.add_child(st_badge)
	row.add_child(st_wrap)

	return card

func _join_selected() -> void:
	var code: String = _selected_code.strip_edges()
	if code.is_empty():
		code = _room_id_field.text.strip_edges() if _room_id_field != null else ""
	if code.is_empty() or _selected_failed:
		return
	if _room_id_field != null:
		_room_id_field.text = code
		_room_id_field.text_changed.emit(code)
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
		_refresh_btn.text = "刷新"

func _exit_tree() -> void:
	_close_probe()
