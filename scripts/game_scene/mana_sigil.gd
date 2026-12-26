extends Control

## 区间和素材由场景显式声明；只展示资源，不参与游戏规则。
@export var thresholds: PackedInt32Array
@export var textures: Array[Texture2D]
@export var colors: PackedColorArray
@export var color_values: PackedFloat32Array
@export var glow_bands: PackedInt32Array
@export var transition_seconds := 0.42
@export var wipe_softness := 0.09
@export var wipe_sweep_strength := 1.15
@export var number_font: Font
@export var number_width_ratio := 0.42
@export var minimum_number_size := 8
@export var negative_number_color := Color(0.65, 0.16, 0.20)

var value := 0
var band := -1
var _tween: Tween
var _hue := 0.0
var _saturation := 0.0
var _brightness := 1.0
var _shown_value := 0

func _ensure_local_materials() -> void:
	# 玩家卡由模板 duplicate，两个图层的着色参数必须在首次写入前独立。
	for layer in [$Image, $Previous]:
		if layer.material != null:
			layer.material = layer.material.duplicate()

func _ready() -> void:
	resized.connect(_on_resized)
	get_node("Number").add_theme_font_override("font", number_font)
	_on_resized()

func _on_resized() -> void:
	pivot_offset = size * 0.5
	var label := get_node("Number") as Label
	label.pivot_offset = label.size * 0.5
	_resize_number()

func _resize_number() -> void:
	var label := get_node("Number") as Label
	if number_font == null:
		return
	var width := maxf(1.0, minf(size.x, size.y) * number_width_ratio)
	var font_size := maxi(minimum_number_size, int(minf(size.x, size.y) * 0.29))
	var exact := str(value)
	while font_size > minimum_number_size and number_font.get_string_size(exact, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
		font_size -= 1
	var shown := exact
	if number_font.get_string_size(exact, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
		var negative := value < 0
		var prefix := "-" if negative else ""
		var suffix := "-" if negative else "+"
		shown = prefix + "0" + suffix
		# 从十进制字符串求安全边界，避免 abs(INT64_MIN) 和数值乘法溢出。
		for digits in range(1, exact.trim_prefix("-").length()):
			var candidate := prefix + "9".repeat(digits) + suffix
			if number_font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
				break
			shown = candidate
		while font_size > 1 and number_font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
			font_size -= 1
	label.add_theme_font_size_override("font_size", font_size)
	label.text = shown
	label.add_theme_color_override("font_color", negative_number_color if value < 0 else Color.from_hsv(wrapf(_hue, 0.0, 1.0), _saturation, _brightness).lightened(0.65))

func set_value(amount: int, _limit: int) -> void:
	if band >= 0 and value == amount:
		return
	value = amount
	tooltip_text = str(amount)
	if is_wiping():
		_resize_number()
		return
	_show_value()


func _show_value() -> void:
	var amount := value
	var old_band := band
	var next_band := -1
	for i in thresholds.size():
		if amount >= thresholds[i]:
			next_band = i
	if next_band < 0 and not thresholds.is_empty():
		next_band = 0
	if next_band < 0 or next_band >= textures.size() or next_band >= colors.size():
		_resize_number()
		return
	var image := get_node("Image") as TextureRect
	var previous := get_node("Previous") as TextureRect
	var label := get_node("Number") as Label
	var old_tint := Color.from_hsv(wrapf(_hue, 0.0, 1.0), _saturation, _brightness)
	var old_texture := image.texture
	var first := old_band < 0
	if first:
		_ensure_local_materials()
	var increasing := amount > _shown_value
	_shown_value = amount
	band = next_band
	var target := color_for_value(amount)
	_hue = target.h
	_saturation = target.s
	_brightness = target.v
	_resize_number()
	if first or not is_inside_tree():
		image.texture = textures[next_band]
		_apply_static_state(target, next_band)
		return
	# 魔力变化时触发方向性划像转场：Previous 保留旧图旧色从划像切线退场，Image 携带扫光划入。
	var dir := Vector2(0.45, -0.89) if increasing else Vector2(-0.45, 0.89)
	var sweep_col := Color(0.74, 0.98, 1.0) if increasing else Color(1.0, 0.42, 0.36)
	previous.texture = old_texture if old_texture != null else textures[clampi(old_band, 0, textures.size() - 1)]
	previous.modulate.a = 1.0
	_configure_wipe_material(previous.material as ShaderMaterial, old_tint, glow_bands.has(old_band), 2, 0.0, dir, wipe_sweep_strength * 0.6, sweep_col)
	image.texture = textures[next_band]
	image.modulate.a = 1.0
	_configure_wipe_material(image.material as ShaderMaterial, target, glow_bands.has(next_band), 1, 0.0, dir, wipe_sweep_strength, sweep_col)
	pivot_offset = size * 0.5
	label.pivot_offset = label.size * 0.5
	scale = Vector2.ONE
	label.scale = Vector2.ONE
	var peak_scale := Vector2(1.16, 1.16) if increasing else Vector2(0.90, 0.90)
	var num_peak := Vector2(1.24, 1.24) if increasing else Vector2(0.86, 0.86)
	var up_sec := transition_seconds * 0.34
	var down_sec := transition_seconds * 0.66
	_tween = create_tween().set_parallel(true)
	_tween.tween_method(_step_wipe, 0.0, 1.0, transition_seconds).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_property(self, "scale", peak_scale, up_sec).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "scale", Vector2.ONE, down_sec).set_delay(up_sec).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_property(label, "scale", num_peak, up_sec).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(label, "scale", Vector2.ONE, down_sec).set_delay(up_sec).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.finished.connect(_finish_wipe)

func is_wiping() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()

func _apply_static_state(tint: Color, target_band: int) -> void:
	var image := get_node("Image") as TextureRect
	var previous := get_node("Previous") as TextureRect
	var label := get_node("Number") as Label
	image.modulate.a = 1.0
	previous.modulate.a = 0.0
	previous.texture = null
	scale = Vector2.ONE
	label.scale = Vector2.ONE
	_configure_wipe_material(image.material as ShaderMaterial, tint, glow_bands.has(target_band), 0, 1.0, Vector2(0.45, -0.89), 0.0, Color.WHITE)
	_configure_wipe_material(previous.material as ShaderMaterial, tint, false, 0, 1.0, Vector2(0.45, -0.89), 0.0, Color.WHITE)

func _configure_wipe_material(mat: ShaderMaterial, tint: Color, breathing: bool, mode: int, progress: float, dir: Vector2, strength: float, sweep_col: Color) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("breathing", breathing)
	mat.set_shader_parameter("wipe_mode", mode)
	mat.set_shader_parameter("wipe_progress", progress)
	mat.set_shader_parameter("wipe_dir", dir)
	mat.set_shader_parameter("wipe_softness", wipe_softness)
	mat.set_shader_parameter("sweep_strength", strength)
	mat.set_shader_parameter("sweep_color", sweep_col)

func _step_wipe(progress: float) -> void:
	var image_mat := (get_node("Image") as TextureRect).material as ShaderMaterial
	var prev_mat := (get_node("Previous") as TextureRect).material as ShaderMaterial
	if image_mat != null:
		image_mat.set_shader_parameter("wipe_progress", progress)
	if prev_mat != null:
		prev_mat.set_shader_parameter("wipe_progress", progress)

func _finish_wipe() -> void:
	_tween = null
	var tint := Color.from_hsv(wrapf(_hue, 0.0, 1.0), _saturation, _brightness)
	_apply_static_state(tint, band)
	# 将划像期间的多次刷新合并为最后一个值，再从当前完整图案过渡。
	if value != _shown_value:
		_show_value()

## 配色锚点独立于素材档位，正魔力在彩色锚点之间连续插值。
func color_for_value(amount: float) -> Color:
	if color_values.size() != colors.size() or colors.size() < 2:
		return colors[band] if band >= 0 and band < colors.size() else Color.WHITE
	if amount <= color_values[0]:
		return colors[0]
	if amount <= color_values[1]:
		return colors[1]
	for i in range(2, color_values.size()):
		if amount <= color_values[i]:
			var t := inverse_lerp(color_values[i - 1], color_values[i], amount)
			var a := colors[i - 1]
			var b := colors[i]
			var hue := a.h + wrapf(b.h - a.h, -0.5, 0.5) * t
			return Color.from_hsv(wrapf(hue, 0.0, 1.0), lerpf(a.s, b.s, t), lerpf(a.v, b.v, t))
	return colors[-1]
