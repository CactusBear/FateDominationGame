extends RefCounted
## 出牌动画的视觉辅助函数。与规则、会话和棋盘状态保持独立。

const FLY_SECONDS := 0.56
const FLY_INTERVAL := 0.09
const START_SCALE := 0.72
const PEAK_SCALE := 1.18
const LAND_OVERSHOOT := 1.07
const ARC_HEIGHT_MIN := 96.0
const ARC_HEIGHT_MAX := 195.0
const ARC_HEIGHT_DIST_RATIO := 0.20
const MAX_TILT_DEG := 13.0
const GHOST_INTERVAL := 0.055
const GHOST_LIFE := 0.24
const RIPPLE_SECONDS := 0.36
const LAYER_Z := 78

const ACCENT_REVEALED := Color(0.98, 0.84, 0.44, 0.92)
const ACCENT_CONCEALED := Color(0.46, 0.78, 1.0, 0.86)
const ACCENT_ATTACK := Color(1.0, 0.56, 0.30, 0.92)

var _glow_tex: GradientTexture2D = null


func _emit_landing_sfx(board: Control, sfx_id: String, overrides: Dictionary = {}) -> void:
	if board == null or not is_instance_valid(board) or sfx_id.is_empty():
		return
	var bridge := board.get_node_or_null("BattleSfxBridge")
	if bridge != null and bridge.has_method("emit_anim_landing_sfx"):
		bridge.call("emit_anim_landing_sfx", sfx_id, overrides)
		return
	# 无桥接器时回退到全局 SfxManager（但跳过无 autoload 的孤立节点场景）
	var sfx := board.get_node_or_null("/root/SfxManager")
	if sfx != null and sfx.has_method("play"):
		sfx.call("play", sfx_id, overrides)


func _build_fly_actor(board: Control, slot: Control, card_size: Vector2, accent: Color, is_concealed: bool) -> Control:
	var root := Control.new()
	root.name = "FlyActor"
	root.size = card_size
	root.pivot_offset = card_size * 0.5
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.z_index = LAYER_Z

	# 动态悬空投影
	var shadow := Panel.new()
	shadow.name = "Shadow"
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shadow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shadow.position = Vector2(8.0, 12.0)
	var sh_sb := StyleBoxFlat.new()
	sh_sb.bg_color = Color(0.0, 0.0, 0.0, 0.52)
	sh_sb.set_corner_radius_all(8)
	sh_sb.shadow_color = Color(0.0, 0.0, 0.0, 0.48)
	sh_sb.shadow_size = 18
	shadow.add_theme_stylebox_override("panel", sh_sb)
	root.add_child(shadow)

	# 柔和背部主题色光晕（靠 Backing 不透明底托隔离，绝不透出卡面）
	var glow := TextureRect.new()
	glow.name = "Glow"
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.texture = _glow_tex
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glow.offset_left = -22.0
	glow.offset_top = -22.0
	glow.offset_right = 22.0
	glow.offset_bottom = 22.0
	glow.modulate = Color(accent.r, accent.g, accent.b, 0.28)
	glow.z_index = -1
	root.add_child(glow)

	# 不透明深色卡底托：防止贴图加载中或边缘透明处透出背部光晕
	var backing := Panel.new()
	backing.name = "Backing"
	backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backing.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backing.z_index = 0
	var bk_sb := StyleBoxFlat.new()
	bk_sb.bg_color = Color(0.02, 0.03, 0.05, 1.0)
	bk_sb.set_corner_radius_all(4)
	backing.add_theme_stylebox_override("panel", bk_sb)
	root.add_child(backing)

	# 复用模板卡面贴图（保持明置/卡背/压暗一致）
	var img := TextureRect.new()
	img.name = "Img"
	img.mouse_filter = Control.MOUSE_FILTER_IGNORE
	img.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	img.z_index = 1
	var src_img := slot.get_node_or_null("Img") as TextureRect
	if src_img != null:
		img.texture = src_img.texture
		img.modulate = src_img.modulate
		backing.visible = src_img.texture != null
	root.add_child(img)

	# 细金属高光外框：暗置盖牌走冰蓝契约光，明置走金/炽橙光
	var frame := Panel.new()
	frame.name = "Frame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.z_index = 2
	var fr_sb := StyleBoxFlat.new()
	fr_sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	fr_sb.border_color = Color(accent.r, accent.g, accent.b, 0.90 if not is_concealed else 0.78)
	fr_sb.set_border_width_all(2)
	fr_sb.set_expand_margin_all(1.5)
	fr_sb.set_corner_radius_all(4)
	fr_sb.shadow_color = Color(accent.r, accent.g, accent.b, 0.42)
	fr_sb.shadow_size = 8
	frame.add_theme_stylebox_override("panel", fr_sb)
	root.add_child(frame)

	return root


func _spawn_ghost(layer: Control, tex: Texture2D, center: Vector2, sz: Vector2, sc: float, rot_deg: float, accent: Color) -> void:
	var ghost := TextureRect.new()
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ghost.texture = tex
	ghost.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ghost.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ghost.size = sz
	ghost.pivot_offset = sz * 0.5
	ghost.global_position = center - sz * 0.5
	ghost.scale = Vector2.ONE * (sc * 0.96)
	ghost.rotation_degrees = rot_deg
	ghost.z_index = LAYER_Z - 1
	ghost.modulate = Color(accent.r, accent.g, accent.b, 0.28)
	layer.add_child(ghost)

	var tw := ghost.create_tween()
	tw.set_parallel(true)
	tw.tween_property(ghost, "modulate:a", 0.0, GHOST_LIFE).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(ghost, "scale", Vector2.ONE * (sc * 0.80), GHOST_LIFE).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.chain()
	tw.tween_callback(ghost.queue_free)


func _play_slot_landing_bounce(slot: Control, accent: Color, show_fx: bool) -> void:
	slot.modulate.a = 1.0
	if not show_fx:
		slot.scale = Vector2.ONE
		return
	slot.pivot_offset = slot.size * 0.5
	slot.scale = Vector2(LAND_OVERSHOOT * 1.04, 1.0 / LAND_OVERSHOOT)
	var tw := slot.create_tween()
	tw.tween_property(slot, "scale", Vector2(0.97, 1.03), 0.09).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(slot, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	# 落地瞬间的表面边框闪光脉冲（低填充透明，不遮挡卡面原画）
	var flash := Panel.new()
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.14)
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.92)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(4)
	flash.add_theme_stylebox_override("panel", sb)
	slot.add_child(flash)
	var ftw := flash.create_tween()
	ftw.tween_property(flash, "modulate:a", 0.0, 0.24).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	ftw.tween_callback(flash.queue_free)


func _spawn_landing_fx(layer: Control, center: Vector2, card_size: Vector2, accent: Color) -> void:
	# 落地冲击波圆环半径稍微收紧、线条更利落（避免在卡面中央显得太大太抢眼）
	var base_r := maxf(card_size.x, card_size.y) * 0.48
	_spawn_burst_ring(layer, center, base_r * 0.80, Color(accent.r, accent.g, accent.b, 0.72), RIPPLE_SECONDS)
	_spawn_burst_ring(layer, center, base_r * 1.12, Color(accent.r, accent.g, accent.b, 0.36), RIPPLE_SECONDS * 1.25, 0.06)

	# 落地卡片外廓扩闪框
	var outline := Panel.new()
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outline.size = card_size
	outline.pivot_offset = card_size * 0.5
	outline.global_position = center - card_size * 0.5
	outline.z_index = LAYER_Z + 2
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.95)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	outline.add_theme_stylebox_override("panel", sb)
	layer.add_child(outline)

	var otw := outline.create_tween()
	otw.tween_property(outline, "scale", Vector2(1.24, 1.22), 0.30).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	otw.parallel().tween_property(outline, "modulate:a", 0.0, 0.30).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	otw.chain()
	otw.tween_callback(outline.queue_free)

	# 6 颗轻量星芒微粒向外迸射
	for i in range(6):
		var angle := TAU * float(i) / 6.0 + 0.25
		var dir := Vector2(cos(angle), sin(angle))
		var spark := ColorRect.new()
		spark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		spark.size = Vector2(14.0, 3.0)
		spark.pivot_offset = spark.size * 0.5
		spark.rotation = angle
		spark.color = Color(1.0, 0.96, 0.84, 0.95) if i % 2 == 0 else accent
		spark.global_position = center + dir * (base_r * 0.28) - spark.size * 0.5
		spark.z_index = LAYER_Z + 1
		layer.add_child(spark)

		var dist := base_r * (0.95 if i % 2 == 0 else 0.72)
		var stw := spark.create_tween()
		stw.tween_property(spark, "global_position", center + dir * dist - spark.size * 0.5, 0.28).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		stw.parallel().tween_property(spark, "scale:x", 0.15, 0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		stw.parallel().tween_property(spark, "modulate:a", 0.0, 0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		stw.chain()
		stw.tween_callback(spark.queue_free)


func _spawn_burst_ring(layer: Control, center: Vector2, radius: float, color: Color, duration: float, delay: float = 0.0) -> void:
	var ring := Panel.new()
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var d := maxf(24.0, radius * 2.0)
	ring.size = Vector2(d, d)
	ring.pivot_offset = ring.size * 0.5
	ring.global_position = center - ring.size * 0.5
	ring.scale = Vector2(0.45, 0.45)
	ring.modulate.a = 0.0 if delay > 0.0 else 1.0
	# 落地波纹压在飞牌之后、但保留高于底板的相对层级，且降低填充与边框不透明度
	ring.z_index = LAYER_Z - 1
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	sb.border_color = Color(color.r, color.g, color.b, color.a * 0.85)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(int(ceilf(d * 0.5)))
	ring.add_theme_stylebox_override("panel", sb)
	layer.add_child(ring)

	var tw := ring.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
		tw.tween_property(ring, "modulate:a", 1.0, 0.04)
	tw.tween_property(ring, "scale", Vector2(1.45, 1.45), duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(ring, "modulate:a", 0.0, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.chain()
	tw.tween_callback(ring.queue_free)


func _ensure_textures() -> void:
	if _glow_tex != null:
		return
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 0.85),
		Color(1.0, 1.0, 1.0, 0.34),
		Color(1.0, 1.0, 1.0, 0.0),
	])
	_glow_tex = GradientTexture2D.new()
	_glow_tex.gradient = grad
	_glow_tex.width = 128
	_glow_tex.height = 128
	_glow_tex.fill = GradientTexture2D.FILL_RADIAL
	_glow_tex.fill_from = Vector2(0.5, 0.5)
	_glow_tex.fill_to = Vector2(0.5, 0.0)


func _is_card_concealed(board: Control, card, is_local: bool) -> bool:
	if is_local:
		return bool(board._card_display_concealed(card))
	if card is Dictionary:
		return bool(card.get("concealed", true))
	return bool(card.get("_is_concealed"))


func _card_accent(card, is_concealed: bool) -> Color:
	if is_concealed:
		return ACCENT_CONCEALED
	if card is Dictionary:
		var ctype := str(card.get("type", card.get("card_type", ""))).to_lower()
		var img := str(card.get("image", "")).to_lower()
		if ctype.contains("attack") or img.contains("/attacks/"):
			return ACCENT_ATTACK
	elif card is BaseAttack:
		return ACCENT_ATTACK
	return ACCENT_REVEALED


static func _quad_bezier(p0: Vector2, p1: Vector2, p2: Vector2, t: float) -> Vector2:
	var inv := 1.0 - t
	return inv * inv * p0 + 2.0 * inv * t * p1 + t * t * p2


## 前段轻快腾空、中段短促滞空、末段利落砸落（cubic ease in-out 偏 out）。
static func _ease_flight(raw_t: float) -> float:
	var t := clampf(raw_t, 0.0, 1.0)
	if t < 0.35:
		var u := t / 0.35
		return 0.28 * (1.0 - pow(1.0 - u, 2.0))
	var v := (t - 0.35) / 0.65
	return 0.28 + 0.72 * (1.0 - pow(1.0 - v, 3.0))


## 起手小→空中抬升放大→落位收束至略超 1.0 衔接落地回弹。
static func _flight_scale(raw_t: float) -> float:
	var t := clampf(raw_t, 0.0, 1.0)
	if t < 0.42:
		var u := t / 0.42
		return lerpf(START_SCALE, PEAK_SCALE, 1.0 - pow(1.0 - u, 3.0))
	var v := (t - 0.42) / 0.58
	return lerpf(PEAK_SCALE, 1.0, pow(v, 2.0))
