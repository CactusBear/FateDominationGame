extends PanelContainer
## 开局效果折叠摘要栏。
## 保持收起态只占一条克制的居中横幅，点击整行或「展开 ▾」即可查看完整触发效果列表并支持滚轮滚动。

const MAX_LIST_HEIGHT := 260.0
const PANEL_WIDTH := 640.0
const FOLD_TEXT_LEN := 54


static func should_fold_single(text: String) -> bool:
	return text.length() > FOLD_TEXT_LEN or text.contains("\n")


static func should_fold_batch(texts: Array) -> bool:
	var valid := 0
	for raw in texts:
		var t := str(raw).strip_edges()
		if t.is_empty():
			continue
		if should_fold_single(t):
			return true
		valid += 1
	return valid >= 2

var _items: Array[String] = []
var _expanded := false
var _count_label: Label = null
var _toggle_label: Label = null
var _body: VBoxContainer = null
var _scroll: ScrollContainer = null
var _list_box: VBoxContainer = null
var _divider: ColorRect = null


func attach(board: Control) -> void:
	name = "OpeningDigest"
	z_index = 232
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.022, 0.032, 0.058, 0.95)
	sb.border_color = Color(0.84, 0.69, 0.39, 0.92)
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	add_theme_stylebox_override("panel", sb)

	_body = VBoxContainer.new()
	_body.name = "Body"
	_body.add_theme_constant_override("separation", 0)
	add_child(_body)

	var header := HBoxContainer.new()
	header.name = "Header"
	header.custom_minimum_size = Vector2(PANEL_WIDTH, 50)
	header.add_theme_constant_override("separation", 0)
	_body.add_child(header)

	var toggle_btn := Button.new()
	toggle_btn.name = "ToggleBtn"
	toggle_btn.flat = true
	toggle_btn.focus_mode = Control.FOCUS_NONE
	toggle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggle_btn.custom_minimum_size = Vector2(0, 50)
	toggle_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var empty_sb := StyleBoxEmpty.new()
	var hover_sb := StyleBoxFlat.new()
	hover_sb.bg_color = Color(0.7882, 0.6431, 0.3608, 0.10)
	toggle_btn.add_theme_stylebox_override("normal", empty_sb)
	toggle_btn.add_theme_stylebox_override("hover", hover_sb)
	toggle_btn.add_theme_stylebox_override("pressed", hover_sb)
	toggle_btn.add_theme_stylebox_override("focus", empty_sb)
	toggle_btn.pressed.connect(toggle_expanded)
	header.add_child(toggle_btn)

	var h_row := HBoxContainer.new()
	h_row.name = "Row"
	h_row.set_anchors_preset(Control.PRESET_FULL_RECT)
	h_row.offset_left = 22.0
	h_row.offset_right = -14.0
	h_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h_row.add_theme_constant_override("separation", 12)
	toggle_btn.add_child(h_row)

	var accent := ColorRect.new()
	accent.custom_minimum_size = Vector2(3, 20)
	accent.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	accent.color = Color(0.95, 0.82, 0.48, 0.95)
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h_row.add_child(accent)

	_count_label = Label.new()
	_count_label.name = "CountLabel"
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_count_label.clip_text = true
	_count_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count_label.add_theme_font_size_override("font_size", 19)
	_count_label.add_theme_color_override("font_color", Color(0.98, 0.91, 0.72, 1.0))
	h_row.add_child(_count_label)

	_toggle_label = Label.new()
	_toggle_label.name = "ToggleLabel"
	_toggle_label.text = "展开 ▾"
	_toggle_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_toggle_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toggle_label.add_theme_font_size_override("font_size", 13)
	_toggle_label.add_theme_color_override("font_color", Color(0.84, 0.72, 0.46, 0.92))
	h_row.add_child(_toggle_label)

	var close_btn := Button.new()
	close_btn.name = "CloseBtn"
	close_btn.text = "×"
	close_btn.flat = true
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.custom_minimum_size = Vector2(46, 50)
	close_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close_btn.add_theme_font_size_override("font_size", 20)
	close_btn.add_theme_color_override("font_color", Color(0.76, 0.79, 0.86, 0.78))
	close_btn.add_theme_color_override("font_hover_color", Color(1.0, 0.93, 0.74, 1.0))
	close_btn.add_theme_stylebox_override("normal", empty_sb)
	close_btn.add_theme_stylebox_override("hover", hover_sb)
	close_btn.add_theme_stylebox_override("pressed", hover_sb)
	close_btn.add_theme_stylebox_override("focus", empty_sb)
	close_btn.pressed.connect(dismiss)
	header.add_child(close_btn)

	_divider = ColorRect.new()
	_divider.custom_minimum_size = Vector2(PANEL_WIDTH, 1)
	_divider.color = Color(0.7882, 0.6431, 0.3608, 0.34)
	_divider.visible = false
	_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(_divider)

	_scroll = ScrollContainer.new()
	_scroll.name = "DetailScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.visible = false
	_style_thin_scrollbar(_scroll)
	_body.add_child(_scroll)

	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_left", 22)
	pad.add_theme_constant_override("margin_right", 22)
	pad.add_theme_constant_override("margin_top", 12)
	pad.add_theme_constant_override("margin_bottom", 14)
	_scroll.add_child(pad)

	_list_box = VBoxContainer.new()
	_list_box.name = "List"
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 10)
	pad.add_child(_list_box)

	board.add_child(self)
	_reposition(board)


func add_items(texts: Array) -> void:
	var added := false
	for raw in texts:
		for line in str(raw).split("\n"):
			var t := line.strip_edges()
			if t.is_empty() or _items.has(t):
				continue
			_items.append(t)
			_append_item_row(_items.size(), t)
			added = true
	if not added and not visible:
		return
	if _items.is_empty():
		return
	if _items.size() == 1:
		var single := _items[0].replace("\n", " ").strip_edges()
		_count_label.text = (single.substr(0, 26) + "…") if single.length() > 26 else single
	else:
		_count_label.text = "已触发 %d 项效果" % _items.size()
	visible = true
	_sync_layout()


func toggle_expanded() -> void:
	_expanded = not _expanded
	_toggle_label.text = "收起 ▴" if _expanded else "展开 ▾"
	_divider.visible = _expanded
	_scroll.visible = _expanded
	_sync_layout()


func dismiss() -> void:
	_expanded = false
	_items.clear()
	if _list_box != null:
		for ch in _list_box.get_children():
			_list_box.remove_child(ch)
			ch.queue_free()
	_toggle_label.text = "展开 ▾"
	_divider.visible = false
	_scroll.visible = false
	visible = false


func is_expanded() -> bool:
	return _expanded


func item_count() -> int:
	return _items.size()


func _append_item_row(index: int, text: String) -> void:
	if index > 1:
		var sep := ColorRect.new()
		sep.custom_minimum_size = Vector2(0, 1)
		sep.color = Color(0.7882, 0.6431, 0.3608, 0.16)
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_list_box.add_child(sep)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 10)
	var num := Label.new()
	num.text = "%02d" % index
	num.custom_minimum_size = Vector2(24, 0)
	num.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	num.add_theme_font_size_override("font_size", 13)
	num.add_theme_color_override("font_color", Color(0.84, 0.69, 0.39, 0.88))
	row.add_child(num)
	var desc := Label.new()
	desc.text = text
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	desc.add_theme_font_size_override("font_size", 15)
	desc.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84, 0.96))
	row.add_child(desc)
	_list_box.add_child(row)


func _sync_layout() -> void:
	if _expanded:
		var est_h := 26.0
		for text in _items:
			var lines := maxi(1, int(ceil(float(text.length()) / 34.0)))
			est_h += float(lines) * 23.0 + 11.0
		_scroll.custom_minimum_size = Vector2(PANEL_WIDTH, minf(MAX_LIST_HEIGHT, est_h))
	else:
		_scroll.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	reset_size()
	var parent_ctrl := get_parent() as Control
	if parent_ctrl != null:
		_reposition(parent_ctrl)


func _reposition(board: Control) -> void:
	var vp := board.size if board.size.x > 0.0 else Vector2(1920.0, 1080.0)
	position = Vector2(roundf((vp.x - PANEL_WIDTH) * 0.5), roundf(vp.y * 0.42 - 36.0))
	size.x = PANEL_WIDTH


func _style_thin_scrollbar(scroll: ScrollContainer) -> void:
	var vbar := scroll.get_v_scroll_bar()
	if vbar == null:
		return
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.06, 0.08, 0.12, 0.35)
	track.content_margin_left = 2
	track.content_margin_right = 2
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(0.7882, 0.6431, 0.3608, 0.55)
	grab.set_corner_radius_all(2)
	var grab_h := grab.duplicate() as StyleBoxFlat
	grab_h.bg_color = Color(0.95, 0.82, 0.48, 0.82)
	vbar.add_theme_stylebox_override("scroll", track)
	vbar.add_theme_stylebox_override("grabber", grab)
	vbar.add_theme_stylebox_override("grabber_highlight", grab_h)
	vbar.add_theme_stylebox_override("grabber_pressed", grab_h)
	vbar.custom_minimum_size.x = 5
