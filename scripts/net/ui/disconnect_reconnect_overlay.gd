extends CanvasLayer

## 顶层断线重连提示遮罩（layer = 135，高于选人全屏遮罩与对局模态层）：
## 无论在联机大厅、全屏选人仪式还是对局界面（含打开了其他弹窗时），
## 一旦检测到本机与房主/服务端掉线，立即给出醒目的重连提示、一键重新连接与离开入口。

signal leave_requested()

var _session = null
var _backdrop: ColorRect = null
var _card: PanelContainer = null
var _title: Label = null
var _detail: Label = null
var _reconnect_btn: Button = null
var _leave_btn: Button = null
var _is_match_context: bool = false

func configure(target_session, match_context: bool = false) -> void:
	_session = target_session
	_is_match_context = match_context
	layer = 135
	name = "DisconnectReconnectOverlay"
	_build_ui()
	visible = false

func _build_ui() -> void:
	if _backdrop != null:
		return
	_backdrop = ColorRect.new()
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.015, 0.02, 0.04, 0.78)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_backdrop)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(center)

	_card = PanelContainer.new()
	_card.custom_minimum_size = Vector2(480, 220)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.07, 0.115, 0.97)
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.86, 0.68, 0.36, 0.95)
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	style.content_margin_left = 28
	style.content_margin_top = 24
	style.content_margin_right = 28
	style.content_margin_bottom = 24
	_card.add_theme_stylebox_override("panel", style)
	center.add_child(_card)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	_card.add_child(box)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	box.add_child(header)
	_title = Label.new()
	_title.text = "网络连接已断开"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", Color(0.95, 0.82, 0.48, 1.0))
	header.add_child(_title)

	_detail = Label.new()
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.custom_minimum_size = Vector2(420, 0)
	_detail.add_theme_font_size_override("font_size", 16)
	_detail.add_theme_color_override("font_color", Color(0.88, 0.9, 0.94, 1.0))
	box.add_child(_detail)

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 16)
	box.add_child(buttons)

	_reconnect_btn = Button.new()
	_reconnect_btn.custom_minimum_size = Vector2(156, 42)
	_reconnect_btn.text = "重新连接"
	_reconnect_btn.pressed.connect(_on_reconnect_pressed)
	buttons.add_child(_reconnect_btn)

	_leave_btn = Button.new()
	_leave_btn.custom_minimum_size = Vector2(156, 42)
	_leave_btn.text = "返回主菜单" if _is_match_context else "离开房间"
	_leave_btn.pressed.connect(func(): leave_requested.emit())
	_leave_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	header.add_child(_leave_btn)

func _process(_delta: float) -> void:
	refresh()

func refresh() -> void:
	if _session == null or _card == null:
		visible = false
		return
	if _session.get("read_only_replay") == true or bool(_session.get("local_solo")):
		visible = false
		return
	var lost: bool = false
	if _is_match_context:
		lost = not bool(_session._host) and not _session.match_connection_live()
	else:
		lost = _session.resume_connection_lost()
	if not lost and _session.lan_restore_result.is_empty():
		visible = false
		return
	visible = true
	var reconnecting: bool = _session.is_reconnecting() or _session.transport.is_connecting()
	if not _session.lan_restore_result.is_empty():
		_title.text = "房间连接状态提示"
		_detail.text = _session.lan_restore_result
	elif reconnecting:
		_title.text = "正在尝试重新连接…"
		_detail.text = "正在与房主或服务器恢复房间席位，请稍候…"
		if not _session.error.is_empty():
			_detail.text += "\n" + _session.error
	else:
		_title.text = "与房主 / 服务器连接中断"
		var msg := "检测到你的连接已掉线。点击「重新连接」可立即恢复原有席位继续游戏。"
		if not _session.error.is_empty() and _session.error != "与房主连接中断":
			msg += "\n原因：" + _session.error
		_detail.text = msg
	var avail: bool = _session.reconnect_available()
	_reconnect_btn.visible = avail
	_reconnect_btn.disabled = not _session.can_reconnect()
	_reconnect_btn.text = "重连中…" if reconnecting else "立即重新连接"

func _on_reconnect_pressed() -> void:
	if _session == null:
		return
	var err: Error = _session.reconnect_after_worker_crash() if _session.has_method("reconnect_after_worker_crash") else _session.reconnect()
	if err != OK:
		_session.error = "无法发起重连：" + error_string(err)
	refresh()
