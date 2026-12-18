extends Control
## 只绘制席位的金框和战果。地图切换交给棋盘，原头像始终留在席位树中。
signal finished

const GOLD := Color("f3d089")
const INK := Color("061021")
const REVEAL_SPEED := 0.5
const OPEN := 0.60
const EMPTY_HOLD := 0.55
const SCORE_HOLD := 2.40

var _strips: Control
var _select: Callable
var _previous: int
var _details: Dictionary
var _player_name: Callable
var _font: Font
var _index := 0
var _elapsed := 0.0
var _started := false
var _portraits: Array[Portrait] = []

func play(strips: Control, select: Callable, previous: int, details: Dictionary, font: Font, player_name: Callable) -> void:
	name = "ScoreReveal"
	z_index = 120
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_strips = strips
	_select = select
	_previous = previous
	_details = details
	_font = font
	_player_name = player_name
	var skip := Button.new()
	skip.name = "Skip"
	skip.text = "跳过"
	skip.theme_type_variation = &"GoldButtonV"
	skip.size = Vector2(150, 58)
	add_child(skip)
	skip.set_anchors_and_offsets_preset(PRESET_TOP_RIGHT, PRESET_MODE_KEEP_SIZE, 44)
	skip.pressed.connect(finished.emit)
	if _strips.get_child_count() > 0:
		_select.call(0)

func _process(delta: float) -> void:
	if is_queued_for_deletion(): return
	if _index >= _strips.get_child_count():
		finished.emit()
		return
	_elapsed += delta
	if _elapsed < OPEN: return
	if not _started:
		_started = true
		_focus_seats(_strips.get_child(_index))
	var time := (_elapsed - OPEN) * REVEAL_SPEED
	if time >= (EMPTY_HOLD if _portraits.is_empty() else SCORE_HOLD):
		_release_seats()
		_index += 1
		_elapsed = 0.0
		_started = false
		if _index < _strips.get_child_count():
			_select.call(_index)
		else:
			finished.emit()
		return
	if _portraits.is_empty(): return
	var step := minf(size.x * 0.26, size.x * 0.9 / _portraits.size())
	for j in _portraits.size():
		var offset := (j - (_portraits.size() - 1) * 0.5) * step
		_portraits[j].animate(time, Vector2(size.x * 0.5 + offset, size.y * 0.45), step)

func _focus_seats(strip: Control) -> void:
	var detail: Dictionary = _details.get(strip.get_meta("area_name"), {})
	var gains: Dictionary = detail.get("score_gained", {})
	for row in ["SeatScroll", "MeleeScroll"]:
		var sc := strip.get_node("Seats/" + row) as ScrollContainer
		for slot in sc.get_node("Row").get_children():
			var avatar := slot.get_node("Seat/Avatar" if row == "SeatScroll" else "Avatar") as Control
			if not avatar.is_visible_in_tree() or not avatar.has_meta("seat_player"): continue
			var pid := int(avatar.get_meta("seat_player"))
			var gain = gains.get(str(pid), 0)
			if float(gain) <= 0: continue
			var effect := Portrait.new()
			add_child(effect)
			effect.setup(avatar, sc, _font, _player_name.call(pid), BaseNumber.display_text(gain))
			_portraits.append(effect)

func _release_seats() -> void:
	for effect in _portraits:
		effect.restore()
		effect.hide()
		effect.queue_free()
	_portraits.clear()

func restore() -> void:
	set_process(false)
	_release_seats()
	hide()
	_select.call(clampi(_previous, -1, _strips.get_child_count() - 1))

class Portrait extends Control:
	var avatar: Control
	var original: Rect2
	var original_scale: Vector2
	var original_z: int
	var start: Vector2
	var start_scale: float
	var caption: Label
	var award: Label
	var time: float
	var ring: float

	func setup(node: Control, sc: Control, font: Font, title: String, score: String) -> void:
		mouse_filter = MOUSE_FILTER_IGNORE
		avatar = node
		original = avatar.get_rect()
		original_scale = avatar.scale
		original_z = avatar.z_index
		var bounds := avatar.get_global_rect()
		var row := sc.get_global_rect()
		# 横向滚出可视区的头像从所在行的最近边缘进入。
		var center := bounds.get_center().clamp(row.position, row.end)
		start = get_parent().get_global_transform().affine_inverse() * center
		start_scale = original.size.x / 312.0
		avatar.top_level = true
		avatar.z_index = 121
		caption = _label(font, title, 30, Vector2(420, 62))
		caption.position = Vector2(-210, 183)
		caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		award = _label(font, "+%s 战果" % score, 42, Vector2(390, 90))
		award.add_theme_color_override("font_color", GOLD)
		award.pivot_offset = award.size * 0.5

	func _label(font: Font, text: String, pixels: int, dimensions: Vector2) -> Label:
		var label := Label.new()
		label.text = text
		label.size = dimensions
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = MOUSE_FILTER_IGNORE
		label.add_theme_font_override("font", font)
		label.add_theme_font_size_override("font_size", pixels)
		label.add_theme_color_override("font_outline_color", INK)
		label.add_theme_constant_override("outline_size", 6)
		add_child(label)
		return label

	func restore() -> void:
		if not is_instance_valid(avatar): return
		avatar.top_level = false
		avatar.z_index = original_z
		avatar.scale = original_scale
		avatar.size = original.size
		avatar.position = original.position

	func animate(t: float, target: Vector2, step: float) -> void:
		if not is_instance_valid(avatar):
			hide()
			return
		time = t
		var back := 1.0 - smoothstep(2.04, 2.36, t)
		ring = smoothstep(0.06, 0.35, t) * back
		var move := smoothstep(0.33, 0.88, t) * back
		position = start.lerp(target, move) - Vector2(0, 80 * sin(PI * move))
		scale = Vector2.ONE * lerpf(start_scale, minf(1.0, step / 455), move)
		avatar.scale = get_global_transform().get_scale() / start_scale
		avatar.global_position = global_position - avatar.size * avatar.scale * 0.5
		caption.modulate.a = move
		award.visible = t > 0.84 and back > 0.0
		if award.visible:
			var u := clampf((t - 0.84) / 0.34, 0.0, 1.0) - 1.0
			award.scale = Vector2.ONE * (1.0 + 2.7 * u * u * u + 1.7 * u * u) * back
			award.position = Vector2(0, 337 + 57 * u * u) - award.pivot_offset
		queue_redraw()

	func _draw() -> void:
		if ring <= 0: return
		var angle := TAU * ring - PI / 2
		for k in 5:
			draw_arc(Vector2.ZERO, 161, -PI / 2, angle, 96, Color(GOLD, 0.09), 36 - 6 * k, true)
		draw_arc(Vector2.ZERO, 161, -PI / 2, angle, 96, GOLD, 7, true)
		draw_arc(Vector2.ZERO, 173, -PI / 2, angle, 96, GOLD, 2, true)
		var shine := Vector2.from_angle(angle + maxf(0, time - 0.35) * 1.8) * 162
		draw_line(shine - Vector2(25, 0), shine + Vector2(25, 0), Color.WHITE, 3, true)
		draw_line(shine - Vector2(0, 25), shine + Vector2(0, 25), Color.WHITE, 3, true)
		for i in 40:
			var u := (time - 0.76 - (i % 7) * 0.04) / 0.86
			if u > 0 and u < 1:
				var point := Vector2.from_angle(i * 2.4) * (175 + u * (60 + i % 6 * 21))
				draw_circle(point - Vector2(0, 44 * u), 5 * (1 - u), GOLD)
		if award.visible:
			draw_set_transform(award.position + award.pivot_offset, 0, award.scale)
			var outline := PackedVector2Array([Vector2(-206,0),Vector2(-160,-54),Vector2(160,-54),Vector2(206,0),Vector2(160,54),Vector2(-160,54),Vector2(-206,0)])
			draw_colored_polygon(outline, INK)
			draw_polyline(outline, GOLD, 3, true)
