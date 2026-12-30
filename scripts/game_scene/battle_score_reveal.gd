extends Control
## 棋盘负责卷轴布局，飞行动画从出牌组头像的实际位置开始。
signal finished

const GOLD := Color("f3d089")
const INK := Color("061021")
const REVEAL_SPEED := 0.5
const INTRO := 0.70
const OPEN := 0.60
const EMPTY_HOLD := 0.80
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
var _award_sound_played := false
var _portraits: Array[Portrait] = []

func _play_sfx(sfx_id: String, overrides: Dictionary = {}) -> void:
	var mgr := get_node_or_null("/root/SfxManager")
	if mgr != null and mgr.has_method("play"):
		mgr.call("play", sfx_id, overrides)

func play(strips: Control, select: Callable, previous: int, details: Dictionary, font: Font, player_name: Callable, top_bar: Control) -> void:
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
	skip.text = "跳过动画"
	skip.theme_type_variation = &"GoldButtonV"
	skip.size = Vector2(150, 44)
	add_child(skip)
	skip.set_anchors_and_offsets_preset(PRESET_CENTER_TOP, PRESET_MODE_KEEP_SIZE)
	var top := top_bar.get_global_rect().end.y - global_position.y + 8.0
	skip.offset_top = top
	skip.offset_bottom = top + 44.0
	skip.pressed.connect(func() -> void:
		_play_sfx(SfxIds.UI_CONFIRM_SFX)
		finished.emit()
	)
	_elapsed = -INTRO
	_play_sfx(SfxIds.PHASE_BATTLE, {"volume_db": -2.5})

func _process(delta: float) -> void:
	if is_queued_for_deletion(): return
	if _index >= _strips.get_child_count():
		finished.emit()
		return
	if _elapsed < 0.0:
		_elapsed += delta
		if _elapsed < 0.0: return
		_select.call(0)
	else:
		_elapsed += delta
	if _elapsed < OPEN: return
	if not _started:
		_started = true
		_award_sound_played = false
		_focus_players(_strips.get_child(_index))
		if not _portraits.is_empty():
			_play_sfx(SfxIds.CARD_FLIP, {"volume_db": -2.0})
	var time := (_elapsed - OPEN) * REVEAL_SPEED
	if not _portraits.is_empty() and not _award_sound_played and time > 0.84:
		_award_sound_played = true
		_play_sfx(SfxIds.BUFF_SCORE)
		# 逐区揭晓只播得分提示音；整轮战报的胜负曲与 BGM 在进入战报界面后统一播放。
	if time >= (EMPTY_HOLD if _portraits.is_empty() else SCORE_HOLD):
		_release_portraits()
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

func _focus_players(strip: Control) -> void:
	var detail: Dictionary = _details.get(strip.get_meta("area_name"), {})
	var gains: Dictionary = detail.get("score_gained", {})
	var sources := {}
	for group in strip.get_node("Main/Groups/List").get_children():
		if not group.has_meta("player_id"): continue
		var avatar := group.get_node_or_null("Who/Avatar") as Control
		if avatar != null and avatar.is_visible_in_tree():
			sources[int(group.get_meta("player_id"))] = avatar
	# 侦察等没有出牌组的玩家仅借用席位贴图，在中央淡入。
	var fallback := {}
	for row in ["SeatScroll", "MeleeScroll"]:
		var sc := strip.get_node("Seats/" + row) as ScrollContainer
		for slot in sc.get_node("Row").get_children():
			var avatar := slot.get_node("Seat/Avatar" if row == "SeatScroll" else "Avatar") as Control
			if not avatar.is_visible_in_tree() or not avatar.has_meta("seat_player"): continue
			var pid := int(avatar.get_meta("seat_player"))
			fallback[pid] = avatar
	for key in gains:
		if float(gains[key]) <= 0: continue
		var pid := int(key)
		var effect := Portrait.new()
		add_child(effect)
		effect.setup(sources.get(pid), fallback.get(pid), _font, _player_name.call(pid), BaseNumber.display_text(gains[key]))
		_portraits.append(effect)

func _release_portraits() -> void:
	for effect in _portraits:
		effect.restore()
		effect.hide()
		effect.queue_free()
	_portraits.clear()

func restore() -> void:
	set_process(false)
	_release_portraits()
	hide()
	_select.call(clampi(_previous, -1, _strips.get_child_count() - 1))

class Portrait extends Control:
	var source: Control
	var source_image: TextureRect
	var original_alpha: float
	var start: Vector2
	var start_scale: Vector2
	var caption: Label
	var award: Label
	var time: float
	var ring: float

	func setup(node: Control, fallback: Control, font: Font, title: String, score: String) -> void:
		mouse_filter = MOUSE_FILTER_IGNORE
		source = node
		var origin := node if node != null else fallback
		if origin != null:
			var image := origin.get_node("Img") as TextureRect
			var face := TextureRect.new()
			face.texture = image.texture
			face.material = image.material
			face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			face.stretch_mode = image.stretch_mode
			face.mouse_filter = MOUSE_FILTER_IGNORE
			face.size = Vector2(312, 312)
			face.position = -face.size * 0.5
			add_child(face)
		if source != null:
			source_image = source.get_node("Img")
			original_alpha = source.modulate.a
			source.modulate.a = 0.0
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
		if is_instance_valid(source): source.modulate.a = original_alpha

	func animate(t: float, target: Vector2, step: float) -> void:
		time = t
		var back := 1.0 - smoothstep(2.04, 2.36, t)
		ring = smoothstep(0.06, 0.35, t) * back
		var move := smoothstep(0.33, 0.88, t) * back
		var final_scale := minf(1.0, step / 455)
		# 卷轴与牌组可能仍在移动和缩放，起落点跟随实际贴图，排除头像边框。
		if is_instance_valid(source_image) and source_image.is_inside_tree():
			var local := (get_parent() as Control).get_global_transform().affine_inverse() * source_image.get_global_transform()
			start = local * (source_image.size * 0.5)
			start_scale = Vector2(local.x.length(), local.y.length()) * source_image.size / 312.0
		if start_scale.x > 0.0:
			position = start.lerp(target, move) - Vector2(0, 80 * sin(PI * move))
			scale = start_scale.lerp(Vector2.ONE * final_scale, move)
		else:
			position = target
			scale = Vector2.ONE * final_scale
			modulate.a = smoothstep(0.0, 0.45, t) * back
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
