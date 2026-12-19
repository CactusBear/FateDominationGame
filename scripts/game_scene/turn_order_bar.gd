extends RefCounted

const Badge = preload("res://scripts/game_scene/turn_order_badge.gd")

## 顶部顺位栏辅助：筛选在场玩家、更新上沿编号样式与悬停框。
static func alive_ids(view: Dictionary) -> Array:
	var ids: Array = []
	for player in view.get("players", []):
		if not bool(player.get("is_out", false)):
			ids.append(int(player.id))
	return ids

static func apply_order(card: Control, order_num: int, acting: bool, is_self: bool) -> void:
	var badge := card.get_node_or_null("Order") as Control
	if badge == null:
		badge = Badge.new()
		badge.name = "Order"
		badge.offset_right = card.size.x if card.size.x > 0.0 else (60.0 if is_self else 184.0)
		badge.offset_top = -30.0
		badge.offset_bottom = -1.0
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(badge)
		var label := Label.new()
		label.name = "Label"
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 24)
		badge.add_child(label)
	# 标记有一部分位于卡片上沿之外，必须压在卡片内容与同层装饰之上。
	badge.z_index = 20
	badge.show_behind_parent = false
	badge.visible = true
	if badge.has_method("apply_state"):
		badge.apply_state(order_num, acting, is_self)
	else:
		var label := badge.get_node_or_null("Label") as Label
		if label != null:
			label.text = str(order_num)

static func hover_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.15, 0.22, 0.96)
	sb.set_border_width_all(2)
	sb.border_color = Color(1.0, 0.89, 0.58, 1.0)
	sb.shadow_color = Color(0.95, 0.78, 0.38, 0.72)
	sb.shadow_size = 12
	return sb

static func find_card(rivals: Control, id: int) -> Control:
	for child in rivals.get_children():
		if int(child.get_meta("turn_order_player_id", -1)) == id:
			return child as Control
	return null

static func pin_cards_to(rivals: Control, old_positions: Dictionary) -> void:
	var inv := rivals.get_global_transform().affine_inverse()
	for child in rivals.get_children():
		var card := child as Control
		var id := int(card.get_meta("turn_order_player_id", -1))
		if old_positions.has(id):
			card.position = inv * (old_positions[id] as Vector2)

static func layout_positions(rivals: Control, ids: Array) -> Dictionary:
	var result: Dictionary = {}
	var sep := float(rivals.get_theme_constant("separation"))
	var x := 0.0
	for id in ids:
		var card := find_card(rivals, int(id))
		if card == null:
			continue
		result[int(id)] = Vector2(x, 0.0)
		x += card.size.x + sep
	return result
