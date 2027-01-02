extends RefCounted

## 结算界面静态 UI 构建与排版辅助（御主徽章、标题块、主按钮与胜负配色）。
## 与 match_settlement.gd 解耦，保持单文件精简且职责单一。

const Layers := preload("res://scripts/game_scene/v2/match_settlement_layers.gd")
const Serif := preload("res://assets/fonts/Cinzel-Bold.ttf")


static func load_texture(path: String) -> Texture2D:
	return LoadHelper.load_texture(path) if not path.is_empty() and LoadHelper.texture_exists(path) else null


static func build_palette(lost: bool) -> Dictionary:
	if lost:
		return {
			"accent": Color("d64550"),
			"accent_light": Color("ffb3b8"),
			"accent_deep": Color("590d16"),
			"aura": Color("8c1d28"),
		}
	return {
		"accent": Color("f6bf49"),
		"accent_light": Color("ffefb5"),
		"accent_deep": Color("8f500d"),
		"aura": Color("e89020"),
	}


static func build_master_seal(
	parent: Control,
	avatar_path: String,
	servant_class: String,
	servant_name: String,
	palette: Dictionary,
	lost: bool,
	card_shader: Shader
) -> Dictionary:
	var accent: Color = palette["accent"]
	var accent_light: Color = palette["accent_light"]

	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(root)

	var ring := Layers.MedallionRing.new()
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ring.accent = accent
	ring.accent_light = accent_light
	ring.defeat = lost
	root.add_child(ring)

	var clip := Panel.new()
	clip.name = "Clip"
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	var style := StyleBoxFlat.new()
	style.bg_color = Color("2a0d14") if lost else Color("141d38")
	style.set_corner_radius_all(999)
	clip.add_theme_stylebox_override("panel", style)
	root.add_child(clip)

	var portrait := TextureRect.new()
	portrait.name = "Portrait"
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	portrait.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	portrait.texture = load_texture(avatar_path)
	if lost:
		var mat := ShaderMaterial.new()
		mat.shader = card_shader
		mat.set_shader_parameter("defeat", true)
		mat.set_shader_parameter("accent", accent)
		portrait.material = mat
	clip.add_child(portrait)

	var role_lbl := Label.new()
	role_lbl.name = "Role"
	role_lbl.text = servant_class if not servant_class.is_empty() else "MASTER"
	role_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	role_lbl.add_theme_font_override("font", Serif)
	role_lbl.add_theme_color_override("font_color", accent)
	role_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	role_lbl.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(role_lbl)

	var name_lbl := Label.new()
	name_lbl.name = "Name"
	name_lbl.text = servant_name if not servant_name.is_empty() else "UNKNOWN"
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.add_theme_color_override("font_color", Color("d6cdd0") if lost else accent_light)
	name_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.95))
	name_lbl.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(name_lbl)

	return {
		"root": root,
		"ring": ring,
		"clip": clip,
		"role": role_lbl,
		"name": name_lbl,
	}


static func layout_master_seal(parts: Dictionary, view_size: Vector2, unit: float) -> void:
	var seal_d := 64.0 * unit
	var root: Control = parts["root"]
	root.position = Vector2(44.0 * unit, view_size.y - seal_d - 34.0 * unit)
	root.size = Vector2(300.0 * unit, seal_d)

	var ring: Control = parts["ring"]
	ring.size = Vector2.ONE * seal_d

	var clip: Control = parts["clip"]
	clip.position = Vector2.ONE * 3.5 * unit
	clip.size = Vector2.ONE * (seal_d - 7.0 * unit)

	var role_lbl: Label = parts["role"]
	role_lbl.position = Vector2(seal_d + 16.0 * unit, 10.0 * unit)
	role_lbl.size = Vector2(210.0 * unit, 20.0 * unit)
	role_lbl.add_theme_font_size_override("font_size", maxi(9, roundi(11.0 * unit)))

	var name_lbl: Label = parts["name"]
	name_lbl.position = Vector2(seal_d + 16.0 * unit, 28.0 * unit)
	name_lbl.size = Vector2(210.0 * unit, 26.0 * unit)
	name_lbl.add_theme_font_size_override("font_size", maxi(10, roundi(15.0 * unit)))


static func build_title_block(
	parent: Control,
	decided: bool,
	lost: bool,
	palette: Dictionary,
	text_shader: Shader,
	on_continue: Callable
) -> Dictionary:
	var accent: Color = palette["accent"]
	var accent_light: Color = palette["accent_light"]
	var accent_deep: Color = palette["accent_deep"]

	var title_root := Control.new()
	title_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(title_root)

	var title_text := ("D E F E A T" if lost else "V I C T O R Y") if decided else "R E S U L T"

	var wing_left := Layers.WingOrnament.new()
	wing_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wing_left.accent = accent
	wing_left.defeat = lost
	title_root.add_child(wing_left)

	var wing_right := Layers.WingOrnament.new()
	wing_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wing_right.accent = accent
	wing_right.flip_right = true
	wing_right.defeat = lost
	title_root.add_child(wing_right)

	var title_glow := Label.new()
	title_glow.text = title_text
	title_glow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_glow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_glow.add_theme_font_override("font", Serif)
	title_glow.add_theme_color_override("font_color", Color(accent, 0.35))
	title_glow.add_theme_color_override("font_outline_color", Color(accent, 0.24))
	title_glow.add_theme_constant_override("outline_size", 14)
	title_root.add_child(title_glow)

	var title_shadow := Label.new()
	title_shadow.text = title_text
	title_shadow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_shadow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_shadow.add_theme_font_override("font", Serif)
	title_shadow.add_theme_color_override("font_color", Color(0.0, 0.0, 0.0, 0.85))
	title_root.add_child(title_shadow)

	var title := Label.new()
	title.text = title_text
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_override("font", Serif)
	title.add_theme_color_override("font_color", Color.WHITE)
	var title_mat := ShaderMaterial.new()
	title_mat.shader = text_shader
	if lost:
		title_mat.set_shader_parameter("color_top", Color("f3e9eb"))
		title_mat.set_shader_parameter("color_mid1", Color("d9959c"))
		title_mat.set_shader_parameter("color_mid2", Color("b32d3a"))
		title_mat.set_shader_parameter("color_bottom", Color("590d16"))
	else:
		title_mat.set_shader_parameter("color_top", Color("fffdf2"))
		title_mat.set_shader_parameter("color_mid1", accent_light)
		title_mat.set_shader_parameter("color_mid2", accent)
		title_mat.set_shader_parameter("color_bottom", accent_deep)
	title.material = title_mat
	title_root.add_child(title)

	var title_slash: ColorRect = null
	if lost:
		title_slash = ColorRect.new()
		title_slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_slash.color = Color("ff808b", 0.78)
		title_slash.rotation = deg_to_rad(-2.2)
		title_root.add_child(title_slash)

	var subtitle := Label.new()
	subtitle.text = ("战    败" if lost else "胜    利") if decided else "对 局 结 束"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	subtitle.add_theme_color_override("font_color", Color("e8c4c8") if lost else accent_light)
	subtitle.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.92))
	subtitle.add_theme_constant_override("shadow_offset_y", 2)
	subtitle.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
	subtitle.add_theme_constant_override("outline_size", 2)
	title_root.add_child(subtitle)

	var action := build_action(parent, lost, palette, "", on_continue)
	return {
		"title_root": title_root,
		"wing_left": wing_left,
		"wing_right": wing_right,
		"title_glow": title_glow,
		"title_shadow": title_shadow,
		"title": title,
		"title_mat": title_mat,
		"title_slash": title_slash,
		"subtitle": subtitle,
		"button_wrap": action.wrap,
		"button": action.button,
	}


static func build_action(parent: Control, lost: bool, palette: Dictionary, text: String, pressed: Callable, secondary := false) -> Dictionary:
	var button_wrap := Control.new()
	button_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(button_wrap)

	var button_bg := Layers.HexButtonBg.new()
	button_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var accent: Color = palette.accent
	var accent_light: Color = palette.accent_light
	var accent_deep: Color = palette.accent_deep
	if secondary:
		button_bg.top_col = accent_deep.darkened(0.35)
		button_bg.mid_col = accent_deep.darkened(0.60)
		button_bg.bot_col = accent_deep.darkened(0.82)
		button_bg.border_col = accent_light.darkened(0.25)
		button_bg.glow_col = accent
	elif lost:
		button_bg.top_col = Color("cf3c49")
		button_bg.mid_col = Color("961d29")
		button_bg.bot_col = Color("5e0d16")
		button_bg.border_col = Color("f29ca4")
		button_bg.glow_col = Color("e24050")
	else:
		button_bg.top_col = accent_light.lerp(accent, 0.25)
		button_bg.mid_col = accent.darkened(0.18)
		button_bg.bot_col = accent_deep
		button_bg.border_col = accent_light
		button_bg.glow_col = accent
	button_wrap.add_child(button_bg)

	var button := Button.new()
	button.text = text
	button.flat = true
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var empty := StyleBoxEmpty.new()
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(s, empty)
	var txt_col := Color("fff3f4") if lost or secondary else Color("171005")
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(c, txt_col)
	button.pressed.connect(pressed)
	var set_hover := func() -> void:
		button_bg.hovered = button.is_hovered() or button.has_focus()
		button_bg.queue_redraw()
	button.mouse_entered.connect(set_hover)
	button.mouse_exited.connect(set_hover)
	button.focus_entered.connect(set_hover)
	button.focus_exited.connect(set_hover)
	button_wrap.add_child(button)
	return {"wrap": button_wrap, "button": button}


static func layout_title_block(parts: Dictionary, view_size: Vector2, unit: float) -> void:
	var title_w := minf(view_size.x * 0.88, 780.0 * unit)
	var title_h := 88.0 * unit
	var font_sz := maxi(24, roundi(76.0 * unit))

	var title_root: Control = parts["title_root"]
	title_root.position = Vector2((view_size.x - title_w) * 0.5, view_size.y * 0.675)
	title_root.size = Vector2(title_w, 132.0 * unit)

	var title_glow: Label = parts["title_glow"]
	var title_shadow: Label = parts["title_shadow"]
	var title: Label = parts["title"]
	for lbl in [title_glow, title_shadow, title]:
		lbl.size = Vector2(title_w, title_h)
		lbl.add_theme_font_size_override("font_size", font_sz)
	title_shadow.position = Vector2(0, 6.0 * unit)
	title_glow.position = Vector2.ZERO
	title.position = Vector2.ZERO

	var title_mat: ShaderMaterial = parts["title_mat"]
	title_mat.set_shader_parameter("top_y", title_h * 0.14)
	title_mat.set_shader_parameter("text_height", title_h * 0.72)

	var wing_w := 98.0 * unit
	var wing_h := 14.0 * unit
	var wing_y := title_h * 0.5 - wing_h * 0.5
	var measured := Serif.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_sz).x
	var gap := measured * 0.5 + 24.0 * unit

	var wing_left: Control = parts["wing_left"]
	wing_left.size = Vector2(wing_w, wing_h)
	wing_left.position = Vector2(title_w * 0.5 - gap - wing_w, wing_y)

	var wing_right: Control = parts["wing_right"]
	wing_right.size = Vector2(wing_w, wing_h)
	wing_right.position = Vector2(title_w * 0.5 + gap, wing_y)

	var title_slash: ColorRect = parts["title_slash"]
	if title_slash != null:
		title_slash.size = Vector2(measured + 28.0 * unit, maxf(1.5, 1.8 * unit))
		title_slash.position = Vector2((title_w - title_slash.size.x) * 0.5, title_h * 0.5)

	var subtitle: Label = parts["subtitle"]
	subtitle.position = Vector2(0, title_h - 4.0 * unit)
	subtitle.size = Vector2(title_w, 32.0 * unit)
	subtitle.add_theme_font_size_override("font_size", maxi(11, roundi(20.0 * unit)))

	var actions := [{"wrap": parts.button_wrap, "button": parts.button}]
	if parts.has("back"):
		actions.append(parts.back)
	var action_size := Vector2(166.0, 44.0) * unit
	var spacing := 16.0 * unit
	var group_width := actions.size() * action_size.x + (actions.size() - 1) * spacing
	for index in actions.size():
		var action: Dictionary = actions[index]
		action.wrap.size = action_size
		action.wrap.position = Vector2((view_size.x - group_width) * 0.5 + index * (action_size.x + spacing), view_size.y * 0.875)
		action.button.add_theme_font_size_override("font_size", maxi(11, roundi(15.0 * unit)))
