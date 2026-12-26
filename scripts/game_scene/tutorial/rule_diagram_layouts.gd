extends RefCounted

## 教学图解渲染器：把 declaration 幻灯片渲染到 canvas 容器上。
## 只负责构建各类图解控件（实卡叠加标注、流程、时间线、警示网格、版图与威力六步），不持有状态。

const BOX_BG := Color(0.068, 0.092, 0.155, 0.94)
const GOLD := Color("f3d594")
const DisplayText = preload("res://scripts/game_scene/tutorial/display_text.gd")
const TEXT_MAIN := Color("f0ece2")
const FONT_CN := preload("res://assets/fonts/JiangChengJianRenHei.ttf")
const FONT_LATIN := preload("res://assets/fonts/Cinzel-Bold.ttf")

static func box_style(border: Color, bg: Color, width: int, radius: int, pad_x: int, pad_y: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(radius)
	s.content_margin_left = pad_x
	s.content_margin_right = pad_x
	s.content_margin_top = pad_y
	s.content_margin_bottom = pad_y
	return s

static func pill_style(bg: Color) -> StyleBoxFlat:
	return box_style(bg, bg, 0, 6, 10, 3)

static func render_card_anatomy(canvas: Control, line_layer: Control, canvas_size: Vector2, slide: Dictionary) -> void:
	var cards: Array = slide.get("cards", [])
	if cards.is_empty():
		return
	var count := cards.size()
	var gap := 28.0
	var col_w := (canvas_size.x - gap * float(count - 1)) / float(count)
	var segments: Array = []

	for ci in count:
		var spec: Dictionary = cards[ci]
		var col_x := float(ci) * (col_w + gap)
		var callouts: Array = spec.get("callouts", [])
		var left_items: Array = []
		var right_items: Array = []
		for co in callouts:
			if str(co.get("side", "right")) == "left":
				left_items.append(co)
			else:
				right_items.append(co)

		var img_path := str(spec.get("image", ""))
		var tex: Texture2D = LoadHelper.load_texture(img_path) if not img_path.is_empty() else null
		var ratio := 750.0 / 1050.0
		if tex != null and tex.get_height() > 0:
			ratio = float(tex.get_width()) / float(tex.get_height())

		var has_left := not left_items.is_empty()
		var has_right := not right_items.is_empty()
		var card_max_h := canvas_size.y - 34.0
		var side_w := 0.0
		if has_left and has_right:
			side_w = clampf((col_w - 390.0) * 0.48, 220.0, 280.0)
		elif has_left or has_right:
			side_w = clampf(col_w * 0.44, 240.0, 400.0)
		var avail_card_w := col_w - (side_w + 46.0 if has_left else 0.0) - (side_w + 46.0 if has_right else 0.0)
		var card_h := minf(card_max_h, avail_card_w / maxf(0.2, ratio))
		var card_w := card_h * ratio
		var block_w := card_w + (side_w + 46.0 if has_left else 0.0) + (side_w + 46.0 if has_right else 0.0)
		var block_x := col_x + (col_w - block_w) * 0.5
		var card_x := block_x + (side_w + 46.0 if has_left else 0.0)
		var card_y := 6.0 + maxf(0.0, (card_max_h - card_h) * 0.5)
		var card_rect := Rect2(Vector2(card_x, card_y), Vector2(card_w, card_h))

		var frame := Panel.new()
		frame.position = card_rect.position - Vector2(3, 3)
		frame.size = card_rect.size + Vector2(6, 6)
		frame.add_theme_stylebox_override("panel", box_style(Color("c9a45c"), Color("0a0e17"), 2, 8, 0, 0))
		canvas.add_child(frame)

		var img := TextureRect.new()
		img.position = card_rect.position
		img.size = card_rect.size
		img.texture = tex
		img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		canvas.add_child(img)

		var caption := Label.new()
		caption.text = DisplayText.format(str(spec.get("caption", "")))
		caption.position = Vector2(card_x - 20.0, card_rect.end.y + 6.0)
		caption.size = Vector2(card_w + 40.0, 24.0)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.add_theme_font_override("font", FONT_CN)
		caption.add_theme_font_size_override("font_size", 14)
		caption.add_theme_color_override("font_color", GOLD)
		canvas.add_child(caption)

		_place_callout_column(canvas, left_items, block_x, side_w, canvas_size.y - 26.0, card_rect, true, segments)
		_place_callout_column(canvas, right_items, card_rect.end.x + 46.0, side_w, canvas_size.y - 26.0, card_rect, false, segments)

	canvas.move_child(line_layer, canvas.get_child_count() - 1)
	line_layer.call("set_segments", segments)
	# VBoxContainer 排布在下一帧完成，延迟重绘保证折线起点贴合说明框真实边缘
	line_layer.call_deferred("queue_redraw")

static func _place_callout_column(canvas: Control, items: Array, col_x: float, col_w: float, max_h: float, card_rect: Rect2, is_left: bool, segments: Array) -> void:
	if items.is_empty():
		return
	var ordered := items.duplicate()
	ordered.sort_custom(func(a, b): return float(a.rect[1]) < float(b.rect[1]))
	var gap := 14.0
	var count := ordered.size()
	var col_vbox := VBoxContainer.new()
	col_vbox.position = Vector2(col_x, 0.0)
	col_vbox.size = Vector2(col_w, max_h)
	col_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	col_vbox.add_theme_constant_override("separation", int(gap))
	canvas.add_child(col_vbox)
	var boxes: Array[Control] = []
	for co in ordered:
		var box := _make_callout_box(co, col_w)
		box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		col_vbox.add_child(box)
		boxes.append(box)
	for i in count:
		var co: Dictionary = ordered[i]
		var nr: Array = co.get("rect", [0, 0, 1, 1])
		var target := Rect2(
			card_rect.position.x + float(nr[0]) * card_rect.size.x,
			card_rect.position.y + float(nr[1]) * card_rect.size.y,
			float(nr[2]) * card_rect.size.x,
			float(nr[3]) * card_rect.size.y
		)
		var color := Color(str(co.get("color", "f3d594")))
		var anchor_to := Vector2(target.position.x if is_left else target.end.x, target.get_center().y)
		segments.append({
			"rect": target, "from": anchor_to, "to": anchor_to,
			"color": color, "id": str(co.get("id", "")),
			"badge_side": "left" if is_left else "right",
			"box": boxes[i],
			"is_left": is_left,
			"lane_index": i,
		})

static func _make_callout_box(co: Dictionary, width: float) -> PanelContainer:
	var color := Color(str(co.get("color", "f3d594")))
	var box := PanelContainer.new()
	box.custom_minimum_size = Vector2(width, 0.0)
	box.size_flags_horizontal = Control.SIZE_FILL
	box.add_theme_stylebox_override("panel", box_style(color, BOX_BG, 2, 10, 12, 9))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	box.add_child(vb)
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	vb.add_child(hdr)
	var num := Label.new()
	num.text = str(co.get("id", "•"))
	num.add_theme_font_override("font", FONT_LATIN)
	num.add_theme_font_size_override("font_size", 14)
	num.add_theme_color_override("font_color", Color("101520"))
	num.add_theme_stylebox_override("normal", pill_style(color))
	hdr.add_child(num)
	var t := Label.new()
	t.text = DisplayText.format(str(co.get("title", "")))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_theme_font_override("font", FONT_CN)
	t.add_theme_font_size_override("font_size", 16)
	t.add_theme_color_override("font_color", color)
	hdr.add_child(t)
	var body := Label.new()
	body.text = DisplayText.format(str(co.get("text", "")))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size.x = maxf(120.0, width - 26.0)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_font_override("font", FONT_CN)
	body.add_theme_font_size_override("font_size", 15)
	body.add_theme_color_override("font_color", TEXT_MAIN)
	body.add_theme_constant_override("line_spacing", 3)
	vb.add_child(body)
	return box

static func render_flow(canvas: Control, slide: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_top = 34.0
	row.offset_bottom = -34.0
	row.add_theme_constant_override("separation", 18)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	canvas.add_child(row)
	var steps: Array = slide.get("flow_steps", [])
	for i in steps.size():
		var st: Dictionary = steps[i]
		var color := Color(str(st.get("color", "f3d594")))
		var card := _info_card(color, Vector2(220.0, 420.0), 22, 28)
		card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(card)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 20)
		vb.alignment = BoxContainer.ALIGNMENT_CENTER
		card.add_child(vb)
		vb.add_child(_pill_label("STEP " + str(st.get("step", str(i + 1))), color, FONT_LATIN, 16))
		vb.add_child(_label(str(st.get("name", "")), color, 32, HORIZONTAL_ALIGNMENT_CENTER))
		vb.add_child(_body_label(str(st.get("desc", "")), 20, HORIZONTAL_ALIGNMENT_CENTER, 12))
		if i < steps.size() - 1:
			var arrow := _label("➜", GOLD, 32, HORIZONTAL_ALIGNMENT_CENTER)
			arrow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			row.add_child(arrow)

static func render_timeline(canvas: Control, slide: Dictionary) -> void:
	var vb := VBoxContainer.new()
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.offset_top = 18.0
	vb.offset_bottom = -10.0
	vb.add_theme_constant_override("separation", 24)
	canvas.add_child(vb)
	var tl_row := HBoxContainer.new()
	tl_row.add_theme_constant_override("separation", 12)
	tl_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(tl_row)
	var nodes: Array = slide.get("timeline", [])
	for i in nodes.size():
		var item: Dictionary = nodes[i]
		var color := Color(str(item.get("color", "f3d594")))
		var card := _info_card(color, Vector2.ZERO, 16, 22)
		card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		card.custom_minimum_size.y = 300.0
		tl_row.add_child(card)
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 16)
		cv.alignment = BoxContainer.ALIGNMENT_CENTER
		card.add_child(cv)
		cv.add_child(_pill_label(str(item.get("tag", "")), color, FONT_CN, 18))
		cv.add_child(_label(str(item.get("label", "")), color, 26, HORIZONTAL_ALIGNMENT_CENTER))
		cv.add_child(_body_label(str(item.get("desc", "")), 19, HORIZONTAL_ALIGNMENT_CENTER, 10))
		if i < nodes.size() - 1:
			var arrow := _label("▶", GOLD, 22, HORIZONTAL_ALIGNMENT_CENTER)
			arrow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			tl_row.add_child(arrow)

	var callout_row := HBoxContainer.new()
	callout_row.add_theme_constant_override("separation", 20)
	vb.add_child(callout_row)
	for co in slide.get("callouts", []):
		var color := Color(str(co.get("color", "f3d594")))
		var box := _info_card(color, Vector2.ZERO, 20, 16)
		box.add_theme_stylebox_override("panel", box_style(color, Color(0.08, 0.10, 0.16, 0.95), 2, 12, 20, 16))
		callout_row.add_child(box)
		var bvb := VBoxContainer.new()
		bvb.add_theme_constant_override("separation", 8)
		box.add_child(bvb)
		bvb.add_child(_label("◆ " + str(co.get("title", "")), color, 20))
		bvb.add_child(_body_label(str(co.get("text", "")), 17, HORIZONTAL_ALIGNMENT_LEFT, 5))

static func render_warnings(canvas: Control, slide: Dictionary) -> void:
	var grid := GridContainer.new()
	grid.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	grid.offset_top = 12.0
	grid.offset_bottom = -8.0
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 20)
	grid.add_theme_constant_override("v_separation", 16)
	canvas.add_child(grid)
	for item in slide.get("warnings", []):
		var color := Color(str(item.get("color", "f3d594")))
		var card := _info_card(color, Vector2.ZERO, 18, 14)
		card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		grid.add_child(card)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 12)
		vb.alignment = BoxContainer.ALIGNMENT_CENTER
		card.add_child(vb)
		var hdr := HBoxContainer.new()
		hdr.add_theme_constant_override("separation", 10)
		vb.add_child(hdr)
		hdr.add_child(_pill_label(str(item.get("icon", "!")), color, FONT_LATIN, 16))
		hdr.add_child(_label(str(item.get("title", "")), color, 23))
		var desc := _body_label(str(item.get("text", "")), 19, HORIZONTAL_ALIGNMENT_LEFT, 7)
		vb.add_child(desc)

static func render_board(canvas: Control, slide: Dictionary) -> void:
	var vb := VBoxContainer.new()
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.offset_top = 12.0
	vb.offset_bottom = -8.0
	vb.add_theme_constant_override("separation", 22)
	canvas.add_child(vb)
	vb.add_child(_label("◆ 四个地点与单向移动路线（魔术工房 → 深山町耗 1 魔力 → 新都耗 2 魔力 → 侦察耗 2 魔力，跨区费用累加）", GOLD, 19))
	var area_row := HBoxContainer.new()
	area_row.add_theme_constant_override("separation", 12)
	area_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(area_row)
	var areas: Array = slide.get("areas", [])
	for i in areas.size():
		var ar: Dictionary = areas[i]
		var color := Color(str(ar.get("color", "f3d594")))
		var card := _info_card(color, Vector2.ZERO, 18, 22)
		card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		card.custom_minimum_size.y = 330.0
		area_row.add_child(card)
		var av := VBoxContainer.new()
		av.add_theme_constant_override("separation", 16)
		av.alignment = BoxContainer.ALIGNMENT_CENTER
		card.add_child(av)
		av.add_child(_pill_label(str(ar.get("tag", "")), color, FONT_CN, 17))
		av.add_child(_label(str(ar.get("name", "")), color, 30, HORIZONTAL_ALIGNMENT_CENTER))
		av.add_child(_body_label(str(ar.get("desc", "")), 20, HORIZONTAL_ALIGNMENT_CENTER, 10))
		if i < areas.size() - 1:
			var arr := _label("➜\n1" if i == 0 else "➜\n2", Color("6fe09a"), 20, HORIZONTAL_ALIGNMENT_CENTER)
			arr.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			area_row.add_child(arr)

	var pw_panel := PanelContainer.new()
	pw_panel.add_theme_stylebox_override("panel", box_style(Color("c496ff"), Color(0.08, 0.08, 0.14, 0.96), 2, 12, 18, 14))
	vb.add_child(pw_panel)
	var pvb := VBoxContainer.new()
	pvb.add_theme_constant_override("separation", 10)
	pw_panel.add_child(pvb)
	pvb.add_child(_label("◆ 威力结算六步顺序（发生冲突时严格按此顺序）", Color("c496ff"), 19))
	var pgrid := GridContainer.new()
	pgrid.columns = 3
	pgrid.add_theme_constant_override("h_separation", 18)
	pgrid.add_theme_constant_override("v_separation", 10)
	pvb.add_child(pgrid)
	for step_text in slide.get("power_steps", []):
		var lbl := _label(str(step_text), TEXT_MAIN, 17)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_stylebox_override("normal", box_style(Color(0.77, 0.59, 1.0, 0.35), Color(0.11, 0.12, 0.20, 0.9), 1, 8, 12, 8))
		pgrid.add_child(lbl)

static func _info_card(color: Color, min_sz: Vector2, pad_x: int, pad_y: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = min_sz
	card.add_theme_stylebox_override("panel", box_style(color, BOX_BG, 2, 12, pad_x, pad_y))
	return card

static func _pill_label(text: String, color: Color, font: Font, font_size: int) -> Label:
	var lbl := Label.new()
	lbl.text = DisplayText.format(text)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_override("font", font)
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", Color("121722"))
	lbl.add_theme_stylebox_override("normal", pill_style(color))
	return lbl

static func _label(text: String, color: Color, font_size: int, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var lbl := Label.new()
	lbl.text = DisplayText.format(text)
	lbl.horizontal_alignment = align
	lbl.add_theme_font_override("font", FONT_CN)
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	return lbl

static func _body_label(text: String, font_size: int, align: HorizontalAlignment, spacing: int) -> Label:
	var lbl := _label(text, TEXT_MAIN, font_size, align)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_constant_override("line_spacing", spacing)
	return lbl
