extends RefCounted

## 「关于」界面的配色、字体与无状态控件工厂函数。
## 与 main_menu.gd 保持同源视觉语言（冷调深夜蓝海、米白主字、克制金线、宽字距排版）。

const LATIN_FONT_PATH := "res://assets/fonts/BodoniModa-Variable.ttf"
const CN_FONT_PATH := "res://assets/fonts/JiangChengJianRenHei.ttf"
const WEIGHT_AXIS := 2003265652

const C_SHADE_TOP := Color(0.016, 0.026, 0.058, 0.78)
const C_SHADE_BOTTOM := Color(0.012, 0.022, 0.050, 0.84)
const C_UPDATE_BAR := Color(0.05, 0.08, 0.14, 0.42)
const C_TEXT := Color(1.0, 0.975, 0.92, 1.0)
const C_GOLD := Color(0.95, 0.83, 0.56, 1.0)
const C_DIM := Color(0.86, 0.86, 0.84, 0.74)
const C_MUTED := Color(0.78, 0.80, 0.82, 0.58)
const C_OK := Color(0.68, 0.88, 0.74, 1.0)
const C_WARN := Color(0.96, 0.74, 0.54, 1.0)


static func load_fonts() -> Dictionary:
	var cn: Font = null
	var latin: Font = null
	if ResourceLoader.exists(CN_FONT_PATH):
		cn = load(CN_FONT_PATH) as Font
	if ResourceLoader.exists(LATIN_FONT_PATH):
		var base := load(LATIN_FONT_PATH) as Font
		if base != null:
			var variation := FontVariation.new()
			variation.base_font = base
			variation.variation_opentype = {WEIGHT_AXIS: 500}
			latin = variation
	return {"cn": cn, "latin": latin}


static func spaced(base: Font, spacing: int) -> Font:
	if base == null or spacing == 0:
		return base
	var variation := FontVariation.new()
	variation.base_font = base
	variation.spacing_glyph = spacing
	return variation


static func make_label(
	text: String,
	font_size: int,
	color: Color,
	font: Font,
	spacing: int = 0,
	h_align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT
) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = h_align
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	if font != null:
		lbl.add_theme_font_override("font", spaced(font, spacing))
	return lbl


## 逐字排列（支持左/中/右对齐），避免 Godot 的 spacing_glyph 在末字后追加空白造成视觉偏移
static func make_spaced_text(
	text: String,
	font_size: int,
	color: Color,
	font: Font,
	spacing: int,
	align: BoxContainer.AlignmentMode = BoxContainer.ALIGNMENT_CENTER
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = align
	row.add_theme_constant_override("separation", spacing)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in text.length():
		row.add_child(make_label(text.substr(i, 1), font_size, color, font, 0, HORIZONTAL_ALIGNMENT_CENTER))
	return row


static func make_centered_spaced_text(text: String, font_size: int, color: Color, font: Font, spacing: int) -> HBoxContainer:
	return make_spaced_text(text, font_size, color, font, spacing, BoxContainer.ALIGNMENT_CENTER)


## 补偿 Godot spacing_glyph 在末字后追加的空白，使整行文字视觉中心严格落在容器正中
static func make_centered_spaced_label(
	text: String,
	font_size: int,
	color: Color,
	font: Font,
	spacing: int,
	left_comp: int = -1
) -> MarginContainer:
	var wrap := MarginContainer.new()
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_theme_constant_override("margin_left", spacing if left_comp < 0 else left_comp)
	var lbl := make_label(text, font_size, color, font, spacing, HORIZONTAL_ALIGNMENT_CENTER)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrap.add_child(lbl)
	return wrap


static func make_section_heading(title: String, cn_font: Font) -> Control:
	return make_centered_spaced_text(title, 15, C_GOLD, cn_font, 6)


## 呼应主菜单 TitleRule：左右渐隐、中间亮的金色细线
static func make_gold_rule(alpha: float, height: float) -> TextureRect:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	grad.colors = PackedColorArray([
		Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.0),
		Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, alpha),
		Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 256
	tex.height = 4
	var rect := TextureRect.new()
	rect.texture = tex
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.custom_minimum_size = Vector2(0, height)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


## 轻量直角描边按钮（用于检查更新条与复制操作）
static func make_ghost_button(text: String, accent: bool, cn_font: Font) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	if cn_font != null:
		btn.add_theme_font_override("font", spaced(cn_font, 3))
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", C_GOLD if accent else C_DIM)
	btn.add_theme_color_override("font_hover_color", C_TEXT)
	btn.add_theme_color_override("font_disabled_color", C_MUTED)
	btn.add_theme_stylebox_override("normal", ghost_style(Color(0, 0, 0, 0.0), Color(C_GOLD, 0.55 if accent else 0.25)))
	btn.add_theme_stylebox_override("hover", ghost_style(Color(C_GOLD, 0.14), C_GOLD))
	btn.add_theme_stylebox_override("pressed", ghost_style(Color(C_GOLD, 0.08), C_TEXT))
	btn.add_theme_stylebox_override("disabled", ghost_style(Color(0, 0, 0, 0.0), Color(C_MUTED, 0.25)))
	return btn


static func ghost_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


## 纯文字主按钮（呼应主菜单条目：无方框，悬停亮米白并显底线）
static func make_text_button(text: String, cn_font: Font) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	if cn_font != null:
		btn.add_theme_font_override("font", spaced(cn_font, 10))
	btn.add_theme_font_size_override("font_size", 22)
	btn.add_theme_color_override("font_color", C_DIM)
	btn.add_theme_color_override("font_hover_color", C_TEXT)
	btn.add_theme_color_override("font_pressed_color", C_GOLD)
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 4
	btn.add_theme_stylebox_override("normal", empty)
	btn.add_theme_stylebox_override("pressed", empty)
	btn.add_theme_stylebox_override("focus", empty)
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(0, 0, 0, 0)
	hover.border_color = C_GOLD
	hover.border_width_bottom = 1
	hover.content_margin_left = 4
	hover.content_margin_bottom = 4
	btn.add_theme_stylebox_override("hover", hover)
	return btn
