extends RefCounted

## B 方案联机大厅的样式与通用视觉零件（深蓝夜空 + 暗金线 + 象牙白/柔蓝灰，与主菜单和卡牌数据库一致）。
const GOLD := Color(0.761, 0.620, 0.353, 1.0)
const GOLD_LIGHT := Color(0.953, 0.831, 0.573, 1.0)
const GOLD_DIM := Color(0.761, 0.620, 0.353, 0.28)
const IVORY := Color(1.0, 0.975, 0.92, 1.0)
const PALE := Color(0.847, 0.875, 0.922, 1.0)
const MUTED := Color(0.659, 0.718, 0.808, 1.0)
const NIGHT_BG := Color(0.025, 0.048, 0.105, 0.86)
const SURFACE := Color(0.036, 0.056, 0.104, 0.88)
const SURFACE_ALT := Color(0.048, 0.075, 0.135, 0.92)
const CRIMSON := Color(0.58, 0.11, 0.16, 0.94)
const OK_BG := Color(0.08, 0.22, 0.14, 0.72)
const OK_BORDER := Color(0.36, 0.74, 0.52, 0.65)
const OK_TEXT := Color(0.66, 0.91, 0.75, 1.0)
const WARN_BG := Color(0.24, 0.17, 0.06, 0.72)
const WARN_BORDER := Color(0.86, 0.66, 0.28, 0.65)
const WARN_TEXT := Color(0.96, 0.82, 0.52, 1.0)
const ERR_BG := Color(0.26, 0.08, 0.10, 0.74)
const ERR_BORDER := Color(0.84, 0.34, 0.36, 0.70)
const ERR_TEXT := Color(0.96, 0.66, 0.68, 1.0)
const INFO_BG := Color(0.08, 0.16, 0.28, 0.72)
const INFO_BORDER := Color(0.45, 0.68, 0.88, 0.65)
const INFO_TEXT := Color(0.75, 0.87, 0.98, 1.0)

static func flat_box(bg: Color, border: Color, bw: int = 1, radius: int = 2, pad_x: float = 12.0, pad_y: float = 8.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = bw
	sb.border_width_top = bw
	sb.border_width_right = bw
	sb.border_width_bottom = bw
	sb.corner_radius_top_left = radius
	sb.corner_radius_top_right = radius
	sb.corner_radius_bottom_left = radius
	sb.corner_radius_bottom_right = radius
	sb.content_margin_left = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_right = pad_x
	sb.content_margin_bottom = pad_y
	return sb

static func card_style(selected: bool = false, offline: bool = false) -> StyleBoxFlat:
	if selected:
		return flat_box(Color(0.11, 0.10, 0.09, 0.94), GOLD_LIGHT, 2, 2, 14.0, 10.0)
	if offline:
		return flat_box(Color(0.09, 0.04, 0.06, 0.82), Color(0.72, 0.28, 0.30, 0.55), 1, 2, 14.0, 10.0)
	return flat_box(Color(0.042, 0.064, 0.118, 0.86), GOLD_DIM, 1, 2, 14.0, 10.0)

static func badge(text: String, tone: String = "neutral") -> PanelContainer:
	var bg := Color(0.08, 0.10, 0.16, 0.8)
	var bd := Color(0.45, 0.50, 0.62, 0.45)
	var fg := MUTED
	match tone:
		"ok":
			bg = OK_BG; bd = OK_BORDER; fg = OK_TEXT
		"warn":
			bg = WARN_BG; bd = WARN_BORDER; fg = WARN_TEXT
		"err":
			bg = ERR_BG; bd = ERR_BORDER; fg = ERR_TEXT
		"info":
			bg = INFO_BG; bd = INFO_BORDER; fg = INFO_TEXT
		"gold":
			bg = Color(0.20, 0.15, 0.07, 0.78); bd = Color(GOLD, 0.72); fg = GOLD_LIGHT
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", flat_box(bg, bd, 1, 2, 8.0, 2.0))
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", fg)
	p.add_child(lbl)
	return p

static func make_avatar_badge(name_text: String, is_ai: bool, is_offline: bool) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(44, 44)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bg := Color(0.08, 0.12, 0.22, 0.95)
	var bd := Color(GOLD, 0.62)
	var fg := GOLD_LIGHT
	if is_ai:
		bg = Color(0.06, 0.14, 0.24, 0.95); bd = INFO_BORDER; fg = INFO_TEXT
	elif is_offline:
		bg = Color(0.20, 0.07, 0.09, 0.95); bd = ERR_BORDER; fg = ERR_TEXT
	p.add_theme_stylebox_override("panel", flat_box(bg, bd, 1, 2, 0.0, 0.0))
	var lbl := Label.new()
	var trimmed := name_text.strip_edges()
	lbl.text = "AI" if is_ai else (trimmed.left(1).to_upper() if not trimmed.is_empty() else "?")
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 17)
	lbl.add_theme_color_override("font_color", fg)
	p.add_child(lbl)
	return p

static func set_nav_active(btn: Button, active: bool) -> void:
	if btn == null:
		return
	if active:
		var sb := flat_box(Color(0.14, 0.11, 0.08, 0.92), Color(GOLD, 0.55), 1, 2, 16.0, 12.0)
		sb.border_width_left = 3
		sb.border_color = GOLD_LIGHT
		btn.add_theme_stylebox_override("normal", sb)
		btn.add_theme_stylebox_override("hover", sb)
		btn.add_theme_stylebox_override("pressed", sb)
		btn.add_theme_color_override("font_color", GOLD_LIGHT)
	else:
		btn.remove_theme_stylebox_override("normal")
		btn.remove_theme_stylebox_override("hover")
		btn.remove_theme_stylebox_override("pressed")
		btn.remove_theme_color_override("font_color")
