extends RefCounted

## 单行文字自适应缩字：宽度取节点当前宽度与布局偏移差中的较大值，避免出框。
static func single_line(label: Label, text: String, base_size: int, min_size: int = 11) -> void:
	if label == null:
		return
	label.text = text
	label.tooltip_text = text
	var avail := maxf(label.size.x, label.offset_right - label.offset_left)
	if avail <= 1.0:
		return
	var font := label.get_theme_font("font")
	if font == null:
		return
	var target := base_size
	while target > min_size and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, target).x > avail:
		target -= 1
	label.add_theme_font_size_override("font_size", target)
