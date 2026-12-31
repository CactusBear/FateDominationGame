extends Control

## 通用教学图解浮层外壳：管理翻页、快捷键、遮罩与标题栏，具体布局渲染委托给 rule_diagram_layouts.gd。
## 纯表现层：不读写对局状态、不发对局命令，只消费 tutorial_diagrams.gd 提供的声明式幻灯片数据。

signal closed(completed: bool)

const Layouts = preload("res://scripts/game_scene/tutorial/rule_diagram_layouts.gd")
const BG_DIM := Color(0.012, 0.018, 0.032, 0.86)
const PANEL_BG := Color(0.042, 0.058, 0.105, 0.97)
const GOLD := Color("f3d594")
const DisplayText = preload("res://scripts/game_scene/tutorial/display_text.gd")
const TEXT_SUB := Color("b8c0cf")
const FONT_CN := preload("res://assets/fonts/JiangChengJianRenHei.ttf")
const FONT_LATIN := preload("res://assets/fonts/Cinzel-Bold.ttf")

var _slides: Array = []
var _index := 0
var _finish_label := "完成并继续"
var _allow_skip := true
var _last_canvas_size := Vector2.ZERO

var _panel := PanelContainer.new()
var _badge := Label.new()
var _counter := Label.new()
var _title := Label.new()
var _subtitle := Label.new()
var _canvas := Control.new()
var _footer := Label.new()
var _skip_btn := Button.new()
var _prev_btn := Button.new()
var _next_btn := Button.new()
var _dots := HBoxContainer.new()
var _line_layer: Control

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 260
	_build_shell()
	resized.connect(_rebuild_slide)
	if not _slides.is_empty():
		_rebuild_slide()

func show_slides(slides: Array, finish_label: String = "开始操作", allow_skip: bool = true) -> void:
	_slides = slides.duplicate(true)
	_index = 0
	_finish_label = finish_label
	_allow_skip = allow_skip
	visible = not _slides.is_empty()
	if is_inside_tree() and visible:
		_rebuild_slide()

func hide_overlay() -> void:
	visible = false
	_slides.clear()

func is_active() -> bool:
	return visible and not _slides.is_empty()

func current_index() -> int:
	return _index

func slide_count() -> int:
	return _slides.size()

func next_slide() -> void:
	if _slides.is_empty():
		return
	if _index >= _slides.size() - 1:
		_finish(true)
		return
	_index += 1
	_rebuild_slide()

func prev_slide() -> void:
	if _index <= 0:
		return
	_index -= 1
	_rebuild_slide()

func _finish(completed: bool) -> void:
	visible = false
	_slides.clear()
	closed.emit(completed)

func _build_shell() -> void:
	var dim := ColorRect.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = BG_DIM
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.offset_left = 72.0
	_panel.offset_top = 44.0
	_panel.offset_right = -96.0
	_panel.offset_bottom = -44.0
	_panel.add_theme_stylebox_override("panel", Layouts.box_style(Color("cfa963"), PANEL_BG, 2, 16, 26, 20))
	add_child(_panel)

	var root_box := VBoxContainer.new()
	root_box.add_theme_constant_override("separation", 10)
	_panel.add_child(root_box)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	root_box.add_child(top)

	_badge.add_theme_font_override("font", FONT_CN)
	_badge.add_theme_font_size_override("font_size", 15)
	_badge.add_theme_color_override("font_color", Color("121722"))
	_badge.add_theme_stylebox_override("normal", Layouts.pill_style(GOLD))
	top.add_child(_badge)

	_counter.add_theme_font_override("font", FONT_LATIN)
	_counter.add_theme_font_size_override("font_size", 16)
	_counter.add_theme_color_override("font_color", GOLD)
	top.add_child(_counter)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)

	_skip_btn.custom_minimum_size = Vector2(112, 36)
	_skip_btn.focus_mode = Control.FOCUS_NONE
	_skip_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_skip_btn.add_theme_font_override("font", FONT_CN)
	_skip_btn.add_theme_font_size_override("font_size", 15)
	_skip_btn.add_theme_color_override("font_color", TEXT_SUB)
	_skip_btn.pressed.connect(func() -> void: _finish(_index == _slides.size() - 1))
	top.add_child(_skip_btn)

	_title.add_theme_font_override("font", FONT_CN)
	_title.add_theme_font_size_override("font_size", 28)
	_title.add_theme_color_override("font_color", GOLD)
	root_box.add_child(_title)

	_subtitle.add_theme_font_override("font", FONT_CN)
	_subtitle.add_theme_font_size_override("font_size", 17)
	_subtitle.add_theme_color_override("font_color", TEXT_SUB)
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root_box.add_child(_subtitle)

	var divider := ColorRect.new()
	divider.custom_minimum_size.y = 1.0
	divider.color = Color(0.84, 0.70, 0.42, 0.35)
	root_box.add_child(divider)

	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.clip_contents = false
	root_box.add_child(_canvas)

	_line_layer = _LineOverlay.new()
	_line_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_line_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line_layer.z_index = 5
	_canvas.add_child(_line_layer)

	_footer.add_theme_font_override("font", FONT_CN)
	_footer.add_theme_font_size_override("font_size", 16)
	_footer.add_theme_color_override("font_color", Color("e4d9bf"))
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.add_theme_stylebox_override("normal", Layouts.box_style(Color(0.84, 0.70, 0.42, 0.4), Color(0.11, 0.14, 0.21, 0.9), 1, 8, 14, 8))
	root_box.add_child(_footer)

	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 14)
	nav.alignment = BoxContainer.ALIGNMENT_CENTER
	root_box.add_child(nav)

	_style_nav_button(_prev_btn, false)
	_prev_btn.text = "← 上一页"
	_prev_btn.pressed.connect(prev_slide)
	nav.add_child(_prev_btn)

	var ls := Control.new()
	ls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav.add_child(ls)

	_dots.add_theme_constant_override("separation", 10)
	_dots.alignment = BoxContainer.ALIGNMENT_CENTER
	nav.add_child(_dots)

	var rs := Control.new()
	rs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav.add_child(rs)

	var next_slot := MarginContainer.new()
	next_slot.custom_minimum_size.x = _prev_btn.custom_minimum_size.x
	nav.add_child(next_slot)
	_style_nav_button(_next_btn, true)
	_next_btn.pressed.connect(next_slide)
	next_slot.add_child(_next_btn)

func _rebuild_slide() -> void:
	if _slides.is_empty() or _index < 0 or _index >= _slides.size():
		return
	var slide: Dictionary = _slides[_index]
	_badge.text = str(slide.get("badge", "规则图解"))
	_counter.text = "%d / %d" % [_index + 1, _slides.size()]
	_title.text = DisplayText.format(str(slide.get("title", "")))
	_subtitle.text = DisplayText.format(str(slide.get("subtitle", "")))
	_subtitle.visible = not _subtitle.text.is_empty()
	_footer.text = DisplayText.format(str(slide.get("footer_note", "")))
	_footer.visible = not _footer.text.is_empty()
	var last := _index == _slides.size() - 1
	_skip_btn.visible = _allow_skip or last
	_skip_btn.text = _finish_label if last else "关闭图解"
	_prev_btn.disabled = _index == 0
	_prev_btn.modulate.a = 0.45 if _index == 0 else 1.0
	_next_btn.text = "下一页 →"
	_next_btn.visible = not last
	_rebuild_dots()
	_rebuild_slide_body_only()
	_last_canvas_size = _canvas.size
	_fit_after_layout.call_deferred()

func _fit_after_layout() -> void:
	if not is_inside_tree() or not visible or _slides.is_empty():
		return
	var cur := _canvas.size
	if cur.x > 100.0 and cur.y > 100.0 and cur.distance_squared_to(_last_canvas_size) > 4.0:
		_last_canvas_size = cur
		_rebuild_slide_body_only()

func _rebuild_slide_body_only() -> void:
	if _slides.is_empty() or _index < 0 or _index >= _slides.size():
		return
	_clear_canvas()
	var slide: Dictionary = _slides[_index]
	match str(slide.get("layout", "")):
		"card_anatomy":
			Layouts.render_card_anatomy(_canvas, _line_layer, _canvas_size(), slide)
		"diagram_flow":
			Layouts.render_flow(_canvas, slide)
		"diagram_timeline":
			Layouts.render_timeline(_canvas, slide)
		"diagram_warnings":
			Layouts.render_warnings(_canvas, slide)
		"diagram_board":
			Layouts.render_board(_canvas, slide)
	_line_layer.queue_redraw()

func _clear_canvas() -> void:
	for child in _canvas.get_children():
		if child != _line_layer:
			_canvas.remove_child(child)
			child.queue_free()
	_line_layer.call("set_segments", [])

func _rebuild_dots() -> void:
	for child in _dots.get_children():
		_dots.remove_child(child)
		child.queue_free()
	for i in _slides.size():
		var dot := ColorRect.new()
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.custom_minimum_size = Vector2(28 if i == _index else 10, 10)
		dot.color = GOLD if i == _index else Color(0.55, 0.56, 0.62, 0.55)
		_dots.add_child(dot)

func _canvas_size() -> Vector2:
	var s := _canvas.size
	if s.x > 100.0 and s.y > 100.0:
		return s
	var vp := get_viewport_rect().size
	return Vector2(maxf(960.0, vp.x - 190.0), maxf(460.0, vp.y - 290.0))

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_RIGHT, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			next_slide()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_LEFT:
			prev_slide()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_ESCAPE and _allow_skip:
			_finish(false)
			get_viewport().set_input_as_handled()

func _style_nav_button(btn: Button, primary: bool) -> void:
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(180, 46)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_override("font", FONT_CN)
	btn.add_theme_font_size_override("font_size", 19)
	btn.add_theme_color_override("font_color", Color("121722") if primary else GOLD)
	btn.add_theme_stylebox_override("normal", Layouts.box_style(GOLD, GOLD if primary else Color(0.11, 0.14, 0.22, 0.95), 2, 10, 18, 8))
	btn.add_theme_stylebox_override("hover", Layouts.box_style(Color("fff0c2"), Color("ffe29f") if primary else Color(0.18, 0.22, 0.33, 0.98), 2, 10, 18, 8))
	btn.add_theme_stylebox_override("pressed", Layouts.box_style(GOLD, Color("d8b468") if primary else Color(0.08, 0.10, 0.16, 0.98), 2, 10, 18, 8))

class _LineOverlay extends Control:
	var _segments: Array = []

	func set_segments(segments: Array) -> void:
		_segments = segments
		queue_redraw()

	func _draw() -> void:
		for seg in _segments:
			var r: Rect2 = seg["rect"]
			var from: Vector2 = seg["from"]
			var box: Control = seg.get("box", null)
			if is_instance_valid(box):
				var br := Rect2(get_global_transform_with_canvas().affine_inverse() * box.get_global_transform_with_canvas().origin, box.size)
				var is_left := bool(seg.get("is_left", true))
				from = Vector2(br.end.x if is_left else br.position.x, br.get_center().y)
			var to: Vector2 = seg["to"]
			var color: Color = seg["color"]
			var cid := str(seg["id"])
			var side := str(seg.get("badge_side", "left"))
			draw_rect(r, Color(color.r, color.g, color.b, 0.12), true)
			draw_rect(r, color, false, 3.0)
			var lane_idx := int(seg.get("lane_index", 0))
			var lane_offset := 18.0 + float(lane_idx) * 10.0
			var mid_x := r.position.x - lane_offset if side == "left" else r.end.x + lane_offset
			if side == "left":
				mid_x = maxf(from.x + 8.0, minf(mid_x, to.x - 16.0))
			else:
				mid_x = minf(from.x - 8.0, maxf(mid_x, to.x + 16.0))
			var pts := PackedVector2Array([from, Vector2(mid_x, from.y), Vector2(mid_x, to.y), to])
			draw_polyline(pts, Color(0.0, 0.0, 0.0, 0.65), 5.0, true)
			draw_polyline(pts, color, 2.6, true)
			draw_circle(to, 5.5, color)
			draw_circle(to, 2.4, Color("121722"))
			if not cid.is_empty():
				var bx := r.position.x - 13.0 if side == "left" else r.end.x + 13.0
				var badge_pos := Vector2(bx, r.get_center().y)
				draw_circle(badge_pos, 12.5, Color("121722"))
				draw_circle(badge_pos, 10.5, color)
				draw_string(FONT_LATIN, badge_pos + Vector2(-8.0, 5.0), cid, HORIZONTAL_ALIGNMENT_CENTER, 16.0, 14, Color("121722"))
