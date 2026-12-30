extends RefCounted
## 暗金哥特典籍风弹窗外壳装饰（遮罩、双层细线框、角饰、主/次按钮、分隔线）。
## 纯 UI 表现层，供选牌、效果选择、目标选择等弹窗共用。

const SERIF_FONT := preload("res://assets/fonts/battle_cn_serif.tres")

const BG_PANEL := Color(0.032, 0.044, 0.072, 0.965)
const BG_BACKDROP := Color(0.012, 0.018, 0.032, 0.62)
const GOLD_BRIGHT := Color(0.91, 0.78, 0.48, 1.0)
const GOLD_MAIN := Color(0.79, 0.64, 0.36, 0.92)
const GOLD_SOFT := Color(0.79, 0.64, 0.36, 0.36)
const INK_DARK := Color(0.08, 0.055, 0.02, 1.0)
const TEXT_HINT_GOLD := Color(0.92, 0.82, 0.56, 1.0)


static func ensure_backdrop(board: Control, panel: Control) -> ColorRect:
	if board == null or panel == null:
		return null
	var parent := panel.get_parent()
	if parent == null:
		return null
	var bname := str(panel.name) + "Backdrop"
	var backdrop := parent.get_node_or_null(bname) as ColorRect
	if backdrop == null:
		backdrop = ColorRect.new()
		backdrop.name = bname
		backdrop.color = BG_BACKDROP
		backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
		backdrop.visible = false
		parent.add_child(backdrop)
	backdrop.z_index = maxi(0, panel.z_index - 1)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.move_child(backdrop, maxi(0, panel.get_index()))
	return backdrop


static func set_backdrop_visible(panel: Control, shown: bool) -> void:
	if panel == null or panel.get_parent() == null:
		return
	var backdrop := panel.get_parent().get_node_or_null(str(panel.name) + "Backdrop") as ColorRect
	if backdrop != null:
		backdrop.visible = shown
		if shown:
			backdrop.z_index = maxi(0, panel.z_index - 1)


static func sync_visibility_backdrop(panel: Control) -> void:
	set_backdrop_visible(panel, panel.visible)


static func apply_panel_chrome(panel: Control) -> void:
	if panel == null:
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG_PANEL
	sb.border_color = GOLD_MAIN
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(2)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.72)
	sb.shadow_size = 28
	sb.shadow_offset = Vector2(0, 12)
	panel.add_theme_stylebox_override("panel", sb)

	var decorations := panel
	if panel is PanelContainer:
		decorations = panel.get_node_or_null("_GothicDecorations") as Control
		if decorations == null:
			# 容器只拉伸装饰层，细线和角标由装饰层内的锚点定位。
			decorations = Control.new()
			decorations.name = "_GothicDecorations"
			decorations.mouse_filter = Control.MOUSE_FILTER_IGNORE
			panel.add_child(decorations)
			panel.move_child(decorations, 0)
	var inner := decorations.get_node_or_null("_GothicInnerFrame") as Panel
	if inner == null:
		inner = Panel.new()
		inner.name = "_GothicInnerFrame"
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var isb := StyleBoxFlat.new()
		isb.draw_center = false
		isb.border_color = GOLD_SOFT
		isb.set_border_width_all(1)
		inner.add_theme_stylebox_override("panel", isb)
		decorations.add_child(inner)
		decorations.move_child(inner, 0)
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.offset_left = 7.0
	inner.offset_top = 7.0
	inner.offset_right = -7.0
	inner.offset_bottom = -7.0
	_ensure_corner_ticks(decorations)
	_ensure_top_accent(decorations)


static func _ensure_top_accent(panel: Control) -> void:
	var accent := panel.get_node_or_null("_TopAccent") as ColorRect
	if accent == null:
		accent = ColorRect.new()
		accent.name = "_TopAccent"
		accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
		accent.color = Color(GOLD_BRIGHT.r, GOLD_BRIGHT.g, GOLD_BRIGHT.b, 0.78)
		panel.add_child(accent)
	accent.anchor_left = 0.0
	accent.anchor_right = 1.0
	accent.anchor_top = 0.0
	accent.anchor_bottom = 0.0
	accent.offset_left = 0.0
	accent.offset_right = 0.0
	accent.offset_top = 0.0
	accent.offset_bottom = 2.0


static func _ensure_corner_ticks(panel: Control) -> void:
	if panel.get_node_or_null("_CornerTicks") != null:
		return
	var holder := Control.new()
	holder.name = "_CornerTicks"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_child(holder)
	var arm := 16.0
	var thick := 2.0
	for c in [[0.0, 0.0, 1, 1], [1.0, 0.0, -1, 1], [0.0, 1.0, 1, -1], [1.0, 1.0, -1, -1]]:
		var ax: float = c[0]
		var ay: float = c[1]
		var sx: float = c[2]
		var sy: float = c[3]
		var h := ColorRect.new()
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.color = GOLD_BRIGHT
		h.anchor_left = ax
		h.anchor_right = ax
		h.anchor_top = ay
		h.anchor_bottom = ay
		h.offset_left = 0.0 if sx > 0 else -arm
		h.offset_right = arm if sx > 0 else 0.0
		h.offset_top = 0.0 if sy > 0 else -thick
		h.offset_bottom = thick if sy > 0 else 0.0
		holder.add_child(h)

		var v := ColorRect.new()
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.color = GOLD_BRIGHT
		v.anchor_left = ax
		v.anchor_right = ax
		v.anchor_top = ay
		v.anchor_bottom = ay
		v.offset_left = 0.0 if sx > 0 else -thick
		v.offset_right = thick if sx > 0 else 0.0
		v.offset_top = 0.0 if sy > 0 else -arm
		v.offset_bottom = arm if sy > 0 else 0.0
		holder.add_child(v)


static func style_primary_button(btn: Button, min_h: float = 42.0) -> void:
	if btn == null:
		return
	btn.custom_minimum_size = Vector2(138.0, min_h)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_override("font", SERIF_FONT)
	btn.add_theme_font_size_override("font_size", 16)
	btn.add_theme_color_override("font_color", INK_DARK)
	btn.add_theme_color_override("font_hover_color", INK_DARK)
	btn.add_theme_color_override("font_pressed_color", INK_DARK)
	btn.add_theme_color_override("font_disabled_color", Color(0.56, 0.52, 0.44, 0.72))
	btn.add_theme_stylebox_override("normal", _make_btn_box(Color(0.80, 0.65, 0.34, 1.0), Color(0.95, 0.85, 0.58, 0.95), 26.0, 9.0))
	btn.add_theme_stylebox_override("hover", _make_btn_box(Color(0.90, 0.76, 0.43, 1.0), Color(1.0, 0.92, 0.68, 1.0), 26.0, 9.0))
	btn.add_theme_stylebox_override("pressed", _make_btn_box(Color(0.68, 0.53, 0.25, 1.0), Color(0.88, 0.74, 0.44, 0.95), 26.0, 9.0))
	btn.add_theme_stylebox_override("disabled", _make_btn_box(Color(0.18, 0.17, 0.15, 0.92), Color(0.45, 0.40, 0.30, 0.45), 26.0, 9.0))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


static func style_secondary_button(btn: Button, min_h: float = 42.0) -> void:
	if btn == null:
		return
	btn.custom_minimum_size = Vector2(116.0, min_h)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_override("font", SERIF_FONT)
	btn.add_theme_font_size_override("font_size", 16)
	btn.add_theme_color_override("font_color", GOLD_BRIGHT)
	btn.add_theme_color_override("font_hover_color", Color(0.98, 0.91, 0.72, 1.0))
	btn.add_theme_color_override("font_pressed_color", GOLD_MAIN)
	btn.add_theme_color_override("font_disabled_color", Color(0.48, 0.45, 0.39, 0.7))
	btn.add_theme_stylebox_override("normal", _make_btn_box(Color(0.055, 0.072, 0.115, 0.90), Color(0.76, 0.61, 0.33, 0.62), 22.0, 9.0))
	btn.add_theme_stylebox_override("hover", _make_btn_box(Color(0.10, 0.125, 0.185, 0.96), GOLD_BRIGHT, 22.0, 9.0))
	btn.add_theme_stylebox_override("pressed", _make_btn_box(Color(0.04, 0.052, 0.085, 0.98), GOLD_MAIN, 22.0, 9.0))
	btn.add_theme_stylebox_override("disabled", _make_btn_box(Color(0.05, 0.06, 0.09, 0.65), Color(0.45, 0.40, 0.30, 0.35), 22.0, 9.0))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


static func _make_btn_box(bg: Color, border: Color, pad_x: float, pad_y: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(2)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func ensure_rule_line(box: VBoxContainer, node_name: String, before_node: Node) -> void:
	if box == null or box.get_node_or_null(node_name) != null:
		return
	var line := ColorRect.new()
	line.name = node_name
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.color = GOLD_SOFT
	box.add_child(line)
	if before_node != null and before_node.get_parent() == box:
		box.move_child(line, before_node.get_index())
