extends Control
## 战报上层的本地展示。只发出播放结束信号，不提交确认。
signal finished

const GOLD := Color("f3d089")
const INK := Color("061021")
const OPEN := 0.60
const EMPTY_HOLD := 0.55
const SCORE_HOLD := 2.40

var _maps: Array[Dictionary] = []
var _index := 0
var _elapsed := 0.0
var _title: Label
var _subtitle: Label
var _font: Font

func play(view: Dictionary, image_for: Callable, latin: Dictionary, font: Font, mask: Material) -> void:
	name = "ScoreReveal"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_font = font
	var people := {}
	for player in view.get("players", []):
		people[int(player.id)] = player
	for area in view.get("areas", []):
		var key := str(area.name)
		var path: String = image_for.call(_maps.size())
		var detail: Dictionary = view.get("battle_result", {}).get(key, {})
		var seats: Array[Control] = []
		var count := 0
		for pid in detail.get("players", []):
			var gain = detail.get("score_gained", {}).get(str(pid), 0)
			var person: Dictionary = people.get(int(pid), {})
			var portrait := Portrait.new()
			add_child(portrait)
			var caption := str(person.get("master", {}).get("name", person.get("player_name", "P%d" % pid)))
			var score := "+%s 战果" % BaseNumber.display_text(gain)
			portrait.setup(_texture(person.get("avatar", "")), mask,
				_label(portrait, caption, 30), _label(portrait, score, 42), float(gain) > 0)
			seats.append(portrait)
			if portrait.earned:
				count += 1
		_maps.append({"title":key, "latin":latin.get(key, ""), "image":_texture(path), "seats":seats, "count":count})
	_title = _label(self, "", 58)
	_subtitle = _label(self, "", 22)
	_subtitle.add_theme_color_override("font_color", GOLD)
	var skip := Button.new()
	skip.name = "Skip"
	skip.text = "跳过"
	skip.theme_type_variation = &"GoldButtonV"
	skip.size = Vector2(150, 58)
	add_child(skip)
	skip.set_anchors_and_offsets_preset(PRESET_TOP_RIGHT, PRESET_MODE_KEEP_SIZE, 44)
	skip.pressed.connect(finished.emit)
	_layout()

func _texture(path: String) -> Texture2D:
	return LoadHelper.load_texture(path) if not path.is_empty() and LoadHelper.texture_exists(path) else null

func _label(parent: Control, caption: String, pixels: int) -> Label:
	var label := Label.new()
	label.text = caption
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", _font)
	label.add_theme_font_size_override("font_size", pixels)
	label.add_theme_color_override("font_outline_color", INK)
	label.add_theme_constant_override("outline_size", 6)
	parent.add_child(label)
	return label

func _process(delta: float) -> void:
	if is_queued_for_deletion(): return
	_elapsed += delta
	if _index < _maps.size():
		var hold := SCORE_HOLD if _maps[_index].count > 0 else EMPTY_HOLD
		if _elapsed >= OPEN + hold:
			_elapsed -= OPEN + hold
			_index += 1
	if _index == _maps.size() and _elapsed >= OPEN:
		finished.emit()
		return
	_layout()
	queue_redraw()

## 展开时从上一张卷轴移交宽度，首尾从窄条阵列展开、收回。
func _strip(i: int) -> Rect2:
	var t := smoothstep(0.0, OPEN, _elapsed)
	var narrow := minf(size.x * 0.05, size.x * 0.5 / _maps.size())
	var spare := size.x * 0.975 - narrow * _maps.size()
	var origin := size.x * 0.0125 + narrow * i
	for previous in [_index - 1, _index]:
		var width := spare * (t if previous == _index else 1.0 - t)
		if previous < 0 or previous >= _maps.size():
			origin += width * 0.5
		elif previous < i:
			origin += width
		elif previous == i:
			narrow += width
	return Rect2(origin, size.y * 0.028, narrow, size.y * 0.944)

func _focus() -> float:
	var t := _elapsed - OPEN
	return smoothstep(0.33, 0.88, t) * (1.0 - smoothstep(2.04, 2.36, t))

func _layout() -> void:
	_title.visible = _index < _maps.size() and _elapsed > OPEN * 0.45
	_subtitle.visible = _title.visible
	for i in _maps.size():
		var area := _maps[i]
		var rect := _strip(i)
		if i == _index:
			_title.text = area.title
			_subtitle.text = area.latin
			for label in [_title, _subtitle]:
				label.size = Vector2(rect.size.x, 80)
				label.position = Vector2(rect.position.x, size.y * (0.1 if label == _title else 0.165) - 40)
				label.modulate.a = smoothstep(0.45, 1.0, _elapsed / OPEN)
		var slot := 0
		var seats: Array = area.seats
		for j in seats.size():
			var seat: Portrait = seats[j]
			seat.visible = i == _index and _elapsed > OPEN * 0.48
			if not seat.visible: continue
			var gap := minf(rect.size.x / (seats.size() + 1), size.x * 0.19)
			var start := Vector2(rect.position.x + gap * (j + 1), size.y * 0.78)
			var step := minf(size.x * 0.26, rect.size.x / maxi(1, area.count))
			var target := Vector2(size.x * 0.5 + (slot - (area.count - 1) * 0.5) * step, size.y * 0.45)
			seat.animate(_elapsed - OPEN, start, target, gap, step, _focus() if area.count > 0 else 0.0)
			if seat.earned: slot += 1

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), INK)
	for i in _maps.size():
		var rect := _strip(i)
		var image: Texture2D = _maps[i].image
		var open := smoothstep(0.05, 0.55, rect.size.x / size.x)
		if image:
			var ratio := rect.size / image.get_size()
			var crop := rect.size / maxf(ratio.x, ratio.y)
			var source := Rect2((image.get_size() - crop) * 0.5, crop)
			draw_texture_rect_region(image, rect, source, Color(1, 1, 1, lerpf(0.33, 0.92, open)))
		if open < 0.5:
			var caption: String = _maps[i].title
			for j in caption.length():
				var pos := Vector2(rect.position.x, size.y * 0.5 + (j - caption.length() * 0.5) * 56 + 42)
				draw_string(_font, pos, caption[j], HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 35, GOLD)
		if i == _index and _maps[i].count > 0:
			draw_rect(rect, Color(INK, 0.42 * _focus()))
		draw_rect(rect, GOLD.darkened(0.45 * (1.0 - open)), false, 2.0)

class Portrait extends Control:
	var earned: bool
	var caption: Label
	var award: Label
	var time: float
	var ring: float

	func setup(texture: Texture2D, mask: Material, title: Label, score: Label, positive: bool) -> void:
		earned = positive
		caption = title
		award = score
		mouse_filter = MOUSE_FILTER_IGNORE
		var avatar := TextureRect.new()
		avatar.texture = texture
		avatar.material = mask
		avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		avatar.position = Vector2(-156, -156)
		avatar.size = Vector2(312, 312)
		avatar.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(avatar)
		caption.position = Vector2(-210, 183)
		caption.size = Vector2(420, 62)
		caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		award.add_theme_color_override("font_color", GOLD)
		award.size = Vector2(390, 90)
		award.pivot_offset = award.size * 0.5
		hide()

	func animate(t: float, start: Vector2, target: Vector2, gap: float, step: float, focus: float) -> void:
		time = t
		var back := 1.0 - smoothstep(2.04, 2.36, t)
		ring = smoothstep(0.06, 0.35, t) * back if earned else 0.0
		var move := focus if earned else 0.0
		position = start.lerp(target, move) - Vector2(0, 80 * sin(PI * move))
		scale = Vector2.ONE * lerpf(minf(0.35, gap / 470), minf(1.0, step / 455), move)
		modulate.a = smoothstep(-0.31, 0.0, t) * (1.0 if earned else 1.0 - focus)
		caption.pivot_offset = caption.size * 0.5
		caption.scale = Vector2.ONE * lerpf(minf(2.15, gap / (430 * scale.x)), 1.0, move)
		award.visible = earned and t > 0.84 and back > 0.0
		if award.visible:
			var u := clampf((t - 0.84) / 0.34, 0.0, 1.0) - 1.0
			award.scale = Vector2.ONE * (1.0 + 2.7 * u * u * u + 1.7 * u * u) * back
			award.position = Vector2(0, 337 + 57 * u * u) - award.pivot_offset
		queue_redraw()

	func _draw() -> void:
		draw_circle(Vector2.ZERO, 159, INK)
		draw_arc(Vector2.ZERO, 158, 0, TAU, 96, Color.LIGHT_STEEL_BLUE, 6, true)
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
