extends Control

signal dismiss
const PAPER := Color("101523")
const GOLD := Color("d7b26e")
const IVORY := Color("fff0c9")
const CARD := Vector2(350, 490)
const CENTER := Vector2(-265, 0)
const SHEET := Rect2(-112, -183, 578, 366)
const Typeset = preload("res://scripts/game_scene/v2/cjk_display_text.gd")
var _face := TextureRect.new()
var _back: Texture2D
var _front: Texture2D
var _copy := Control.new()
var _chapter: Label
var _title: Label
var _reply: Label
var _rule: Label
var _from: Vector2
var _to: Vector2
var _opacity := 0.0
var _remaining := 1.0
var _time := 0.0

func _ready() -> void:
	name = "SituationStage"
	mouse_filter = MOUSE_FILTER_STOP
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_copy.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_copy)
	_chapter = _label("Chapter", -35, -147, 450, 34, 21, GOLD)
	_title = _label("Title", -37, -109, 464, 64, 44, IVORY)
	_reply = _label("Magic", -35, -39, 458, 35, 23, Color("9be7c7"))
	_rule = _label("Rule", -35, 14, 462, 104, 25, Color("ede9dd"))
	_rule.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rule.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_rule.max_lines_visible = 3
	_label("Hint", -35, 127, 458, 32, 18, Color("c4bac0")).text = "点击收起     ·     移至左侧「局势」可再次查看"
	_face.name = "Face"
	_face.mouse_filter = MOUSE_FILTER_IGNORE
	_face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_face.size = CARD
	_face.pivot_offset = CARD * 0.5
	add_child(_face)
	var rim := Panel.new()
	var style := StyleBoxFlat.new()
	style.draw_center = false
	style.border_color = GOLD
	style.set_border_width_all(2)
	rim.add_theme_stylebox_override("panel", style)
	rim.mouse_filter = MOUSE_FILTER_IGNORE
	_face.add_child(rim)
	rim.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

func _label(id: String, x: float, y: float, w: float, h: float, pixels: int, tint: Color) -> Label:
	var text := Label.new()
	text.name = id
	text.mouse_filter = MOUSE_FILTER_IGNORE
	text.position = Vector2(x, y)
	text.size = Vector2(w, h)
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	text.clip_text = true
	text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_theme_font_size_override("font_size", pixels)
	text.add_theme_color_override("font_color", tint)
	_copy.add_child(text)
	return text

func bind(board: Control, view: Dictionary, card: Dictionary) -> void:
	theme = board.theme
	_from = board.get_node("Piles/SituationPile").get_global_rect().get_center()
	_to = board.get_node("SituationRail").get_global_rect().get_center()
	_front = board.get_node("Situation/SituCard/Img").texture
	var back_path := str(card.get("back_image", ""))
	_back = LoadHelper.load_texture(back_path) if not back_path.is_empty() and LoadHelper.texture_exists(back_path) else null
	_chapter.text = "第 %d 回合      /      局 势 揭 示" % view.round
	_title.text = str(card.get("name", "局势"))
	var font := _title.get_theme_font("font")
	var font_size := 44
	while font_size > 24 and font.get_string_size(_title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > _title.size.x:
		font_size -= 2
	_title.add_theme_font_size_override("font_size", font_size)
	_reply.text = "全员回复  %s  点魔力" % BaseNumber.display_text(view.situation_magic) if view.has("situation_magic") else ""
	_rule.text = Typeset.keep_together(str(card.get("description", "")).strip_edges())

func pose(enter: float, leave: float, remaining: float, elapsed: float) -> void:
	_time = elapsed
	_remaining = remaining
	_opacity = smoothstep(0.16, 0.82, enter) * (1.0 - smoothstep(0.0, 0.65, leave))
	var travel := 1.0 - pow(1.0 - enter, 3.0)
	var departure := smoothstep(0, 1, leave)
	var center := size * 0.5
	var pos := _from.lerp(center + CENTER, travel).lerp(_to, departure)
	pos.y -= sin(enter * PI) * 66.0 + sin(leave * PI) * 44.0
	var turn := smoothstep(0.05, 0.82, enter) * PI
	var zoom := lerpf(0.24, 1.0, travel) * lerpf(1.0, 0.13, departure)
	_face.position = pos - CARD * 0.5
	_face.rotation = -0.14 * (1.0 - travel) - 0.12 * sin(leave * PI)
	_face.scale = Vector2(maxf(0.008, absf(cos(turn))), 1.0) * zoom
	_face.texture = _back if _back != null and turn < PI * 0.5 else _front
	_face.modulate.a = smoothstep(0, 0.15, enter) * (1.0 - smoothstep(0.67, 1.0, leave))
	_copy.position = center + Vector2((1.0 - _opacity) * -28, 0)
	_copy.modulate.a = _opacity
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		dismiss.emit()

func _draw() -> void:
	if _opacity <= 0.0: return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.01, 0.016, 0.04, 0.52 * _opacity))
	draw_set_transform(size * 0.5)
	var gold := Color(GOLD, _opacity)
	var quiet := Color(GOLD, 0.38 * _opacity)
	for r in [268.0, 286.0]:
		draw_arc(CENTER, r, 0.0, TAU, 160, quiet, 1.5, true)
	for i in 72:
		var direction := Vector2.from_angle(i * TAU / 72.0 + _time * 0.12)
		draw_line(CENTER + direction * 272.0, CENTER + direction * (284.0 if i % 6 == 0 else 277.0), gold, 1.3, true)
	draw_rect(SHEET, Color(PAPER, _opacity * 0.98))
	draw_rect(SHEET, gold, false, 1.5)
	draw_rect(SHEET.grow(-7.0), quiet, false, 1.0)
	for y in [-176, 176]:
		var p := Vector2(459, y)
		draw_polyline(PackedVector2Array([p + Vector2(-33, 0), p + Vector2(-15, 0), p + Vector2(0, -signi(y) * 15), p + Vector2(0, -signi(y) * 33)]), gold, 2.0, true)
	draw_line(Vector2(-35, 3), Vector2(425, 3), quiet, 1.0)
	draw_line(Vector2(-35, 120), Vector2(425, 120), quiet, 1.0)
	draw_line(Vector2(-35, 120), Vector2(-35 + 460 * _remaining, 120), gold, 2.0)
