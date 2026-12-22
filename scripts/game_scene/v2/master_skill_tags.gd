extends RefCounted
## 御主技能名提取、无框暗金文字标签与典籍风详情浮窗。
## 遵循原版 Fate 暗金哥特视觉语言：直角、1px 暗金细线、零圆角药丸、零外发光。


static func _strip_all_ws(text: String) -> String:
	var s := text.replace("\u3000", " ").strip_edges()
	return s


static func parse_master_skills(master: Dictionary) -> Array[Dictionary]:
	var skills: Array[Dictionary] = []
	var seen: Dictionary = {}
	var desc := _strip_all_ws(str(master.get("description", "")))
	if not desc.is_empty():
		for raw_line in desc.split("\n"):
			var line := _strip_all_ws(raw_line)
			if line.is_empty():
				continue
			var title := ""
			var body := line
			for sep in [" - ", "－", "—", "-"]:
				var idx := line.find(sep)
				if idx > 0 and idx <= 16:
					title = _strip_all_ws(line.substr(0, idx))
					body = _strip_all_ws(line.substr(idx + sep.length()))
					break
			if title.is_empty():
				title = line.substr(0, mini(8, line.length()))
			if seen.has(title):
				for item in skills:
					if item["name"] == title and body != "" and not str(item["detail"]).contains(body):
						item["detail"] = str(item["detail"]) + "\n" + body
				continue
			seen[title] = true
			skills.append({"name": title, "detail": body if not body.is_empty() else line})
	return skills


static func make_gothic_panel_style(bg_alpha: float = 0.94, border_alpha: float = 0.72) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.028, 0.039, 0.068, bg_alpha)
	sb.border_color = Color(0.7882, 0.6431, 0.3608, border_alpha)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	return sb


static func ensure_tooltip_panel(board: Control) -> PanelContainer:
	var existing := board.get_node_or_null("SkillDetailTip") as PanelContainer
	if existing != null:
		return existing
	var panel := PanelContainer.new()
	panel.name = "SkillDetailTip"
	panel.visible = false
	panel.z_index = 260
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(264, 0)
	var sb := make_gothic_panel_style(0.96, 0.85)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", sb)

	var vbox := VBoxContainer.new()
	vbox.name = "Box"
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var head := HBoxContainer.new()
	head.name = "Head"
	head.add_theme_constant_override("separation", 8)
	vbox.add_child(head)

	var title := Label.new()
	title.name = "Title"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override("font_color", Color(0.91, 0.78, 0.49, 1.0))
	title.add_theme_font_size_override("font_size", 14)
	head.add_child(title)

	var close_btn := Button.new()
	close_btn.name = "Close"
	close_btn.text = "×"
	close_btn.flat = true
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.visible = false
	close_btn.add_theme_color_override("font_color", Color(0.72, 0.65, 0.50, 0.9))
	close_btn.pressed.connect(func() -> void:
		panel.set_meta("pinned", false)
		panel.hide()
	)
	head.add_child(close_btn)

	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = Color(0.7882, 0.6431, 0.3608, 0.28)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(sep)

	var desc := Label.new()
	desc.name = "Desc"
	desc.custom_minimum_size = Vector2(280, 0)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_color_override("font_color", Color(0.88, 0.90, 0.94, 0.96))
	desc.add_theme_font_size_override("font_size", 12)
	vbox.add_child(desc)

	board.add_child(panel)
	return panel


static func show_skill_detail(board: Control, chip: Control, master_name: String, skill: Dictionary, pin: bool) -> void:
	var tip := ensure_tooltip_panel(board)
	if not pin and bool(tip.get_meta("pinned", false)) and tip.visible:
		return
	tip.set_meta("pinned", pin)
	tip.set_meta("owner_chip_id", chip.get_instance_id())
	(tip.get_node("Box/Head/Title") as Label).text = "%s · %s" % [master_name, str(skill.get("name", ""))]
	(tip.get_node("Box/Head/Close") as Button).visible = pin
	(tip.get_node("Box/Desc") as Label).text = str(skill.get("detail", ""))
	tip.reset_size()
	tip.show()
	board.move_child(tip, board.get_child_count() - 1)
	var vp := board.get_viewport_rect().size
	var rect := chip.get_global_rect()
	var sz := tip.get_combined_minimum_size()
	var px := clampf(rect.position.x, 16.0, maxf(16.0, vp.x - sz.x - 16.0))
	var py := rect.end.y + 6.0
	if py + sz.y > vp.y - 16.0:
		py = maxf(16.0, rect.position.y - sz.y - 6.0)
	tip.global_position = Vector2(px, py)


static func hide_unpinned_detail(board: Control, chip: Control) -> void:
	var tip := board.get_node_or_null("SkillDetailTip") as PanelContainer
	if tip == null or not tip.visible or bool(tip.get_meta("pinned", false)):
		return
	if int(tip.get_meta("owner_chip_id", 0)) == chip.get_instance_id():
		tip.hide()


static func _make_text_link_style(hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.7882, 0.6431, 0.3608, 0.12) if hover else Color(0, 0, 0, 0)
	sb.border_color = Color(0.7882, 0.6431, 0.3608, 0.55) if hover else Color(0, 0, 0, 0)
	sb.border_width_bottom = 1 if hover else 0
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 2
	sb.content_margin_right = 2
	sb.content_margin_top = 0
	sb.content_margin_bottom = 1
	return sb


static func sync_skill_chips(board: Control, container: Container, master: Dictionary, compact: bool, max_items: int = 99) -> void:
	var master_name := str(master.get("name", "御主"))
	var skills := parse_master_skills(master)
	var sig := master_name + "|" + str(compact) + "|" + str(max_items) + "|" + JSON.stringify(skills)
	if str(container.get_meta("skills_sig", "")) == sig:
		return
	container.set_meta("skills_sig", sig)
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	var shown_count := mini(skills.size(), max_items)
	_append_skill_buttons(board, container, master_name, skills, shown_count, compact)


static func sync_inline_with_overflow(board: Control, container: HBoxContainer, master: Dictionary, max_px: float) -> void:
	var master_name := str(master.get("name", "御主"))
	var skills := parse_master_skills(master)
	var sig := "inline|" + master_name + "|" + str(int(roundf(max_px))) + "|" + JSON.stringify(skills)
	if str(container.get_meta("skills_sig", "")) == sig:
		return
	container.set_meta("skills_sig", sig)
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	if skills.is_empty():
		return
	var font: Font = container.get_theme_font("font", "Button")
	if font == null:
		font = board.get_theme_font("font", "Button")
	var reserve_more := 44.0
	var used := 0.0
	var shown := 0
	for i in range(skills.size()):
		var sname := str(skills[i].get("name", "")).strip_edges()
		var tw := font.get_string_size(sname, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 8.0 if font != null else float(sname.length()) * 13.0 + 8.0
		var dot_w := 14.0 if i > 0 else 0.0
		var is_last := i == skills.size() - 1
		var limit_w := max_px if is_last else (max_px - reserve_more)
		if i > 0 and used + dot_w + tw > limit_w:
			break
		used += dot_w + tw
		shown += 1
	shown = maxi(1, shown)
	_append_skill_buttons(board, container, master_name, skills, shown, false)
	var hidden_count := skills.size() - shown
	if hidden_count > 0:
		var more_btn := Button.new()
		more_btn.focus_mode = Control.FOCUS_NONE
		more_btn.mouse_filter = Control.MOUSE_FILTER_STOP
		more_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		more_btn.text = "+%d" % hidden_count
		more_btn.add_theme_font_size_override("font_size", 11)
		more_btn.add_theme_color_override("font_color", Color(0.95, 0.82, 0.48, 0.92))
		more_btn.add_theme_color_override("font_hover_color", Color(1.0, 0.95, 0.78, 1.0))
		more_btn.add_theme_stylebox_override("normal", _make_text_link_style(false))
		more_btn.add_theme_stylebox_override("hover", _make_text_link_style(true))
		more_btn.add_theme_stylebox_override("pressed", _make_text_link_style(true))
		var all_skills: Array[Dictionary] = []
		for s in skills:
			all_skills.append(s.duplicate(true))
		more_btn.pressed.connect(func() -> void:
			_toggle_overflow_popover(board, more_btn, master_name, all_skills)
		)
		container.add_child(more_btn)


static func _toggle_overflow_popover(board: Control, anchor: Control, master_name: String, skills: Array[Dictionary]) -> void:
	var existing := board.get_node_or_null("SkillOverflowPopover") as PanelContainer
	if existing != null and existing.visible and int(existing.get_meta("anchor_id", 0)) == anchor.get_instance_id():
		existing.hide()
		return
	if existing == null:
		existing = PanelContainer.new()
		existing.name = "SkillOverflowPopover"
		existing.z_index = 255
		existing.mouse_filter = Control.MOUSE_FILTER_STOP
		var sb := make_gothic_panel_style(0.96, 0.82)
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		sb.content_margin_top = 8
		sb.content_margin_bottom = 8
		existing.add_theme_stylebox_override("panel", sb)
		board.add_child(existing)
	for ch in existing.get_children():
		existing.remove_child(ch)
		ch.queue_free()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var head := HBoxContainer.new()
	var title := Label.new()
	title.text = "%s · 全部技能 (%d)" % [master_name, skills.size()]
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(0.95, 0.82, 0.48, 0.96))
	head.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "×"
	close_btn.flat = true
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.add_theme_color_override("font_color", Color(0.75, 0.68, 0.52, 0.9))
	close_btn.pressed.connect(func() -> void: existing.hide())
	head.add_child(close_btn)
	box.add_child(head)
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = Color(0.7882, 0.6431, 0.3608, 0.28)
	box.add_child(sep)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(180, minf(240.0, float(skills.size()) * 26.0 + 4.0))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var vbar := scroll.get_v_scroll_bar()
	if vbar != null:
		vbar.custom_minimum_size.x = 4.0
		var grab := StyleBoxFlat.new()
		grab.bg_color = Color(0.79, 0.64, 0.36, 0.48)
		grab.set_corner_radius_all(2)
		var grab_hi := StyleBoxFlat.new()
		grab_hi.bg_color = Color(0.95, 0.82, 0.48, 0.84)
		grab_hi.set_corner_radius_all(2)
		vbar.add_theme_stylebox_override("scroll", StyleBoxEmpty.new())
		vbar.add_theme_stylebox_override("grabber", grab)
		vbar.add_theme_stylebox_override("grabber_highlight", grab_hi)
		vbar.add_theme_stylebox_override("grabber_pressed", grab_hi)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 3)
	_append_skill_buttons(board, list, master_name, skills, skills.size(), false)
	scroll.add_child(list)
	box.add_child(scroll)
	existing.add_child(box)
	existing.set_meta("anchor_id", anchor.get_instance_id())
	existing.reset_size()
	existing.show()
	board.move_child(existing, board.get_child_count() - 1)
	var vp := board.get_viewport_rect().size
	var rect := anchor.get_global_rect()
	var sz := existing.get_combined_minimum_size()
	existing.global_position = Vector2(
		clampf(rect.position.x - sz.x * 0.5, 16.0, maxf(16.0, vp.x - sz.x - 16.0)),
		maxf(16.0, rect.position.y - sz.y - 8.0)
	)


static func _append_skill_buttons(board: Control, container: Container, master_name: String, skills: Array[Dictionary], shown_count: int, compact: bool) -> void:
	var normal_sb := _make_text_link_style(false)
	var hover_sb := _make_text_link_style(true)
	var is_vertical := container is VBoxContainer
	if is_vertical:
		normal_sb = normal_sb.duplicate() as StyleBoxFlat
		hover_sb = hover_sb.duplicate() as StyleBoxFlat
		normal_sb.content_margin_left = 2
		normal_sb.content_margin_right = 2
		normal_sb.content_margin_top = 2
		normal_sb.content_margin_bottom = 2
		hover_sb.content_margin_left = 2
		hover_sb.content_margin_right = 2
		hover_sb.content_margin_top = 2
		hover_sb.content_margin_bottom = 2
		hover_sb.bg_color = Color(0.7882, 0.6431, 0.3608, 0.16)
	var tight_font: Font = null
	if is_vertical:
		var base_f := container.get_theme_font("font", "Button")
		if base_f == null:
			base_f = board.get_theme_font("font", "Button")
		if base_f != null:
			var fv := base_f.duplicate() as FontVariation
			if fv != null:
				fv.spacing_glyph = 0
				tight_font = fv
	for idx in range(shown_count):
		if idx > 0 and not is_vertical:
			# 使用 1px 暗金细竖线替代中点 `·`，避免与「宝石魔术·聚宝」等技能名自带的中点混淆。
			var sep_wrap := CenterContainer.new()
			sep_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			sep_wrap.custom_minimum_size = Vector2(7 if compact else 10, 0)
			var sep_bar := ColorRect.new()
			sep_bar.custom_minimum_size = Vector2(1, 9 if compact else 12)
			sep_bar.color = Color(0.7882, 0.6431, 0.3608, 0.48 if compact else 0.56)
			sep_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			sep_wrap.add_child(sep_bar)
			container.add_child(sep_wrap)
		var skill := skills[idx]
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_filter = Control.MOUSE_FILTER_STOP
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var label_text := str(skill.get("name", "")).strip_edges()
		var limit := 6 if (compact and shown_count == 1) else (5 if (compact and shown_count >= 3) else (6 if compact else 99))
		if label_text.length() > limit:
			label_text = label_text.substr(0, limit - 1) + "…"
		btn.text = label_text
		if is_vertical:
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.custom_minimum_size = Vector2(0, 22)
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.clip_text = true
			btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			if tight_font != null:
				btn.add_theme_font_override("font", tight_font)
		btn.add_theme_color_override("font_color", Color(0.85, 0.74, 0.48, 0.94))
		btn.add_theme_font_size_override("font_size", 10 if compact else (11 if is_vertical else 12))
		btn.add_theme_color_override("font_hover_color", Color(1.0, 0.93, 0.72, 1.0))
		btn.add_theme_stylebox_override("normal", normal_sb)
		btn.add_theme_stylebox_override("hover", hover_sb)
		btn.add_theme_stylebox_override("pressed", hover_sb)
		var captured_skill: Dictionary = skill.duplicate(true)
		btn.mouse_entered.connect(func() -> void:
			show_skill_detail(board, btn, master_name, captured_skill, false)
		)
		btn.mouse_exited.connect(func() -> void:
			hide_unpinned_detail(board, btn)
		)
		btn.pressed.connect(func() -> void:
			var tip := ensure_tooltip_panel(board)
			if tip.visible and bool(tip.get_meta("pinned", false)) and int(tip.get_meta("owner_chip_id", 0)) == btn.get_instance_id():
				tip.set_meta("pinned", false)
				tip.hide()
			else:
				show_skill_detail(board, btn, master_name, captured_skill, true)
		)
		container.add_child(btn)
