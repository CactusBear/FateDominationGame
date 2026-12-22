extends Control

## 教程通用聚光遮罩与浮动引导层：
## - 区分三类矩形：
##   * focus_rects：需要画脉冲金框与指向箭头的「主要可点目标」
##   * lit_rects：仅从暗幕中挖洞留亮、不画金框也不被箭头指向的「辅助阅读区」（如立绘、确认框全文、顺位标题）
##   * pass_rects：允许鼠标点击穿透的区域（默认包含 focus_rects）
## - 支持安全避让顶栏与自定义位置，避免 Toast、引导卡、箭头互相打架。

const DIM := Color(0.012, 0.018, 0.032, 0.72)
const GOLD := Color("f3d594")
const SUCCESS := Color("a8efbd")
const CARD_BG := Color(0.04, 0.06, 0.11, 0.95)
const SUBTEXT := Color("e6e2d8")

signal skip_requested
signal help_toggled

var _focus_rects: Array[Rect2] = []
var _lit_rects: Array[Rect2] = []
var _pass_rects: Array[Rect2] = []
var _hint_title := ""
var _hint_body := ""
var _badge_text := ""
var _show_skip := false
var _show_help := false
var _help_active := false
var _dim_enabled := true
var _show_arrow := true
var _pulse := 0.0
var _feedback_until := 0.0
var _blocked_flash := 0.0
var _toast_is_warn := false
var _card_layout_sig := ""

var _card := PanelContainer.new()
var _badge := Label.new()
var _title_lbl := Label.new()
var _body_lbl := Label.new()
var _skip_btn := Button.new()
var _help_btn := Button.new()
var _toast := PanelContainer.new()
var _toast_lbl := Label.new()
var _card_rect := Rect2()

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_card()
	_build_toast()
	set_process(true)

func _build_card() -> void:
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.z_index = 4
	_card.visible = false
	_card.add_theme_stylebox_override("panel", _panel_style(GOLD, CARD_BG, 2, 12))
	add_child(_card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.add_child(vbox)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(header)

	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge.add_theme_font_size_override("font_size", 15)
	_badge.add_theme_color_override("font_color", Color("121722"))
	_badge.add_theme_stylebox_override("normal", _pill_tag_style(GOLD))
	header.add_child(_badge)

	var header_spacer := Control.new()
	header_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_spacer)

	_help_btn.text = "规则速查"
	_help_btn.focus_mode = Control.FOCUS_NONE
	_help_btn.custom_minimum_size = Vector2(96, 30)
	_help_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_help_btn.add_theme_font_size_override("font_size", 15)
	_help_btn.add_theme_color_override("font_color", GOLD)
	_help_btn.visible = false
	_help_btn.pressed.connect(func() -> void: help_toggled.emit())
	header.add_child(_help_btn)

	_skip_btn.text = "下一步"
	_skip_btn.focus_mode = Control.FOCUS_NONE
	_skip_btn.custom_minimum_size = Vector2(96, 30)
	_skip_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_skip_btn.add_theme_font_size_override("font_size", 15)
	_skip_btn.add_theme_color_override("font_color", Color("fff4d4"))
	_skip_btn.visible = false
	_skip_btn.pressed.connect(func() -> void: skip_requested.emit())
	header.add_child(_skip_btn)

	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title_lbl.custom_minimum_size.x = 280
	_title_lbl.add_theme_font_size_override("font_size", 21)
	_title_lbl.add_theme_color_override("font_color", GOLD)
	vbox.add_child(_title_lbl)

	_body_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.custom_minimum_size.x = 280
	_body_lbl.add_theme_font_size_override("font_size", 18)
	_body_lbl.add_theme_color_override("font_color", SUBTEXT)
	_body_lbl.add_theme_constant_override("line_spacing", 4)
	vbox.add_child(_body_lbl)

func _build_toast() -> void:
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.z_index = 6
	_toast.visible = false
	_toast.add_theme_stylebox_override("panel", _panel_style(SUCCESS, Color(0.035, 0.09, 0.065, 0.95), 2, 10))
	add_child(_toast)

	_toast_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_lbl.add_theme_font_size_override("font_size", 20)
	_toast_lbl.add_theme_color_override("font_color", SUCCESS)
	_toast.add_child(_toast_lbl)

func configure_step(data: Dictionary) -> void:
	_focus_rects = _to_rects(data.get("focus_rects", []))
	_lit_rects = _to_rects(data.get("lit_rects", []))
	_pass_rects = _to_rects(data.get("pass_rects", _focus_rects))
	_badge_text = str(data.get("badge", ""))
	_hint_title = str(data.get("title", ""))
	_hint_body = str(data.get("body", ""))
	_dim_enabled = bool(data.get("dim", not _focus_rects.is_empty()))
	_show_arrow = bool(data.get("show_arrow", true))
	_show_skip = bool(data.get("show_skip", false))
	_skip_btn.text = str(data.get("skip_label", "知道了"))
	_show_help = bool(data.get("show_help", false))
	_help_active = bool(data.get("help_active", false))
	_help_btn.text = "收起速查" if _help_active else "规则速查"
	_sync_card(str(data.get("anchor", "auto")), float(data.get("top_safe", 96.0)), float(data.get("max_width", 680.0)))
	_reposition_toast()
	queue_redraw()

func clear_step() -> void:
	_focus_rects.clear()
	_lit_rects.clear()
	_pass_rects.clear()
	_hint_title = ""
	_hint_body = ""
	_badge_text = ""
	_dim_enabled = false
	_card.visible = false
	_card_rect = Rect2()
	_card_layout_sig = ""
	queue_redraw()

func show_feedback(text: String, duration: float = 1.35) -> void:
	if text.is_empty():
		return
	_toast_is_warn = false
	_toast.add_theme_stylebox_override("panel", _panel_style(SUCCESS, Color(0.035, 0.09, 0.065, 0.95), 2, 10))
	_toast_lbl.add_theme_color_override("font_color", SUCCESS)
	_toast_lbl.text = text
	_toast.visible = true
	_toast.reset_size()
	_reposition_toast()
	_feedback_until = Time.get_ticks_msec() / 1000.0 + duration

func flash_blocked(hint: String = "请先点击金色高亮区域") -> void:
	_blocked_flash = 0.55
	_toast_is_warn = true
	var warn_border := Color("ff8a65")
	_toast.add_theme_stylebox_override("panel", _panel_style(warn_border, Color(0.14, 0.04, 0.04, 0.96), 2, 10))
	_toast_lbl.add_theme_color_override("font_color", Color("ffd0c0"))
	_toast_lbl.text = "⚠ " + hint
	_toast.visible = true
	_toast.reset_size()
	_reposition_toast()
	_feedback_until = Time.get_ticks_msec() / 1000.0 + 1.15
	queue_redraw()

func _reposition_toast() -> void:
	if not _toast.visible:
		return
	var w := maxf(_toast.get_combined_minimum_size().x, 280.0)
	var h := maxf(_toast.get_combined_minimum_size().y, 44.0)
	_toast.size = Vector2(w, h)
	var y := 24.0
	var toast_rect := Rect2(Vector2((size.x - w) * 0.5, y), Vector2(w, h))
	if _card.visible and _card_rect.intersects(toast_rect.grow(8.0)):
		y = _card_rect.end.y + 12.0 if _card_rect.position.y < size.y * 0.45 else maxf(18.0, _card_rect.position.y - h - 14.0)
	_toast.position = Vector2((size.x - w) * 0.5, clampf(y, 16.0, size.y - h - 16.0))

func is_point_allowed(global_point: Vector2) -> bool:
	var local_point := get_global_transform_with_canvas().affine_inverse() * global_point
	if _card.visible and _card.get_rect().has_point(local_point):
		return true
	for rect in _pass_rects:
		if rect.has_point(local_point):
			return true
	return false

func rect_in_overlay(control: Control, pad: float = 0.0) -> Rect2:
	if control == null or not is_instance_valid(control):
		return Rect2()
	var xform := get_global_transform_with_canvas().affine_inverse() * control.get_global_transform_with_canvas()
	var s := control.size
	var pts := [xform * Vector2.ZERO, xform * Vector2(s.x, 0), xform * Vector2(0, s.y), xform * s]
	var rect := Rect2(pts[0], Vector2.ZERO)
	for pt in pts.slice(1):
		rect = rect.expand(pt)
	var expanded := rect.grow(pad)
	var bounds := Rect2(Vector2(4.0, 4.0), Vector2(maxf(2.0, size.x - 8.0), maxf(2.0, size.y - 8.0)))
	return expanded.intersection(bounds)

func _to_rects(items: Array) -> Array[Rect2]:
	var result: Array[Rect2] = []
	for item in items:
		if item is Rect2 and item.size.x > 1.0 and item.size.y > 1.0:
			result.append(item)
	return result

func _sync_card(anchor_mode: String, top_safe: float, max_width: float = 680.0) -> void:
	var visible_now := not _hint_title.is_empty() or not _hint_body.is_empty()
	_card.visible = visible_now
	if not visible_now:
		_card_rect = Rect2()
		_card_layout_sig = ""
		return
	var sig := "%s|%s|%s|%s|%s|%s|%s|%d" % [_badge_text, _hint_title, _hint_body, str(_show_skip), _skip_btn.text, str(_show_help), str(_help_active), int(max_width)]
	if sig != _card_layout_sig:
		_card_layout_sig = sig
		_badge.visible = not _badge_text.is_empty()
		_badge.text = _badge_text
		_title_lbl.visible = not _hint_title.is_empty()
		_title_lbl.text = _hint_title
		_body_lbl.text = _hint_body
		_body_lbl.visible = not _hint_body.is_empty()
		_skip_btn.visible = _show_skip
		_help_btn.visible = _show_help
		var target_w := minf(max_width, size.x - 48.0)
		var inner_w := maxf(240.0, target_w - 36.0)
		_title_lbl.custom_minimum_size.x = inner_w
		_body_lbl.custom_minimum_size.x = inner_w
		_card.custom_minimum_size = Vector2(target_w, 0.0)
		_card.size = Vector2(target_w, 0.0)
		_card.reset_size()
	var card_size := _card.get_combined_minimum_size()
	var min_w := minf(440.0, max_width)
	card_size.x = clampf(maxf(card_size.x, min_w), min_w, minf(max_width, size.x - 48.0))
	if _card.size.distance_squared_to(card_size) > 0.25:
		_card.size = card_size
	var actual_size := Vector2(maxf(_card.size.x, card_size.x), maxf(_card.size.y, card_size.y))
	var pos := _choose_card_position(actual_size, anchor_mode, top_safe)
	pos.x = clampf(pos.x, 24.0, maxf(24.0, size.x - actual_size.x - 24.0))
	pos.y = clampf(pos.y, 16.0, maxf(16.0, size.y - actual_size.y - 16.0))
	if _card.position.distance_squared_to(pos) > 0.25:
		_card.position = pos
	_card_rect = Rect2(pos, actual_size)

func handle_card_button_click(global_point: Vector2) -> bool:
	if not _card.visible:
		return false
	for btn in [_help_btn, _skip_btn]:
		if btn.visible and not btn.disabled and btn.get_global_rect().grow(4.0).has_point(global_point):
			btn.pressed.emit()
			return true
	return false

func _choose_card_position(card_size: Vector2, anchor_mode: String, top_safe: float) -> Vector2:
	var margin := 24.0
	var bottom_safe := size.y - card_size.y - 26.0
	var center_x := clampf((size.x - card_size.x) * 0.5, margin, size.x - card_size.x - margin)
	if anchor_mode == "top":
		return Vector2(center_x, top_safe)
	if anchor_mode == "bottom":
		return Vector2(center_x, bottom_safe)
	if anchor_mode == "top_left":
		return Vector2(margin, top_safe)
	if anchor_mode == "above_focus" and not _focus_rects.is_empty():
		var u := _union(_focus_rects)
		return Vector2(clampf(u.get_center().x - card_size.x * 0.5, margin, size.x - card_size.x - margin), clampf(u.position.y - card_size.y - 44.0, top_safe, bottom_safe))
	if anchor_mode == "below_focus" and not _focus_rects.is_empty():
		var u2 := _union(_focus_rects)
		return Vector2(clampf(u2.get_center().x - card_size.x * 0.5, margin, size.x - card_size.x - margin), clampf(u2.end.y + 40.0, top_safe, bottom_safe))
	if _focus_rects.is_empty():
		return Vector2(center_x, top_safe)
	var union := _union(_focus_rects)
	var avoid: Array[Rect2] = []
	avoid.append_array(_focus_rects)
	avoid.append_array(_lit_rects)
	var focus_cx := union.get_center().x
	var candidates: Array[Vector2] = [
		Vector2(clampf(focus_cx - card_size.x * 0.5, margin, size.x - card_size.x - margin), union.position.y - card_size.y - 30.0),
		Vector2(clampf(focus_cx - card_size.x * 0.5, margin, size.x - card_size.x - margin), union.end.y + 30.0),
		Vector2(union.end.x + 28.0, clampf(union.get_center().y - card_size.y * 0.5, top_safe, bottom_safe)),
		Vector2(union.position.x - card_size.x - 28.0, clampf(union.get_center().y - card_size.y * 0.5, top_safe, bottom_safe)),
		Vector2(center_x, top_safe),
		Vector2(size.x - card_size.x - margin, top_safe),
		Vector2(margin, top_safe),
		Vector2(center_x, bottom_safe),
	]
	for hole in _lit_rects:
		candidates.append(Vector2(hole.end.x + 24.0, clampf(hole.position.y, top_safe, bottom_safe)))
		candidates.append(Vector2(hole.position.x - card_size.x - 24.0, clampf(hole.position.y, top_safe, bottom_safe)))
	var best_pos := candidates[4]
	var best_overlap := INF
	for cand in candidates:
		if cand.x < margin - 1.0 or cand.x + card_size.x > size.x - margin + 1.0:
			continue
		if cand.y < top_safe - 1.0 or cand.y + card_size.y > size.y - margin + 1.0:
			continue
		var r := Rect2(cand, card_size)
		var overlap := 0.0
		for hole in avoid:
			overlap += r.intersection(hole.grow(10.0)).get_area()
		if overlap < best_overlap:
			best_overlap = overlap
			best_pos = cand
			if overlap <= 0.0:
				break
	return best_pos

func _union(rects: Array[Rect2]) -> Rect2:
	var out := rects[0]
	for r in rects.slice(1):
		out = out.merge(r)
	return out

func _process(delta: float) -> void:
	_pulse += delta * 3.4
	if _blocked_flash > 0.0:
		_blocked_flash = maxf(0.0, _blocked_flash - delta)
	if _feedback_until > 0.0 and Time.get_ticks_msec() / 1000.0 >= _feedback_until:
		_feedback_until = 0.0
		_toast.visible = false
	if _dim_enabled or not _focus_rects.is_empty() or _blocked_flash > 0.0:
		queue_redraw()

func _draw() -> void:
	var wave := 0.5 + 0.5 * sin(_pulse)
	if _dim_enabled:
		_draw_dim_cutouts()
	var glow_color := Color(1.0, 0.88, 0.45, 0.55 + 0.45 * wave)
	if _blocked_flash > 0.0:
		glow_color = Color(1.0, 0.55, 0.35, 0.95)
	for rect in _focus_rects:
		var outer := rect.grow(3.0 + 3.0 * wave)
		draw_style_box(_outline_style(Color(glow_color.r, glow_color.g, glow_color.b, glow_color.a * 0.35), 4, 12), outer)
		draw_style_box(_outline_style(glow_color, 3, 10), rect)
	if _show_arrow and _card.visible and not _focus_rects.is_empty():
		_draw_pointer_arrow(wave)

func _draw_dim_cutouts() -> void:
	var holes: Array[Rect2] = []
	holes.append_array(_focus_rects)
	holes.append_array(_lit_rects)
	if _card.visible and _card_rect.size.x > 1.0:
		holes.append(_card_rect.grow(4.0))
	if holes.is_empty():
		draw_rect(Rect2(Vector2.ZERO, size), DIM)
		return
	var xs: Array[float] = [0.0, size.x]
	var ys: Array[float] = [0.0, size.y]
	for hole in holes:
		xs.append(clampf(hole.position.x, 0.0, size.x))
		xs.append(clampf(hole.end.x, 0.0, size.x))
		ys.append(clampf(hole.position.y, 0.0, size.y))
		ys.append(clampf(hole.end.y, 0.0, size.y))
	xs.sort()
	ys.sort()
	var ux := _dedup_coords(xs)
	var uy := _dedup_coords(ys)
	for yi in range(uy.size() - 1):
		var y0 := uy[yi]
		var y1 := uy[yi + 1]
		if y1 - y0 < 0.5:
			continue
		var mid_y := (y0 + y1) * 0.5
		var run_start := -1.0
		for xi in range(ux.size() - 1):
			var x0 := ux[xi]
			var x1 := ux[xi + 1]
			if x1 - x0 < 0.5:
				continue
			var mid := Vector2((x0 + x1) * 0.5, mid_y)
			var inside := false
			for hole in holes:
				if hole.has_point(mid):
					inside = true
					break
			if not inside:
				if run_start < 0.0:
					run_start = x0
			elif run_start >= 0.0:
				draw_rect(Rect2(run_start, y0, x0 - run_start, y1 - y0), DIM)
				run_start = -1.0
		if run_start >= 0.0:
			draw_rect(Rect2(run_start, y0, ux[ux.size() - 1] - run_start, y1 - y0), DIM)

func _dedup_coords(vals: Array[float]) -> Array[float]:
	var out: Array[float] = []
	for v in vals:
		if out.is_empty() or absf(v - out[out.size() - 1]) >= 0.5:
			out.append(v)
	return out

func _draw_pointer_arrow(wave: float) -> void:
	var target := _focus_rects[0]
	if _focus_rects.size() > 1:
		var card_center := _card_rect.get_center()
		var best_dist := INF
		for r in _focus_rects:
			var d := card_center.distance_squared_to(r.get_center())
			if d < best_dist:
				best_dist = d
				target = r
	var bounce := 5.0 * sin(_pulse * 1.4)
	var tip: Vector2
	var dir: Vector2
	if _card_rect.end.y <= target.position.y:
		tip = Vector2(clampf(_card_rect.get_center().x, target.position.x + 20.0, target.end.x - 20.0), target.position.y - 6.0 - bounce)
		dir = Vector2(0, 1)
	elif _card_rect.position.y >= target.end.y:
		tip = Vector2(clampf(_card_rect.get_center().x, target.position.x + 20.0, target.end.x - 20.0), target.end.y + 6.0 + bounce)
		dir = Vector2(0, -1)
	elif _card_rect.end.x <= target.position.x:
		tip = Vector2(target.position.x - 6.0 - bounce, clampf(_card_rect.get_center().y, target.position.y + 20.0, target.end.y - 20.0))
		dir = Vector2(1, 0)
	else:
		tip = Vector2(target.end.x + 6.0 + bounce, clampf(_card_rect.get_center().y, target.position.y + 20.0, target.end.y - 20.0))
		dir = Vector2(-1, 0)
	var perp := Vector2(-dir.y, dir.x)
	var pts := PackedVector2Array([
		tip,
		tip - dir * 16.0 + perp * 11.0,
		tip - dir * 12.0,
		tip - dir * 16.0 - perp * 11.0,
	])
	draw_colored_polygon(pts, Color(GOLD.r, GOLD.g, GOLD.b, 0.78 + 0.22 * wave))

static func _panel_style(border: Color, bg: Color, width: int, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	return style

static func _pill_tag_style(bg: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(6)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style

static func _outline_style(border: Color, width: int, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1.0, 0.88, 0.45, 0.035)
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	return style
