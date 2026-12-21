extends Control

## 卡片上沿的顺位编号与两侧引导细线；只负责表现，不修改规则顺位。
const ACTING_TEXT := Color("efc77d")
const ACTING_LINE := Color("94754a")
const SELF_TEXT := Color("81dbec")
const SELF_LINE := Color("427884")
const OTHER_TEXT := Color("d9c6a2")
const OTHER_LINE := Color("544c43")

var _line_color := OTHER_LINE
var _text_color := OTHER_TEXT
var _follow: Control

func follow(card: Control) -> void:
	_follow = card
	set_process(true)
	_sync_position()

func _process(_delta: float) -> void:
	_sync_position()

func _sync_position() -> void:
	if not is_instance_valid(_follow):
		queue_free()
		return
	global_position = _follow.get_global_rect().position + Vector2(0.0, -30.0)

func apply_state(order_num: int, acting: bool, is_self: bool) -> void:
	z_index = 20
	show_behind_parent = false
	visible = true
	var label := get_node_or_null("Label") as Label
	if label == null:
		return
	label.text = str(order_num)
	tooltip_text = "第%d位" % order_num
	if acting:
		_text_color = ACTING_TEXT
		_line_color = ACTING_LINE
	elif is_self:
		_text_color = SELF_TEXT
		_line_color = SELF_LINE
	else:
		_text_color = OTHER_TEXT
		_line_color = OTHER_LINE
	label.add_theme_color_override("font_color", _text_color)
	queue_redraw()

func _draw() -> void:
	var label := get_node_or_null("Label") as Label
	var w := size.x
	var h := size.y
	if w <= 24.0 or h <= 8.0 or label == null:
		return
	var mid := w * 0.5
	var y_line := floorf(h * 0.52)
	var font := label.get_theme_font("font")
	var font_size := label.get_theme_font_size("font_size")
	var text_w := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x if font != null else 18.0
	var inner := maxf(14.0, text_w * 0.5 + 8.0)
	var left_end := 1.0
	var right_end := w - 1.0
	var drop_y := h - 2.0
	if mid - inner > left_end + 1.0:
		draw_line(Vector2(left_end, y_line), Vector2(mid - inner, y_line), _line_color, 1.0)
		draw_line(Vector2(left_end, y_line), Vector2(left_end, drop_y), _line_color, 1.0)
	if right_end - (mid + inner) > 1.0:
		draw_line(Vector2(mid + inner, y_line), Vector2(right_end, y_line), _line_color, 1.0)
		draw_line(Vector2(right_end, y_line), Vector2(right_end, drop_y), _line_color, 1.0)
	draw_colored_polygon(PackedVector2Array([
		Vector2(mid - 4.0, h - 3.0),
		Vector2(mid + 4.0, h - 3.0),
		Vector2(mid, h + 1.0),
	]), _text_color)
