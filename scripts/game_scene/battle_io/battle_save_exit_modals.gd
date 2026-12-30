extends RefCounted

## 保存退出界面的投票面板与确认弹窗构建。纯表现层，不持有状态、不读写 session。

const Chrome = preload("res://scripts/game_scene/v2/modal_gothic_chrome.gd")

static func create_vote_overlay(layer: CanvasLayer, board: Control, on_yes: Callable, on_no: Callable, on_cancel: Callable, on_dismiss: Callable, on_force_leave: Callable) -> Dictionary:
	var overlay := Control.new()
	overlay.name = "Overlay"
	overlay.theme = board.theme
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(overlay)
	var shade := ColorRect.new()
	shade.color = Chrome.BG_BACKDROP
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(center)
	var panel := PanelContainer.new()
	Chrome.apply_panel_chrome(panel)
	panel.custom_minimum_size = Vector2(560, 200)
	center.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 32)
	margin.add_theme_constant_override("margin_right", 32)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 24)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	margin.add_child(box)
	var label := Label.new()
	label.custom_minimum_size.x = 496
	label.add_theme_font_override("font", Chrome.SERIF_FONT)
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84, 0.96))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(label)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 14)
	Chrome.ensure_rule_line(box, "_FooterRule", null)
	box.add_child(buttons)
	var yes := styled_button(buttons, "同意", true, on_yes)
	var no := styled_button(buttons, "拒绝", false, on_no)
	var cancel := styled_button(buttons, "取消投票", false, on_cancel)
	var dismiss := styled_button(buttons, "知道了", true, on_dismiss)
	var force_leave := styled_button(buttons, "强制离开", false, on_force_leave)
	return {"overlay": overlay, "label": label, "yes": yes, "no": no, "cancel": cancel, "dismiss": dismiss, "force_leave": force_leave}

static func create_confirm_modal(layer: CanvasLayer, board: Control, node_name: String, cancel_text: String, on_ok: Callable, custom_text: String = "", on_custom: Callable = Callable()) -> Dictionary:
	var root := Control.new()
	root.name = node_name
	root.theme = board.theme
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.visible = false
	layer.add_child(root)
	var shade := ColorRect.new()
	shade.color = Chrome.BG_BACKDROP
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	Chrome.apply_panel_chrome(panel)
	center.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 32)
	margin.add_theme_constant_override("margin_right", 32)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 24)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	margin.add_child(box)
	var header := Control.new()
	header.custom_minimum_size = Vector2(0, 32)
	box.add_child(header)
	var title := Label.new()
	title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", Chrome.SERIF_FONT)
	title.add_theme_font_size_override("font_size", 21)
	title.add_theme_color_override("font_color", Chrome.GOLD_BRIGHT)
	header.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "×"
	close_btn.flat = true
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close_btn.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	close_btn.offset_left = -30.0
	close_btn.offset_top = -16.0
	close_btn.offset_right = 6.0
	close_btn.offset_bottom = 16.0
	close_btn.add_theme_font_size_override("font_size", 20)
	close_btn.add_theme_color_override("font_color", Color(0.76, 0.79, 0.86, 0.78))
	close_btn.add_theme_color_override("font_hover_color", Color(1.0, 0.93, 0.74, 1.0))
	close_btn.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	close_btn.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	close_btn.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	close_btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	close_btn.pressed.connect(root.hide)
	header.add_child(close_btn)
	var body := Label.new()
	body.custom_minimum_size = Vector2(496, 0)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_override("font", Chrome.SERIF_FONT)
	body.add_theme_font_size_override("font_size", 16)
	body.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84, 0.96))
	Chrome.ensure_rule_line(box, "_HeaderRule", null)
	box.add_child(body)
	Chrome.ensure_rule_line(box, "_FooterRule", null)
	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 16)
	box.add_child(btn_row)
	var ok_btn := styled_button(btn_row, "确认", true, on_ok)
	var cancel_btn := styled_button(btn_row, cancel_text, false, root.hide)
	var custom_btn:Button = null
	if not custom_text.is_empty() and on_custom.is_valid():
		custom_btn = styled_button(btn_row, custom_text, false, on_custom)
	return {"root": root, "title": title, "body": body, "ok": ok_btn, "cancel": cancel_btn, "custom": custom_btn}

static func styled_button(parent: Node, text: String, primary: bool, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	if primary:
		Chrome.style_primary_button(button, 42.0)
	else:
		Chrome.style_secondary_button(button, 42.0)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button
