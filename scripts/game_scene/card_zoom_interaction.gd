extends RefCounted

## 战板卡面放大交互：左键锁定与关闭、越层点击消费、快捷键放大、悬浮保活与查看元数据绑定。
## 状态与节点仍由战板持有；本类只收敛交互步骤，不读取或修改对局规则数据。

const InactiveFrame = preload("res://scripts/game_scene/inactive_card_frame.gd")
const ZoomKeys = preload("res://scripts/game_scene/card_zoom_keys.gd")
const ZoomProgress = preload("res://scripts/game_scene/card_zoom_progress.gd")
const OPENING_PROGRESS := "CardZoomOpeningProgress"
const CLOSING_PROGRESS := "CardZoomClosingProgress"
const WHEEL_ZOOM_STEP := 1.15
const WHEEL_ZOOM_MIN := 0.6
const WHEEL_ZOOM_MAX := 2.0
const WHEEL_ZOOM_MARGIN := Vector2(8.0, 8.0)


static func zoom_with_wheel(panel: Control, event: InputEventMouseButton, viewport_rect: Rect2) -> void:
	var base_size: Vector2 = panel.get_meta("wheel_zoom_base_size", panel.size)
	if base_size.x <= 0.0 or base_size.y <= 0.0:
		return
	var available := viewport_rect.size - WHEEL_ZOOM_MARGIN * 2.0
	var max_zoom := minf(WHEEL_ZOOM_MAX, minf(available.x / base_size.x, available.y / base_size.y))
	if max_zoom <= 0.0:
		return
	var direction := 1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
	var current_zoom := panel.size.y / base_size.y
	var steps := event.factor if event.factor > 0.0 else 1.0
	var target_zoom := clampf(current_zoom * pow(WHEEL_ZOOM_STEP, direction * steps), minf(WHEEL_ZOOM_MIN, max_zoom), max_zoom)
	var local_pointer := panel.get_global_transform_with_canvas().affine_inverse() * event.position
	if not Rect2(Vector2.ZERO, panel.size).has_point(local_pointer):
		local_pointer = panel.size * 0.5
	var pointer_ratio := local_pointer / panel.size
	var pointer := panel.global_position + local_pointer
	panel.size = base_size * target_zoom
	var lower := viewport_rect.position + WHEEL_ZOOM_MARGIN
	var upper := (viewport_rect.end - WHEEL_ZOOM_MARGIN - panel.size).max(lower)
	panel.global_position = (pointer - pointer_ratio * panel.size).clamp(lower, upper)


static func toggle_click_zoom(board, node: Control) -> bool:
	if node == null or not is_instance_valid(node) or bool(node.get_meta("zoom_disabled", true)):
		return false
	if board._hover_zoom != null and board._hover_zoom.visible and board._zoom_locked and board._hover_zoom_source == node:
		board._zoom_dismissed_id = node.get_instance_id()
		board._hide_event_zoom(true)
		return true
	board._zoom_dismissed_id = 0
	board._show_zoom_for(node)
	if board._hover_zoom != null and board._hover_zoom.visible and board._hover_zoom_source == node:
		board._zoom_locked = true
		return true
	return false


static func consume_locked_zoom_input(board, event: InputEvent) -> bool:
	if not board._zoom_locked or board._hover_zoom == null or not board._hover_zoom.visible:
		return false
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return false
	if board._hover_desc != null and board._hover_desc.visible and board._hover_desc.get_global_rect().has_point(event.position):
		return false
	board._zoom_dismissed_id = board._hover_zoom_source.get_instance_id() if is_instance_valid(board._hover_zoom_source) else 0
	board._hide_event_zoom(true)
	board.get_viewport().set_input_as_handled()
	return true


static func bind_zoom_data(board, node: Control, obj, kind: String, image: String, concealed: bool, title: String, description: String, right_action: String, click_zoom: bool = false) -> void:
	if kind not in LoadHelper.ZOOM_KINDS:
		board._disable_card_zoom(node)
		return
	InactiveFrame.sync(node, not concealed and InactiveFrame.inactive(obj))
	var replaced: bool = node.has_meta("zoom_obj") and not board._same_card(obj, node.get_meta("zoom_obj"))
	if node == board._hover_zoom_source and (node.get_meta("zoom_img", "") != image or replaced):
		board._hide_event_zoom()
	node.set_meta("zoom_disabled", false)
	node.set_meta("zoom_click_toggle", click_zoom)
	node.set_meta("zoom_img", image)
	node.set_meta("zoom_obj", obj)
	node.set_meta("zoom_title", "" if concealed else title)
	node.set_meta("zoom_desc", "" if concealed else description)
	node.set_meta("zoom_right_action", right_action)
	if (concealed or replaced) and board._desc_source_id == node.get_instance_id():
		board._close_card_desc()
	node.mouse_filter = Control.MOUSE_FILTER_STOP
	if not node.has_meta("zoom_bound"):
		node.set_meta("zoom_bound", true)
		node.gui_input.connect(Callable(board, "_on_zoom_target_gui_input").bind(node))


static func update_hover_zoom_keepalive(board, delta: float, hover_delay: float, keepalive_seconds: float) -> void:
	var instant: bool = ZoomKeys.pressed() and not board._zoom_locked
	var opening := _advance_hover_zoom(board, delta, hover_delay, keepalive_seconds, instant)
	ZoomProgress.update_ring(board, OPENING_PROGRESS, opening, board._zoom_hover_elapsed / hover_delay, true)
	var closing: Control = null
	if not board._zoom_locked and board._zoom_hide_remaining >= 0.0 and not board._native_modal_visible():
		closing = board._hover_zoom if board._hover_zoom.visible else board._hover_desc
	ZoomProgress.update_ring(board, CLOSING_PROGRESS, closing, 1.0 - board._zoom_hide_remaining / keepalive_seconds, false)


static func _advance_hover_zoom(board, delta: float, hover_delay: float, keepalive_seconds: float, instant: bool) -> Control:
	if board._hover_zoom == null:
		return null
	if board._native_modal_visible():
		return null
	if board._hover_zoom.visible and (not is_instance_valid(board._hover_zoom_source) or board._hover_zoom_source.is_queued_for_deletion() \
			or not board._hover_zoom_source.is_visible_in_tree() or bool(board._hover_zoom_source.get_meta("zoom_disabled", false))):
		board._hover_zoom.set_meta("opened_by_zoom_key", false)
		board._hide_event_zoom(true)
	if not instant and board._hover_zoom.visible and not board._zoom_locked and bool(board._hover_zoom.get_meta("opened_by_zoom_key", false)):
		board._zoom_dismissed_id = board._hover_zoom_source.get_instance_id() if is_instance_valid(board._hover_zoom_source) else 0
		board._hover_zoom.set_meta("opened_by_zoom_key", false)
		board._hide_event_zoom(true)
		return null
	if board._zoom_locked and board._hover_zoom.visible:
		return null
	var hovered: Control = board.get_viewport().gui_get_hovered_control()
	if board._is_zoom_overlay(hovered):
		board._zoom_hide_remaining = -1.0
		board._zoom_hover_candidate_id = 0
		board._zoom_hover_elapsed = 0.0
		return null
	var candidate: Control = board._zoom_hover_candidate()
	var opening: Control = null
	if candidate == null or candidate.get_instance_id() != board._zoom_dismissed_id:
		board._zoom_dismissed_id = 0
	if candidate == null or candidate.get_instance_id() == board._zoom_dismissed_id:
		board._zoom_hover_candidate_id = 0
		board._zoom_hover_elapsed = 0.0
	elif board._is_desc_only(candidate):
		# 只给说明的展示位（buff 这类没有图）：悬浮稳定后直接显示说明，
		# 不走放大图分支；鼠标停在展示位或说明面板上期间保持可见。
		board._zoom_hover_candidate_id = candidate.get_instance_id()
		board._zoom_hover_elapsed = hover_delay
		board._zoom_hide_remaining = -1.0
		if not (board._hover_desc.visible and board._desc_source_id == candidate.get_instance_id()):
			board._show_desc_for(candidate)
		return null
	elif board._hover_zoom.visible and board._hover_zoom_source == candidate:
		board._zoom_hover_candidate_id = candidate.get_instance_id()
		board._zoom_hover_elapsed = hover_delay
		board._zoom_hide_remaining = -1.0
		return null
	else:
		# 换到别的展示位要重新计时：扫过一排牌时不该依次弹出
		if candidate.get_instance_id() != board._zoom_hover_candidate_id:
			board._zoom_hover_candidate_id = candidate.get_instance_id()
			board._zoom_hover_elapsed = 0.0
		board._zoom_hover_elapsed += delta
		if instant or board._zoom_hover_elapsed >= hover_delay:
			# 同一张展示位被二次悬浮时也要重新打开（上次可能是被别处关掉的）
			if not board._hover_zoom.visible or board._hover_zoom_source != candidate:
				board._show_zoom_for(candidate)
				if bool(candidate.get_meta("show_hover_desc", false)) and board._desc_source_id != candidate.get_instance_id():
					board._show_desc_for(candidate)
			board._hover_zoom.set_meta("opened_by_zoom_key", instant)
			board._zoom_hide_remaining = -1.0
			return null
		if not str(candidate.get_meta("zoom_img", "")).is_empty():
			opening = candidate
	if not board._hover_zoom.visible and not (board._hover_desc != null and board._hover_desc.visible):
		return opening
	if board._zoom_hide_remaining < 0.0:
		board._zoom_hide_remaining = keepalive_seconds
	board._zoom_hide_remaining -= delta
	if board._zoom_hide_remaining <= 0.0:
		# 一并收说明：放大图消失后说明不该单独留着
		var elapsed: float = board._zoom_hover_elapsed
		board._hide_event_zoom(true)
		if opening != null:
			board._zoom_hover_candidate_id = opening.get_instance_id()
			board._zoom_hover_elapsed = elapsed
	return opening


## 自己已打出的牌可通过真实卡位发动阶段能力；他人的牌与失效旧槽位只供查看与缩放。
static func on_played_card_input(event: InputEvent, board, slot: Control) -> void:
	var group := slot.get_parent().get_parent().get_parent() as Control
	var direction: int = board._wheel_direction(event)
	if direction != 0:
		var cards := group.get_node("Cards") as ScrollContainer
		var before := cards.scroll_vertical
		board._wheel_scroll(cards, direction)
		# 单组到底后把滚轮交给同一战场。独立的残留牌堆仅横向滚动。
		if before == cards.scroll_vertical and not group.get_meta("residue_pile", false):
			var groups := group.get_parent().get_parent() as ScrollContainer
			if groups != null: board._wheel_scroll(groups, direction)
		slot.accept_event()
		return
	if not (event is InputEventMouseButton) or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not bool(group.get_meta("expanded", false)) and slot.get_parent().get_child_count() > 1:
		board._set_group_spread(group, true)
		slot.accept_event()
		return
	if int(slot.get_meta("card_owner", -1)) == board._local_player_id and board._can_resume_effect_from(slot):
		board._on_held_effect_pressed(slot)
		slot.accept_event()
		return
	if board._held_input_available() and int(slot.get_meta("card_owner", -1)) == board._local_player_id:
		var card = board._meta_or(slot, "card", null)
		var effects: Array = slot.get_meta("manual_effects", [])
		if not effects.is_empty():
			if board.network_session != null:
				if board._network_presenter.played_card_live(slot):
					board._on_held_effect_pressed(slot)
					slot.accept_event()
					return
			else:
				card = board._meta_or(slot, "card_object", null)
				if (board._pl(board._local_player_id).get("played_cards", []) as Array).has(card):
					board._on_held_effect_pressed(slot)
					slot.accept_event()
					return
	if toggle_click_zoom(board, slot):
		slot.accept_event()
