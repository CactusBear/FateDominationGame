extends RefCounted
## 仅装饰缩略图，不改贴图本身、交互或放大图。
static func inactive(card) -> bool:
	if card is Dictionary:
		return card.get("visible", false) and card.get("inactive", false)
	return card is BaseCard and card._relate_buff != null and not card._relate_buff._is_active

static func sync(slot: Control, show_frame: bool) -> void:
	var face := slot.get_node_or_null("Frame") as Control
	if face == null:
		face = slot
	var overlay := face.get_node_or_null("InactiveOverlay") as Panel
	if overlay != null:
		overlay.visible = show_frame
		return
	if not show_frame:
		return
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.045, 0.045, 0.045, 0.70)
	style.border_color = Color("505050")
	style.set_border_width_all(5)
	style.set_corner_radius_all(3)
	overlay = Panel.new()
	overlay.name = "InactiveOverlay"
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_theme_stylebox_override("panel", style)
	face.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
