extends Control
## 对局内聊天面板（完全沿用原版直角暗金典籍风，顶栏 GhostButton 一键展开/收起）。

const MasterSkillTags = preload("res://scripts/game_scene/v2/master_skill_tags.gd")

var _board: Control
var _session
var _panel: PanelContainer
var _toggle_btn: Button
var _badge_unread := 0
var _scroll: ScrollContainer
var _msg_list: VBoxContainer
var _input: LineEdit
var _local_fallback_log: Array[Dictionary] = []
var _sending := {}


func attach(board: Control, session) -> void:
	_board = board
	_session = session
	name = "MatchChatOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 240
	board.add_child(self)
	_build_top_button()
	_build_chat_panel()
	if _session != null and _session.has_signal("chat_received"):
		_session.request_completed.connect(_on_receipt)
		_session.request_associations_invalidated.connect(_on_reset)
		if not _session.chat_received.is_connected(_on_session_chat):
			_session.chat_received.connect(_on_session_chat)
		for entry in _session.chat_history:
			if entry is Dictionary:
				var history_item: Dictionary = entry.duplicate()
				history_item["self"] = entry.get("sender", -1) == session.peer_id()
				_append_entry(history_item, false)
	if _msg_list.get_child_count() == 0:
		_append_system_tip("仅本机可见" if session == null or session.local_solo else "消息将发给房间内所有成员")


func _build_top_button() -> void:
	var top := _board.get_node_or_null("Top") as Control
	if top == null:
		return
	_toggle_btn = Button.new()
	_toggle_btn.name = "ChatButton"
	_toggle_btn.layout_mode = 0
	_toggle_btn.offset_left = 1526.0
	_toggle_btn.offset_top = 9.0
	_toggle_btn.offset_right = 1636.0
	_toggle_btn.offset_bottom = 37.0
	_toggle_btn.focus_mode = Control.FOCUS_NONE
	_toggle_btn.theme_type_variation = &"GhostButton"
	_toggle_btn.text = "聊天"
	_toggle_btn.pressed.connect(toggle_panel)
	top.add_child(_toggle_btn)


func _build_chat_panel() -> void:
	_panel = PanelContainer.new()
	_panel.name = "ChatPanel"
	_panel.visible = false
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.offset_left = 1368.0
	_panel.offset_top = 446.0
	_panel.offset_right = 1722.0
	_panel.offset_bottom = 766.0
	var sb := MasterSkillTags.make_gothic_panel_style(0.95, 0.80)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.name = "VBox"
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	vbox.add_child(head)

	var title := Label.new()
	title.text = "对局聊天"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", Color(0.90, 0.78, 0.49, 1.0))
	head.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "收起"
	close_btn.flat = true
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.add_theme_font_size_override("font_size", 11)
	close_btn.add_theme_color_override("font_color", Color(0.72, 0.75, 0.82, 0.90))
	close_btn.pressed.connect(func() -> void: set_panel_open(false))
	head.add_child(close_btn)

	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = Color(0.7882, 0.6431, 0.3608, 0.25)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(sep)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(_scroll)

	_msg_list = VBoxContainer.new()
	_msg_list.name = "Messages"
	_msg_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_msg_list.add_theme_constant_override("separation", 6)
	_scroll.add_child(_msg_list)

	var quick_row := HBoxContainer.new()
	quick_row.add_theme_constant_override("separation", 6)
	vbox.add_child(quick_row)
	for phrase in ["打得好", "稍等思考", "联手？", "GG"]:
		var qbtn := Button.new()
		qbtn.text = phrase
		qbtn.flat = true
		qbtn.focus_mode = Control.FOCUS_NONE
		qbtn.add_theme_font_size_override("font_size", 11)
		qbtn.add_theme_color_override("font_color", Color(0.76, 0.70, 0.54, 0.90))
		qbtn.add_theme_color_override("font_hover_color", Color(0.98, 0.90, 0.66, 1.0))
		var captured := str(phrase)
		qbtn.pressed.connect(func() -> void: send_text(captured))
		quick_row.add_child(qbtn)

	var input_row := HBoxContainer.new()
	input_row.add_theme_constant_override("separation", 6)
	vbox.add_child(input_row)

	_input = LineEdit.new()
	_input.name = "ChatInput"
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.placeholder_text = "输入消息，回车发送…"
	_input.max_length = 240
	_input.text_submitted.connect(func(txt: String) -> void: send_text(txt))
	input_row.add_child(_input)

	var send_btn := Button.new()
	send_btn.name = "SendButton"
	send_btn.text = "发送"
	send_btn.focus_mode = Control.FOCUS_NONE
	send_btn.theme_type_variation = &"GhostButton"
	send_btn.pressed.connect(func() -> void: send_text(_input.text))
	input_row.add_child(send_btn)


func toggle_panel() -> void:
	set_panel_open(not _panel.visible)


func set_panel_open(open: bool) -> void:
	_panel.visible = open
	if open:
		_badge_unread = 0
		_sync_button_label()
		_scroll_to_bottom.call_deferred()


func has_input_focus() -> bool:
	return _panel != null and _panel.visible and _input != null and _input.has_focus()


func send_text(raw: String) -> void:
	var clean := raw.strip_edges()
	if clean.is_empty():
		return
	if _input != null:
		_input.clear()
	if _session != null and not _session.local_solo:
		var registered := [0]
		var err: Error = _session.request("match_chat", {"text": clean}, func(seq):
			registered[0] = seq
			_sending[seq] = true)
		if err == OK:
			return
		_sending.erase(registered[0])
		_append_system_tip("发送失败：" + (str(_session.error) if not str(_session.error).is_empty() else "未能送达"))
		return
	var entry := {"sender_name": "我方", "text": clean, "self": true}
	_local_fallback_log.append(entry)
	_append_entry(entry, false)


func _on_receipt(seq: int, ok: bool, reason: String) -> void:
	if _sending.erase(seq) and not ok:
		_append_system_tip("发送失败：" + reason)
		set_panel_open(true)

func _on_reset(_generation: int, _reason: String) -> void:
	if _sending.is_empty(): return
	_sending.clear()
	_append_system_tip("连接中断，消息是否送达未知。")

func push_demo_message(sender_name: String, text: String, is_self: bool = false) -> void:
	_append_entry({"sender_name": sender_name, "text": text, "self": is_self}, false)


func _on_session_chat(entry: Dictionary) -> void:
	var is_mine := _session != null and int(entry.get("sender", -1)) == int(_session.peer_id())
	var copy := entry.duplicate()
	copy["self"] = is_mine
	_append_entry(copy, not is_mine)


func _append_system_tip(text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", Color(0.58, 0.64, 0.74, 0.85))
	_msg_list.add_child(lbl)


func _append_entry(entry: Dictionary, count_unread: bool) -> void:
	var row := RichTextLabel.new()
	row.bbcode_enabled = false
	row.fit_content = true
	row.scroll_active = false
	row.selection_enabled = true
	var sender := str(entry.get("sender_name", entry.get("name", "玩家")))
	if sender.is_empty(): sender = "玩家"
	var body := str(entry.get("text", ""))
	var is_self := bool(entry.get("self", false))
	row.text = "%s：%s" % [sender, body]
	row.add_theme_font_size_override("normal_font_size", 12)
	row.add_theme_color_override(
		"default_color",
		Color(0.95, 0.85, 0.56, 1.0) if is_self else Color(0.88, 0.91, 0.96, 1.0)
	)
	_msg_list.add_child(row)
	if count_unread and (_panel == null or not _panel.visible):
		_badge_unread += 1
		_sync_button_label()
	_scroll_to_bottom.call_deferred()


func _sync_button_label() -> void:
	if _toggle_btn == null:
		return
	_toggle_btn.text = "聊天 (%d)" % _badge_unread if _badge_unread > 0 else "聊天"


func _scroll_to_bottom() -> void:
	if _scroll != null and is_instance_valid(_scroll):
		_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)
