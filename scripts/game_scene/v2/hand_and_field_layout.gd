extends RefCounted
## 杀戮尖塔式手牌交互 + 解放中场整块出牌区面积。
## 规则：
## 1. 手牌在底部收起，悬停或选中后抬升。
## 2. 鼠标悬浮哪张牌，仅该牌上提并轻微放大摆正，其余手牌原位不动。
## 3. 不能打出的手牌不可被选中（点击给轻提示，不进入出牌组）。
## 4. 已选中的手牌保持上提（+34px）。
## 5. 选中的白色边框常亮不闪光（不加入 _breathing 呼吸队列）。
## 6. 发动效果按钮不再靠悬浮才滑出：只要该牌有当前可发动的手动效果就常驻显示在牌顶。

const InactiveFrame = preload("res://scripts/game_scene/inactive_card_frame.gd")

const HAND_CARD_GAP := 16.0
const ZONE_CARD_GAP := 10.0
const HAND_BASE_BOTTOM_MARGIN := 14.0
const HAND_HOVER_LIFT := 44.0
const HAND_SELECTED_LIFT := 34.0
const HAND_HOVER_SCALE := 1.16
const HAND_FAN_MAX_DEG := 5.5
const HAND_LERP_SPEED := 18.0


static func layout_group(board: Control, entries: Array, template: String, left: float, right: float, group: String) -> void:
	if entries.is_empty():
		return
	var tpl_node := board._tpl.get_node(template) as Control
	var card_size: Vector2 = tpl_node.size
	var ordered: Array = []
	var groups_by_key: Dictionary = {}
	for entry: Dictionary in entries:
		var card = entry.card
		var visual: Dictionary = board._held_visual_data(card)
		var key: Array = [entry.kind, visual.name, visual.image, visual.back_image, visual.concealed, visual.cost, visual.power, InactiveFrame.inactive(card)]
		var signature := JSON.stringify(key)
		if not groups_by_key.has(signature):
			groups_by_key[signature] = []
			ordered.append(signature)
		groups_by_key[signature].append(entry)

	var arranged: Array = []
	var gaps: Array[float] = []
	var base_step := card_size.x + (HAND_CARD_GAP if group == "hand" else ZONE_CARD_GAP)
	for signature in ordered:
		var matching: Array = groups_by_key[signature]
		for i in range(matching.size()):
			if not arranged.is_empty():
				gaps.append(card_size.x * board.HELD_STACK_GAP_RATIO if group == "zone" and i > 0 else base_step)
			var item: Dictionary = matching[i].duplicate()
			item["stack_count"] = matching.size() if group == "zone" and i == 0 else 0
			item["stack_rep"] = (group != "zone") or (i == 0)
			arranged.append(item)

	var available := maxf(card_size.x, right - left)
	var natural_span := 0.0
	for g in gaps:
		natural_span += g
	var factor := minf(1.0, maxf(0.0, available - card_size.x) / natural_span) if natural_span > 0.0 else 1.0
	var total_w := card_size.x + natural_span * factor
	var x := left + (available - total_w) * 0.5
	var count := arranged.size()
	var mid := float(count - 1) * 0.5

	for i in range(count):
		if i > 0:
			x += gaps[i - 1] * factor
		var entry: Dictionary = arranged[i]
		var slot: Control = board._held_slot(entry.card, template)
		var norm := (float(i) - mid) / maxf(1.0, mid) if count > 1 else 0.0
		var angle := deg_to_rad(norm * HAND_FAN_MAX_DEG) if group == "hand" and count > 2 else 0.0
		var arc_drop := (norm * norm) * 10.0 if group == "hand" and count > 2 else 0.0
		var base_y := board.size.y - card_size.y - HAND_BASE_BOTTOM_MARGIN + arc_drop
		if group == "hand":
			base_y = board.size.y - board.HELD_VISIBLE_HEIGHT + arc_drop
		var rest := Vector2(x, base_y)
		slot.pivot_offset = Vector2(card_size.x * 0.5, card_size.y * 0.85) if group == "hand" else Vector2(card_size.x * 0.5, card_size.y * 0.5)
		if not slot.has_meta("rest_position"):
			slot.position = rest
			slot.rotation = angle
		slot.set_meta("rest_position", rest)
		slot.set_meta("rest_rotation", angle)
		slot.set_meta("rest_order", i + (100 if group == "hand" else 0))
		slot.set_meta("held_group", group)
		slot.set_meta("held_entry", entry)
		slot.set_meta("stack_rep", bool(entry.get("stack_rep", true)))
		var unpublished := false
		if board.network_session != null:
			unpublished = group == "zone" and board._network_presenter.card_unpublished(entry.card)
		else:
			unpublished = group == "zone" and not MatchViewBuilder.card_face_visible(entry.card, false)
		board._bind_hand_card(slot, entry.card, entry.kind, entry.count, true, unpublished)
		var badge := slot.get_node("StackCount") as Label
		badge.visible = entry.stack_count > 1
		badge.text = "x%d" % entry.stack_count if badge.visible else ""


static func update_held_cards(board: Control, delta: float) -> void:
	var hand: Control = board._hand
	var hovered := board.get_viewport().gui_get_hovered_control()
	var slots := hand.get_children()
	var actions: Dictionary = board._source.read_actions() if board._source != null else {}
	var group: Dictionary = board._read_group_preview()
	var selected_ids: Array = group.get("cards", [])
	var sig: String = board._held_playable_signature(actions, group)
	if str(hand.get_meta("playable_sig", "")) != sig:
		hand.set_meta("playable_sig", sig)
		for slot: Control in slots:
			if slot.has_meta("card"):
				var c = board._meta_or(slot, "card", null)
				slot.set_meta("manual_effects", board._manual_effects_of(c, actions))
				slot.set_meta("held_playable", board._held_card_playable(c, actions, group))

	# 与原版一致，技能牌按静止位置从右向左绘制，手牌始终在技能牌上层。
	var ordered := slots.duplicate()
	ordered.sort_custom(func(a: Control, b: Control) -> bool:
		var ah: bool = a.get_meta("held_group", "") == "hand"
		var bh: bool = b.get_meta("held_group", "") == "hand"
		if ah != bh:
			return bh
		return a.get_meta("rest_position", Vector2.ZERO).x > b.get_meta("rest_position", Vector2.ZERO).x
	)
	var hovered_slot: Control = null
	var over_hand := false
	var mouse := hand.get_local_mouse_position()
	for slot: Control in ordered:
		hand.move_child(slot, -1)
		if hovered == slot or (hovered != null and slot.is_ancestor_of(hovered)):
			# 直接指向常驻发动按钮时不要把它随牌抬走。从牌面移到按钮时保持已抬起的姿态。
			var button := slot.get_node_or_null("EffectButton")
			var over_button := button != null and (hovered == button or button.is_ancestor_of(hovered))
			if not over_button or slot.get_meta("held_hovered", false):
				hovered_slot = slot
		if slot.get_meta("held_group", "") == "hand":
			var rest: Vector2 = slot.get_meta("rest_position")
			over_hand = over_hand or Rect2(rest, slot.size).has_point(mouse)
	if hovered_slot != null:
		hand.move_child(hovered_slot, -1)
		over_hand = over_hand or hovered_slot.get_meta("held_group", "") == "hand"
	board._hand_drawer_open = move_toward(board._hand_drawer_open, 1.0 if over_hand and not board._native_modal_visible() else 0.0, delta * 8.0)

	var weight := 1.0 if delta <= 0.0 else (1.0 - exp(-HAND_LERP_SPEED * delta))
	var input_available: bool = board._held_input_available()
	for slot: Control in ordered:
		if not slot.has_meta("rest_position"):
			continue
		var card = slot.get_meta("card")
		var card_id: int = board._held_action_card_id(card)
		var is_selected := selected_ids.has(card_id)
		var playable: bool = bool(slot.get_meta("held_playable", false)) and input_available
		var manual_available: bool = board._can_resume_effect_from(slot) or (input_available and not (slot.get_meta("manual_effects", []) as Array).is_empty())
		var is_over := slot == hovered_slot
		var stack_rep := bool(slot.get_meta("stack_rep", true))
		sync_affordance_frames(board, slot, playable, manual_available, is_selected)
		# 同名叠放的附带物（如宝石 x10）仅最前端代表卡（或当前悬停卡）常驻显示发动按钮，避免 10 个按钮横向叠成错位金条
		var show_effect_btn: bool = manual_available and (stack_rep or is_over or bool(board._can_resume_effect_from(slot)))
		update_always_on_effect_button(board, slot, show_effect_btn)

		var frame := slot.get_node_or_null("Frame") as Control
		if frame != null:
			# 不可打出也无手动效果时轻微压暗提示不可选
			frame.modulate = Color.WHITE if (playable or manual_available or is_selected or not input_available) else Color(0.66, 0.68, 0.74, 0.94)

		slot.set_meta("held_hovered", is_over)
		var rest: Vector2 = slot.get_meta("rest_position")
		var rest_rot := float(slot.get_meta("rest_rotation", 0.0))
		var target := rest
		var target_rot := rest_rot
		var target_scale := Vector2.ONE
		var is_hand: bool = slot.get_meta("held_group", "") == "hand"
		if is_hand:
			var opened: float = 1.0 if is_selected else board._hand_drawer_open
			target.y -= maxf(0.0, slot.size.y - float(board.HELD_VISIBLE_HEIGHT) - 8.0) * opened
		if is_over and (not is_hand or mouse.y < board.size.y - HAND_HOVER_LIFT - 16.0):
			target.y -= HAND_HOVER_LIFT
			target_rot = 0.0
			target_scale = Vector2.ONE * HAND_HOVER_SCALE
		elif is_selected:
			target.y -= HAND_SELECTED_LIFT
			target_rot = rest_rot * 0.35
		slot.position = slot.position.lerp(target, weight)
		slot.rotation = lerp_angle(slot.rotation, target_rot, weight)
		slot.scale = slot.scale.lerp(target_scale, weight)
	(board._ops.get_node("PlayButton") as Button).disabled = not board._can_confirm_held_cards()


static func sync_affordance_frames(board: Control, node: Control, playable: bool, manual_available: bool, selected: bool) -> void:
	var play_frame := node.get_node("Breath") as Panel
	var play_style := board._meta_or(play_frame, "selected_outline" if selected else "available_outline", null) as StyleBox
	if play_style != null and play_frame.get_theme_stylebox("panel") != play_style:
		play_frame.add_theme_stylebox_override("panel", play_style)
	node.get_node("Selected").hide()
	play_frame.visible = playable or selected
	if selected:
		# 选中的白色框不要闪光：移出呼吸列表，固定不透明度 1.0
		board._breathing.erase(play_frame)
		play_frame.modulate.a = 1.0
	elif play_frame.visible and not board._breathing.has(play_frame):
		board._breathe(play_frame)

	var effect_selected: bool = board._held_effect_intent_selected(node)
	var effect_frame := node.get_node("EffectBreath") as Panel
	var effect_style := board._meta_or(effect_frame, "selected_outline" if effect_selected else "available_outline", null) as StyleBox
	if effect_style != null and effect_frame.get_theme_stylebox("panel") != effect_style:
		effect_frame.add_theme_stylebox_override("panel", effect_style)
	effect_frame.visible = manual_available or effect_selected
	if effect_selected:
		board._breathing.erase(effect_frame)
		effect_frame.modulate.a = 1.0
	elif effect_frame.visible and not board._breathing.has(effect_frame):
		board._breathe(effect_frame)


static func update_always_on_effect_button(_board: Control, slot: Control, manual_available: bool) -> void:
	var button := slot.get_node_or_null("EffectButton") as Button
	if button == null:
		return
	var popup := button.get_node("Effects") as PopupMenu
	if not manual_available:
		button.set_meta("slide", 0.0)
		button.hide()
		button.disabled = true
		popup.hide()
		return
	# 发动效果按钮常驻显示，不再需要鼠标悬浮才滑出
	button.set_meta("slide", 1.0)
	button.disabled = false
	button.visible = true
	button.modulate.a = 1.0
	var min_h := maxf(26.0, button.get_combined_minimum_size().y)
	button.size = Vector2(slot.size.x, min_h)
	var gap := maxf(4.0, float(button.get_meta("card_gap", 6.0)))
	button.position = Vector2(0.0, -(min_h + gap))
	var bridge := button.get_node_or_null("HoverBridge") as Control
	if bridge != null:
		bridge.position = Vector2(0.0, min_h)
		bridge.size = Vector2(button.size.x, gap)


static func guard_playable_card_click(board: Control, event: InputEvent, slot: Control) -> bool:
	# 返回 true 表示已处理，返回 false 放行原有选中/取消选中逻辑。
	if not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return false
	# 收起询问后仍有待答，只有来源牌可以和它的发动按钮一样重开原询问。
	if board._can_resume_effect_from(slot):
		board._on_held_effect_pressed(slot)
		slot.accept_event()
		return true
	if not board._held_input_available():
		return false
	var card = board._meta_or(slot, "card", null)
	if card == null:
		return false
	var group: Dictionary = board._read_group_preview()
	var card_id: int = board._held_action_card_id(card)
	# 已经选中的牌允许点击取消选中
	if (group.get("cards", []) as Array).has(card_id):
		return false
	# 有手动效果且属于已出牌技能或纯发动卡（非出牌选中入口）放行给效果发动
	var manual: Array = slot.get_meta("manual_effects", [])
	if board.network_session != null and card is Dictionary:
		var entry: Dictionary = board._network_presenter.held_entry(int(card.get("id", -1)))
		if entry.get("played", false) or (entry.is_empty() and not manual.is_empty()):
			return false
	var playable := bool(slot.get_meta("held_playable", false))
	if not playable:
		slot.accept_event()
		return true
	return false


static func full_field_layout_bands(board: Control, strip: Control, origin: Vector2, extent: Vector2) -> Array[Rect2]:
	# 精确扣除实际被占用的左下席位/混战区与左侧事件列（按真实展开宽高而非固定模板框），
	# 返回互不重叠的 L 型可用分带（席位上方辅带 + 席位右侧全高主带），让 solver 自由比较分栏与大通栏。
	var hand_safe_bottom := extent.y
	if strip == board._strip_by_index(board._main_area_index):
		var hand_top_global := 772.0
		var hint := board.get_node_or_null("Hint") as Control
		if hint != null and hint.visible:
			hand_top_global = minf(hand_top_global, hint.get_global_rect().position.y - 6.0)
		var hand_top_local := hand_top_global - origin.y
		hand_safe_bottom = clampf(hand_top_local, 220.0, extent.y)
	var full_rect := Rect2(0.0, 0.0, extent.x, hand_safe_bottom)
	var seat_union := Rect2()
	var has_seat := false
	var seat_gap: float = maxf(8.0, float(board.PLAYED_AREA_MARGIN) * 0.7)
	for row_name in ["MeleeScroll", "SeatScroll"]:
		var seat := strip.get_node_or_null("Seats/" + row_name) as Control
		if seat == null or not seat.visible:
			continue
		var rect := _actual_seat_obstacle(board, seat, origin, seat_gap)
		if rect.size.x <= 1.0 or rect.size.y <= 1.0:
			continue
		if full_rect.intersects(rect):
			seat_union = rect if not has_seat else seat_union.merge(rect)
			has_seat = true
	var main_band := full_rect
	var left_band := Rect2()
	if has_seat:
		var clipped := seat_union.intersection(full_rect)
		var top_h := maxf(0.0, clipped.position.y)
		var right_x := clampf(clipped.end.x, 0.0, extent.x)
		var right_w := maxf(0.0, extent.x - right_x)
		# 当右侧仍保有可观宽度（>= 36% 区域宽且 >= 260px）时，拆成「席位上方辅带 + 席位右侧全高主带」；
		# 否则退回席位上方的完整宽通栏。
		if right_w >= maxf(260.0, extent.x * 0.36):
			if top_h >= 120.0 and right_x >= 140.0:
				left_band = Rect2(0.0, 0.0, right_x, top_h)
			main_band = Rect2(right_x, 0.0, right_w, hand_safe_bottom)
		elif top_h >= 140.0:
			main_band = Rect2(0.0, 0.0, extent.x, top_h)
	var bands: Array[Rect2] = []
	if left_band.size.x > 80.0 and left_band.size.y > 100.0:
		var lpad := minf(8.0, minf(left_band.size.x, left_band.size.y) * 0.04)
		bands.append(left_band.grow(-lpad))
	var pad := minf(8.0, minf(main_band.size.x, main_band.size.y) * 0.03)
	bands.append(main_band.grow(-pad))
	return bands


## 动态出牌区外框（卷轴局部坐标）：
## 顶部只避让真实可见的标题节点（主图展开态 Main/Name 已隐藏，自动收回至卷轴顶缘附近），
## 左侧只按事件牌未悬停扇开时的常规列宽避让（避免鼠标滑过事件牌扇开瞬间整片出牌区猛缩），
## 下边界交由 full_field_layout_bands 按真实席位/提示条裁剪，不再重复扣减。
static func play_area_rect(board: Control, strip: Control) -> Rect2:
	var margin: float = float(board.PLAYED_AREA_MARGIN)
	var top := maxf(margin, float(board._played_effect_top_padding()) + 4.0)
	var name_lbl := strip.get_node_or_null("Main/Name") as Control
	if name_lbl != null and name_lbl.visible:
		top = maxf(top, name_lbl.position.y + name_lbl.size.y + 8.0)
	var area_title := board.get_node_or_null("AreaTitle") as Control
	if strip == board._strip_by_index(board._main_area_index) and area_title != null and area_title.visible:
		var title_bottom_local := area_title.get_global_rect().end.y - strip.get_global_rect().position.y + 8.0
		if title_bottom_local > top and title_bottom_local < strip.size.y * 0.45:
			top = title_bottom_local
	var left := margin
	var events := strip.get_node_or_null("EventIcons") as Control
	if events != null and events.visible and events.get_child_count() > 0:
		var fan := float(strip.get_meta("event_fan", 0.0))
		if fan <= 0.05:
			for event_card: Control in events.get_children():
				left = maxf(left, event_card.position.x + event_card.size.x * event_card.scale.x + margin)
		else:
			var first := events.get_child(0) as Control
			var base_w := first.size.x * float(board.EVENT_STACK_SCALE) + maxf(0, events.get_child_count() - 1) * 26.0
			left = maxf(left, first.position.x + base_w + margin)
	var right := strip.size.x - margin
	var bottom := strip.size.y - margin
	return Rect2(Vector2(left, top), Vector2(maxf(1.0, right - left), maxf(1.0, bottom - top)))


## 席位容器真实占用矩形：按实际子项排布宽度与滚动容器可见宽取较小值，
## 避免只有 1~2 个席位时被模板固定宽 400px 白白挡掉半块出牌区。
static func _actual_seat_obstacle(board: Control, seat_scroll: Control, origin: Vector2, gap: float) -> Rect2:
	var row := seat_scroll.get_node_or_null("Row") as Control
	var child_count := row.get_child_count() if row != null else 0
	if child_count <= 0:
		return Rect2()
	var g := seat_scroll.get_global_rect()
	var step: float = float(board.SEAT_SCROLL_STEP)
	var used_w := minf(g.size.x, maxf(74.0, float(child_count) * step - 12.0))
	var obstacle := Rect2(g.position, Vector2(used_w, g.size.y)).grow(gap)
	obstacle.position -= origin
	return obstacle
