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
	card.clip_contents = false
	var badge: Control = null
	if card.has_meta("turn_order_overlay"):
		var raw_badge: Variant = card.get_meta("turn_order_overlay")
		if is_instance_valid(raw_badge) and raw_badge is Control:
			badge = raw_badge
	if badge == null:
		badge = Badge.new()
		badge.name = "OrderOverlay_%d" % int(card.get_instance_id())
		badge.size = Vector2(60.0 if is_self else 184.0, 29.0)
		badge.z_index = 500
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# 战板 _ready 期间 tree.current_scene 仍是即将 queue_free 的旧场景，必须挂在卡片所属战板下。
		var root: Control = card.get_parent().get_parent() as Control if card.get_parent() != null else null
		if root == null:
			root = card.get_tree().current_scene as Control
		root.add_child(badge)
		var label := Label.new()
		label.name = "Label"
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_override("font", preload("res://assets/fonts/Cinzel-Bold.ttf"))
		label.add_theme_font_size_override("font_size", 24)
		label.add_theme_color_override("font_color", Color("d9c6a2"))
		badge.add_child(label)
		card.set_meta("turn_order_overlay", badge)
		var cleanup := func() -> void:
			if is_instance_valid(badge):
				badge.queue_free()
		card.tree_exiting.connect(cleanup, CONNECT_ONE_SHOT)
	var source_badge := card.get_node_or_null("Order") as Control
	if source_badge != null:
		source_badge.hide()
	badge.follow(card)
	badge.apply_state(order_num, acting, is_self)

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
