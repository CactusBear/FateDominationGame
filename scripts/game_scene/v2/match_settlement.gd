extends Control

signal continued
signal return_requested

const StageShader := preload("res://assets/shaders/match_settlement.gdshader")
const CardShader := preload("res://assets/shaders/match_settlement_card.gdshader")
const HaloShader := preload("res://assets/shaders/match_settlement_halo.gdshader")
const SpellShader := preload("res://assets/shaders/match_settlement_spell.gdshader")
const TextShader := preload("res://assets/shaders/match_settlement_text.gdshader")
const Layers := preload("res://scripts/game_scene/v2/match_settlement_layers.gd")
const SettlementUI := preload("res://scripts/game_scene/v2/match_settlement_ui.gd")

const HALO_PAD_UV := 0.14

var _accent: Color
var _accent_light: Color
var _accent_deep: Color
var _aura: Color
var _lost: bool
var _decided: bool
var _age := 0.0

var _stage: TextureRect
var _stage_mat: ShaderMaterial
var _magic_circle: Control
var _vfx_back: Control
var _spell: TextureRect
var _spell_mat: ShaderMaterial
var _card_wrap: Control
var _card_halo: ColorRect
var _halo_mat: ShaderMaterial
var _art: TextureRect
var _card_mat: ShaderMaterial
var _card_frame: Control
var _bottom_veil: Control
var _vfx_front: Control
var _ornate_frame: Control
var _seal_parts: Dictionary = {}
var _title_parts: Dictionary = {}
var _flash: ColorRect

var _cursor_target := Vector2.ZERO
var _cursor := Vector2.ZERO


func setup(view: Dictionary, return_label := "") -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_STOP

	var player: Dictionary = {}
	for candidate in view.get("players", []):
		if candidate.get("id", -2) == view.get("observer", -1):
			player = candidate
			break
	_decided = not player.is_empty() and (view.get("game_over", false) or player.get("is_out", false))
	_lost = _decided and not bool(player.get("is_victory", false))

	var servant: Dictionary = player.get("servant", {})
	var master: Dictionary = player.get("master", {})
	var card_tex := SettlementUI.load_texture(str(servant.get("image", "")))
	if card_tex == null:
		card_tex = SettlementUI.load_texture(str(servant.get("back_image", "")))

	var palette := SettlementUI.build_palette(_lost)
	_accent = palette["accent"]
	_accent_light = palette["accent_light"]
	_accent_deep = palette["accent_deep"]
	_aura = palette["aura"]

	var servant_class := str(player.get("servant_class", "")).strip_edges().to_upper()
	var servant_name := str(servant.get("name", "")).strip_edges()

	_stage = _make_tex(str(master.get("image", "")), TextureRect.STRETCH_KEEP_ASPECT_COVERED)
	if _stage.texture == null:
		var fallback := Image.create(1, 1, false, Image.FORMAT_RGB8)
		fallback.fill(Color("070306") if _lost else Color("060812"))
		_stage.texture = ImageTexture.create_from_image(fallback)
	_stage.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_stage_mat = ShaderMaterial.new()
	_stage_mat.shader = StageShader
	_stage_mat.set_shader_parameter("accent", _accent)
	_stage_mat.set_shader_parameter("accent_deep", _accent_deep)
	_stage_mat.set_shader_parameter("aura", _aura)
	_stage_mat.set_shader_parameter("defeat", _lost)
	_stage.material = _stage_mat

	_magic_circle = Layers.MagicCircle.new()
	_magic_circle.mouse_filter = MOUSE_FILTER_IGNORE
	_magic_circle.accent = _accent
	_magic_circle.accent_light = _accent_light
	_magic_circle.aura = _aura
	_magic_circle.defeat = _lost
	_magic_circle.ring_text = _build_ring_text(servant_class, servant_name)
	add_child(_magic_circle)

	_vfx_back = Layers.ParticleField.new()
	_vfx_back.mouse_filter = MOUSE_FILTER_IGNORE
	_vfx_back.accent = _accent
	_vfx_back.aura = _aura
	_vfx_back.defeat = _lost
	_vfx_back.is_front = false
	add_child(_vfx_back)

	var spells: Array = player.get("command_spells", [])
	if not spells.is_empty():
		_spell = _make_tex(str(spells[0].get("image", "")))
		if _spell.texture != null:
			_spell_mat = ShaderMaterial.new()
			_spell_mat.shader = SpellShader
			_spell_mat.set_shader_parameter("tint", Color("e03a48") if _lost else _accent)
			_spell_mat.set_shader_parameter("defeat", _lost)
			_spell_mat.set_shader_parameter("alpha_mult", 0.30 if _lost else 0.24)
			_spell.material = _spell_mat
		else:
			_spell.queue_free()
			_spell = null

	_card_wrap = Control.new()
	_card_wrap.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_card_wrap)

	_card_halo = ColorRect.new()
	_card_halo.mouse_filter = MOUSE_FILTER_IGNORE
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HaloShader
	_halo_mat.set_shader_parameter("color_inner", Color("c42436") if _lost else _accent)
	_halo_mat.set_shader_parameter("color_outer", Color("5c0c18") if _lost else _aura)
	_halo_mat.set_shader_parameter("pad_uv", HALO_PAD_UV)
	_halo_mat.set_shader_parameter("intensity", 0.34 if _lost else 0.40)
	_card_halo.material = _halo_mat
	_card_wrap.add_child(_card_halo)

	_art = TextureRect.new()
	_art.mouse_filter = MOUSE_FILTER_IGNORE
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_art.texture = card_tex
	_card_mat = ShaderMaterial.new()
	_card_mat.shader = CardShader
	_card_mat.set_shader_parameter("accent", _accent)
	_card_mat.set_shader_parameter("defeat", _lost)
	_art.material = _card_mat
	_card_wrap.add_child(_art)

	_card_frame = Layers.CardFrame.new()
	_card_frame.mouse_filter = MOUSE_FILTER_IGNORE
	_card_frame.accent = _accent
	_card_frame.accent_light = _accent_light
	_card_frame.defeat = _lost
	_card_wrap.add_child(_card_frame)

	_bottom_veil = Layers.BottomVeil.new()
	_bottom_veil.mouse_filter = MOUSE_FILTER_IGNORE
	_bottom_veil.defeat = _lost
	add_child(_bottom_veil)

	_vfx_front = Layers.ParticleField.new()
	_vfx_front.mouse_filter = MOUSE_FILTER_IGNORE
	_vfx_front.accent = _accent
	_vfx_front.aura = _aura
	_vfx_front.defeat = _lost
	_vfx_front.is_front = true
	add_child(_vfx_front)

	_ornate_frame = Layers.OrnateFrame.new()
	_ornate_frame.mouse_filter = MOUSE_FILTER_IGNORE
	_ornate_frame.accent = _accent
	_ornate_frame.accent_light = _accent_light
	_ornate_frame.defeat = _lost
	add_child(_ornate_frame)

	_seal_parts = SettlementUI.build_master_seal(
		self,
		str(player.get("avatar", "")),
		servant_class,
		servant_name,
		palette,
		_lost,
		CardShader
	)
	_title_parts = SettlementUI.build_title_block(
		self,
		_decided,
		_lost,
		palette,
		TextShader,
		dismiss,
		_set_button_hover
	)
	_title_parts.button.text = "查看战果" if view.get("game_over", false) else "继续观战"
	if not return_label.is_empty():
		var back := Button.new()
		back.name = "Return"
		back.text = return_label
		back.theme_type_variation = &"GoldButtonV"
		back.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		back.pressed.connect(_return_pressed)
		add_child(back)
		back.set_anchors_preset(PRESET_TOP_RIGHT)
		_title_parts["back"] = back

	_flash = ColorRect.new()
	_flash.mouse_filter = MOUSE_FILTER_IGNORE
	_flash.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_flash.color = Color("8a1220", 0.72) if _lost else Color(_accent_light, 0.42)
	add_child(_flash)

	resized.connect(_layout)
	_layout()
	_vfx_back.init_particles(68, 1337)
	_vfx_front.init_particles(28, 7331)
	(_title_parts["button"] as Button).grab_focus()
	set_process(true)


func _build_ring_text(servant_class: String, servant_name: String) -> String:
	if _lost:
		return "FINIS FOEDERIS  *  ECLIPSE GRAAL  *  NOX AETERNA  *  "
	var parts := PackedStringArray()
	if not servant_class.is_empty():
		parts.append(servant_class)
	parts.append("SANCTUM GRAAL")
	if not servant_name.is_empty():
		parts.append(servant_name.to_upper())
	parts.append("HOLY GRAIL WAR")
	return "  *  ".join(parts) + "  *  "


func _set_button_hover(value: bool) -> void:
	var bg: Control = _title_parts.get("button_bg")
	if bg != null:
		bg.set("hovered", value)
		bg.queue_redraw()


func _return_pressed() -> void:
	if not is_queued_for_deletion():
		return_requested.emit()
		dismiss()


func dismiss() -> void:
	if is_queued_for_deletion():
		return
	queue_free()
	continued.emit()


func _make_tex(path: String, stretch := TextureRect.STRETCH_KEEP_ASPECT_CENTERED) -> TextureRect:
	var item := TextureRect.new()
	item.mouse_filter = MOUSE_FILTER_IGNORE
	item.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	item.stretch_mode = stretch
	item.texture = SettlementUI.load_texture(path)
	add_child(item)
	return item


func _layout() -> void:
	if size.x <= 1.0 or size.y <= 1.0:
		return
	var unit := minf(size.x / 1280.0, size.y / 720.0)

	_stage_mat.set_shader_parameter("ratio", size.x / maxf(size.y, 1.0))

	var circle_dim := minf(size.y * 0.86, size.x * 0.82)
	_magic_circle.size = Vector2.ONE * circle_dim
	_magic_circle.position = Vector2(size.x * 0.5, size.y * 0.415) - _magic_circle.size * 0.5

	_vfx_back.size = size
	_vfx_front.size = size
	_ornate_frame.size = size

	_bottom_veil.position = Vector2(0.0, size.y * 0.56)
	_bottom_veil.size = Vector2(size.x, size.y * 0.44)

	if _spell != null:
		_spell.size = Vector2(size.y * 0.72, size.y * 0.72)
		_spell.position = Vector2(size.x * 0.5, size.y * 0.39) - _spell.size * 0.5

	var card_h := minf(size.y * 0.545, size.x * 0.72)
	var card_w := card_h * (750.0 / 1050.0)
	_card_wrap.size = Vector2(card_w, card_h)
	_art.size = _card_wrap.size
	_card_frame.size = _card_wrap.size
	var halo_scale := 1.0 / (1.0 - 2.0 * HALO_PAD_UV)
	_card_halo.size = _card_wrap.size * halo_scale
	_card_halo.position = (_card_wrap.size - _card_halo.size) * 0.5
	_card_wrap.pivot_offset = _card_wrap.size * 0.5
	_card_wrap.position = Vector2((size.x - card_w) * 0.5, size.y * 0.365 - card_h * 0.5)

	SettlementUI.layout_master_seal(_seal_parts, size, unit)
	SettlementUI.layout_title_block(_title_parts, size, unit)
	if _title_parts.has("back"):
		var back: Button = _title_parts.back
		back.add_theme_font_size_override("font_size", maxi(14, roundi(17 * unit)))
		back.size = Vector2(148, 44) * unit
		back.position = Vector2(size.x - back.size.x - 32 * unit, 28 * unit)


func _process(delta: float) -> void:
	_age += delta
	var raw_cursor := (get_local_mouse_position() / size.max(Vector2.ONE) - Vector2.ONE * 0.5) * 2.0
	_cursor_target = raw_cursor.clamp(-Vector2.ONE, Vector2.ONE)
	_cursor = _cursor.lerp(_cursor_target, minf(1.0, delta * 6.5))

	if _flash.visible:
		var fa := 1.0 - clampf(_age / (1.15 if _lost else 0.95), 0.0, 1.0)
		_flash.modulate.a = fa * fa
		if fa <= 0.001:
			_flash.visible = false

	_stage_mat.set_shader_parameter("age", _age)
	_stage_mat.set_shader_parameter("parallax", _cursor)

	var circle_in := 1.0 - pow(1.0 - clampf(_age / 1.45, 0.0, 1.0), 3.0)
	_magic_circle.pivot_offset = _magic_circle.size * 0.5
	_magic_circle.scale = Vector2.ONE * lerpf(1.14 if _lost else 0.78, 1.0, circle_in)
	_magic_circle.position = Vector2(size.x * 0.5, size.y * 0.415) - _magic_circle.size * 0.5 - _cursor * Vector2(13.0, 9.0)
	_magic_circle.age = _age
	_magic_circle.queue_redraw()

	if _spell != null:
		_spell.position = Vector2(size.x * 0.5, size.y * 0.39) - _spell.size * 0.5 - _cursor * Vector2(9.0, 6.0)
		var pulse := (0.26 if _lost else 0.22) + 0.08 * sin(_age * 1.15)
		_spell_mat.set_shader_parameter("alpha_mult", pulse * circle_in)

	var card_in := 1.0 - pow(1.0 - clampf(_age / 1.25, 0.0, 1.0), 4.0)
	var base_card_pos := Vector2((size.x - _card_wrap.size.x) * 0.5, size.y * 0.365 - _card_wrap.size.y * 0.5)
	_card_wrap.position = base_card_pos + _cursor * Vector2(11.0, 7.0)
	_card_wrap.position.y += (1.0 - card_in) * (-22.0 if _lost else 38.0)
	_card_wrap.scale = Vector2.ONE * lerpf(1.06 if _lost else 0.90, 1.0, card_in)
	_card_wrap.rotation = deg_to_rad(-1.2 if _lost else 0.0) + _cursor.x * deg_to_rad(1.4)
	_card_mat.set_shader_parameter("age", _age)
	_card_mat.set_shader_parameter("alpha_mult", card_in)
	_card_frame.crack_alpha = smoothstep(0.32, 1.45, _age)
	_card_frame.modulate.a = card_in
	_card_frame.queue_redraw()
	_card_halo.modulate.a = card_in
	_halo_mat.set_shader_parameter("pulse", 0.90 + 0.10 * sin(_age * 1.45))

	_vfx_back.advance(delta)
	_vfx_front.advance(delta)

	var ring: Control = _seal_parts["ring"]
	ring.age = _age
	ring.queue_redraw()
	(_seal_parts["root"] as Control).modulate.a = smoothstep(0.40, 1.08, _age)

	var title_in := smoothstep(0.16, 0.92, _age)
	var unit := minf(size.x / 1280.0, size.y / 720.0)
	(_title_parts["title_root"] as Control).position.y = size.y * 0.675 + (1.0 - title_in) * 18.0 * unit
	(_title_parts["title_glow"] as Control).modulate.a = title_in * 0.85
	(_title_parts["title_shadow"] as Control).modulate.a = title_in
	(_title_parts["title_mat"] as ShaderMaterial).set_shader_parameter("alpha_mult", title_in)
	(_title_parts["wing_left"] as Control).modulate.a = title_in
	(_title_parts["wing_right"] as Control).modulate.a = title_in
	var slash: ColorRect = _title_parts["title_slash"]
	if slash != null:
		slash.modulate.a = smoothstep(0.30, 1.05, _age)
	(_title_parts["subtitle"] as Control).modulate.a = smoothstep(0.36, 1.02, _age)
	(_title_parts["button_wrap"] as Control).modulate.a = smoothstep(0.46, 1.12, _age)
