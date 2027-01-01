extends RefCounted

## B 方案联机大厅的成员席位卡片与房间开局检核渲染器（纯视图投影，不持有权威状态）。
const Style = preload("res://scripts/net/ui/lobby_style.gd")

static func build_seat_grid(screen, grid: GridContainer, view: Dictionary, selected_member: int) -> void:
	for child in grid.get_children():
		grid.remove_child(child)
		child.queue_free()
	var owner_id: int = int(view.get("owner", 0))
	var self_id: int = int(screen.session.peer_id())
	var members: Array = view.get("members", [])
	for member in members:
		if not member is Dictionary:
			continue
		var mid: int = int(member.get("id", 0))
		var is_owner_seat: bool = mid == owner_id
		var is_me: bool = mid == self_id
		var is_spec: bool = bool(member.get("spectator", false))
		var connected: bool = bool(member.get("connected", false))
		var synced: bool = bool(member.get("data_synced", false))
		var ready: bool = bool(member.get("ready", false))
		var mname: String = str(member.get("name", "玩家"))

		var state_label := "已准备" if ready else "未准备"
		var state_tone := "ok" if ready else "neutral"
		if is_spec:
			state_label = "观战"; state_tone = "info"
		elif not connected:
			state_label = "已掉线"; state_tone = "err"
		elif not synced:
			state_label = "待同步"; state_tone = "warn"

		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.custom_minimum_size = Vector2(0, 74)
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.add_theme_stylebox_override("panel", Style.card_style(mid == selected_member, not connected))
		card.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
				screen._selected_member = mid
				screen._update_management()
				screen._refresh()
		)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(row)

		var avatar := Style.make_avatar_badge(mname, false, not connected)
		avatar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(avatar)

		var meta := VBoxContainer.new()
		meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		meta.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		meta.add_theme_constant_override("separation", 3)
		meta.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(meta)

		var title_row := HBoxContainer.new()
		title_row.add_theme_constant_override("separation", 8)
		title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		meta.add_child(title_row)

		var name_lbl := Label.new()
		name_lbl.text = mname
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.custom_minimum_size = Vector2(40, 0)
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_lbl.add_theme_font_size_override("font_size", 19)
		name_lbl.add_theme_color_override("font_color", Style.IVORY)
		title_row.add_child(name_lbl)

		if is_owner_seat:
			title_row.add_child(Style.badge("房主", "gold"))
		if is_me:
			var me_lbl := Label.new()
			me_lbl.text = "（我）"
			me_lbl.add_theme_font_size_override("font_size", 14)
			me_lbl.add_theme_color_override("font_color", Style.MUTED)
			title_row.add_child(me_lbl)

		var sub_lbl := Label.new()
		var sub_parts: PackedStringArray = []
		if is_spec:
			sub_parts.append("观战席")
		else:
			sub_parts.append("参战席")
		if not connected:
			sub_parts.append("等待重连或房主指定接替")
		elif not is_spec:
			sub_parts.append("内容已同步" if synced else "等待内容同步")
		sub_lbl.text = " · ".join(sub_parts)
		sub_lbl.add_theme_font_size_override("font_size", 14)
		sub_lbl.add_theme_color_override("font_color", Style.MUTED)
		meta.add_child(sub_lbl)

		var st := Style.badge(state_label, state_tone)
		st.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(st)

		grid.add_child(card)

	var ai_count: int = int(view.get("settings", {}).get("ai_count", 0))
	var can_edit: bool = self_id == owner_id and view.get("phase") == "lobby"
	for i in range(ai_count):
		var remove_button := _ai_button(screen, "移除", ai_count - 1) if can_edit else null
		grid.add_child(_build_ai_card(i + 1, remove_button))

	var capacity: int = int(view.get("settings", {}).get("capacity", 0))
	var occupied: int = 0
	for m in members:
		if m is Dictionary and not bool(m.get("spectator", false)):
			occupied += 1
	occupied += ai_count
	var open_slots: int = maxi(0, capacity - occupied)
	if open_slots > 0 and view.get("phase") == "lobby":
		var empty := PanelContainer.new()
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		empty.custom_minimum_size = Vector2(0, 74)
		empty.add_theme_stylebox_override("panel", Style.flat_box(Color(0.025, 0.04, 0.078, 0.5), Color(Style.GOLD, 0.16), 1, 2, 16.0, 12.0))
		var elbl := Label.new()
		var row := HBoxContainer.new()
		empty.add_child(row)
		elbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		elbl.text = "空座位 · 还可加入 %d 人" % open_slots
		elbl.add_theme_font_size_override("font_size", 15)
		elbl.add_theme_color_override("font_color", Style.MUTED)
		elbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		elbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(elbl)
		if can_edit:
			row.add_child(_ai_button(screen, "添加电脑", ai_count + 1))
		grid.add_child(empty)

static func _ai_button(screen, caption: String, count: int) -> Button:
	var button := Button.new()
	button.text = caption
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.pressed.connect(screen._ai_changed.bind(count))
	return button

static func _build_ai_card(index: int, remove_button: Button) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 74)
	card.add_theme_stylebox_override("panel", Style.flat_box(Color(0.032, 0.056, 0.11, 0.78), Color(0.45, 0.68, 0.88, 0.34), 1, 2, 16.0, 12.0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	row.add_child(Style.make_avatar_badge("AI", true, false))
	var meta := VBoxContainer.new()
	meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	meta.add_theme_constant_override("separation", 3)
	row.add_child(meta)
	var name_lbl := Label.new()
	name_lbl.text = "电脑玩家 %d" % index
	name_lbl.add_theme_font_size_override("font_size", 18)
	name_lbl.add_theme_color_override("font_color", Style.PALE)
	meta.add_child(name_lbl)
	var sub_lbl := Label.new()
	sub_lbl.text = "自动参战 · 无需准备"
	sub_lbl.add_theme_font_size_override("font_size", 14)
	sub_lbl.add_theme_color_override("font_color", Style.MUTED)
	meta.add_child(sub_lbl)
	var st := Style.badge("已就绪", "ok")
	st.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(st)
	if remove_button != null:
		row.add_child(remove_button)
	return card

static func refresh_checks(screen, list: VBoxContainer, view: Dictionary) -> Dictionary:
	for child in list.get_children():
		list.remove_child(child)
		child.queue_free()
	var members: Array = view.get("members", [])
	var players: Array = []
	var synced := 0
	var offline: PackedStringArray = []
	var unready: PackedStringArray = []
	for m in members:
		if not m is Dictionary or bool(m.get("spectator", false)):
			continue
		players.append(m)
		if bool(m.get("data_synced", false)):
			synced += 1
		if not bool(m.get("connected", false)):
			offline.append(str(m.get("name", "玩家")))
		elif not bool(m.get("ready", false)):
			unready.append(str(m.get("name", "玩家")))

	var rev: int = screen.approved_revision()
	var content_ok: bool = rev > 0 and (not screen._data_sync.running) and screen._data_sync.error.is_empty()
	var content_state := ("已应用 (v%d)" % rev) if content_ok else ("同步中…" if screen._data_sync.running else ("准备失败" if not screen._data_sync.error.is_empty() else "待房主确认"))
	var content_tone := "ok" if content_ok else ("warn" if screen._data_sync.running else "err")

	var sync_ok: bool = rev > 0 and synced == players.size()
	var sync_state := ("%d / %d 已同步" % [synced, players.size()]) if rev > 0 else "等待选择内容"
	var sync_tone := "ok" if sync_ok else "warn"

	var online_ok: bool = offline.is_empty()
	var online_state := "全部在线" if online_ok else ("掉线：" + "、".join(offline))
	var online_tone := "ok" if online_ok else "err"

	var ready_ok: bool = unready.is_empty() and online_ok and not players.is_empty()
	var ready_state := "全员已准备" if ready_ok else (("待准备：" + "、".join(unready)) if not unready.is_empty() else "有成员掉线")
	var ready_tone := "ok" if ready_ok else "warn"

	_add_check_row(list, "本局内容", content_state, content_tone)
	_add_check_row(list, "内容同步", sync_state, sync_tone)
	_add_check_row(list, "成员在线", online_state, online_tone)
	_add_check_row(list, "准备状态", ready_state, ready_tone)

	var blocker_text := ""
	var quick_kind := ""
	var quick_label := ""
	if rev <= 0:
		blocker_text = "请先确认本局内容，检查并采用后再准备。" if screen._owner else "等待房主选择并确认本局内容。"
		if screen._owner:
			quick_kind = "data"; quick_label = "打开本局内容"
	elif screen._data_sync.running:
		blocker_text = "正在同步房间数据，请稍候…"
	elif not screen._data_sync.error.is_empty():
		blocker_text = "内容同步出错：" + screen._data_sync.error
		quick_kind = "sync"; quick_label = "重试同步"
	elif not screen._local_content_ready():
		blocker_text = "本机尚未完成本局内容同步。"
		if not screen._owner:
			quick_kind = "sync"; quick_label = "下载本局内容"
	elif not online_ok:
		blocker_text = "有玩家已掉线：%s（可等待重连或指定接替）" % "、".join(offline)
		if screen._owner and bool(view.get("dedicated", false)):
			quick_kind = "inherit"; quick_label = "指定接替"
	elif not unready.is_empty():
		blocker_text = "等待玩家准备：" + "、".join(unready)
	elif bool(view.get("can_start", false)):
		blocker_text = "全员已就绪，房主可以开始选人！"
	else:
		blocker_text = screen._start_block_reason()
	return {"ready": bool(view.get("can_start", false)), "text": blocker_text, "quick_kind": quick_kind, "quick_label": quick_label}

static func _add_check_row(parent: VBoxContainer, label_text: String, state_text: String, tone: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var dot := ColorRect.new()
	dot.custom_minimum_size = Vector2(7, 7)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.color = Style.OK_BORDER if tone == "ok" else (Style.ERR_BORDER if tone == "err" else Style.WARN_BORDER)
	row.add_child(dot)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", Style.PALE)
	row.add_child(lbl)
	var val := Label.new()
	val.text = state_text
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	val.add_theme_font_size_override("font_size", 14)
	val.add_theme_color_override("font_color", Style.OK_TEXT if tone == "ok" else (Style.ERR_TEXT if tone == "err" else Style.WARN_TEXT))
	row.add_child(val)
	parent.add_child(row)
