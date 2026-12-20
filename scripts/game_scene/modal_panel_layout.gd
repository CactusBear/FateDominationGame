extends RefCounted

## 战板弹窗布局与自适应工具：统一处理动态弹窗尺寸适配、视口居中与边界收口，
## 避免各弹窗在内容增减、长文案、多候选或非默认视口下发生偏移与溢出。

const EDGE_MARGIN := 24.0
const CONFIRM_MAX_WIDTH_RATIO := 0.85
const CONFIRM_MAX_HEIGHT_RATIO := 0.85
const OPTIONS_MAX_SCROLL_HEIGHT := 420.0
const CARD_SELECT_DEFAULT_WIDTH := 1200.0
const CARD_SELECT_DEFAULT_HEIGHT := 520.0
const CARD_SELECT_MIN_SCROLL_WIDTH := 420.0
const CARD_SELECT_MIN_SCROLL_HEIGHT := 260.0
const TOOLTIP_MAX_HEIGHT := 560.0
const TOOLTIP_MIN_HEIGHT := 96.0


static func fit_confirmation_panel(board: Control, panel: Control) -> void:
	if not is_instance_valid(panel) or not panel.visible:
		return
	var box := panel.get_node_or_null("Box") as Control
	if box == null:
		return
	var vp := board.get_viewport_rect()
	var max_w := maxf(320.0, vp.size.x * CONFIRM_MAX_WIDTH_RATIO)
	var max_h := maxf(200.0, vp.size.y * CONFIRM_MAX_HEIGHT_RATIO)
	var insets := _read_insets(box, 16.0)
	var inset_x := insets.x - insets.z
	var inset_y := insets.y - insets.w
	var base_w := float(panel.get_meta("_modal_base_width", panel.size.x))
	if not panel.has_meta("_modal_base_width"):
		panel.set_meta("_modal_base_width", base_w)
	var target_w := minf(max_w, maxf(base_w, box.get_combined_minimum_size().x + inset_x))
	panel.size.x = target_w
	_apply_insets(box, insets)
	var inner_w := maxf(0.0, target_w - inset_x)
	for child in box.get_children():
		if child is Control and child.visible:
			(child as Control).size.x = inner_w
			if child is Container:
				(child as Container).queue_sort()
	_sync_options_scroll_height(panel, box, max_h - inset_y)
	var needed_h := maxf(80.0, box.get_combined_minimum_size().y + inset_y)
	panel.size.y = minf(max_h, needed_h)
	_apply_insets(box, insets)
	center_in_viewport(board, panel)


static func schedule_confirmation_refit(board: Control, panel: Control) -> void:
	if not is_instance_valid(board) or not is_instance_valid(panel):
		return
	var token := int(panel.get_meta("_modal_fit_token", 0)) + 1
	panel.set_meta("_modal_fit_token", token)
	panel.set_meta("_modal_dragged", false)
	var tree := board.get_tree()
	if tree == null:
		return
	_refit_after_frames(board, panel, token, tree)


static func _refit_after_frames(board: Control, panel: Control, token: int, tree: SceneTree) -> void:
	for _i in 2:
		await tree.process_frame
		if not is_instance_valid(board) or not is_instance_valid(panel) or not panel.visible:
			return
		if int(panel.get_meta("_modal_fit_token", 0)) != token or bool(panel.get_meta("_modal_dragged", false)):
			return
		fit_confirmation_panel(board, panel)


static func fit_card_select_panel(board: Control, panel: Control) -> void:
	if not is_instance_valid(panel):
		return
	var vp := board.get_viewport_rect()
	var target_w := minf(CARD_SELECT_DEFAULT_WIDTH, maxf(480.0, vp.size.x - EDGE_MARGIN * 2.0))
	var target_h := minf(CARD_SELECT_DEFAULT_HEIGHT, maxf(360.0, vp.size.y - EDGE_MARGIN * 2.0))
	var scroll := panel.get_node_or_null("Box/CardScroll") as Control
	if scroll != null:
		scroll.custom_minimum_size = Vector2(
			minf(1140.0, maxf(CARD_SELECT_MIN_SCROLL_WIDTH, target_w - 60.0)),
			minf(360.0, maxf(CARD_SELECT_MIN_SCROLL_HEIGHT, target_h - 160.0))
		)
	panel.size = Vector2(target_w, target_h)
	center_in_viewport(board, panel)


static func fit_effect_result_panel(board: Control, panel: Control) -> void:
	if not is_instance_valid(panel):
		return
	var vp := board.get_viewport_rect()
	var target_w := minf(680.0, maxf(400.0, vp.size.x - EDGE_MARGIN * 2.0))
	var target_h := minf(360.0, maxf(240.0, vp.size.y - EDGE_MARGIN * 2.0))
	var scroll := panel.get_node_or_null("Box/ResultScroll") as Control
	if scroll != null:
		scroll.custom_minimum_size = Vector2(maxf(320.0, target_w - 40.0), maxf(140.0, target_h - 100.0))
	panel.size = Vector2(target_w, target_h)
	center_in_viewport(board, panel)


static func fit_power_tooltip(board: Control, tooltip: Control, anchor: Control) -> void:
	if not is_instance_valid(tooltip) or not is_instance_valid(anchor):
		return
	var vbox := tooltip.get_node_or_null("VBox") as Control
	var desc := tooltip.get_node_or_null("VBox/Desc") as Label
	var vp := board.get_viewport_rect().size
	var width := minf(340.0, maxf(240.0, vp.x - 16.0))
	tooltip.size.x = width
	if vbox != null and desc != null:
		var insets := _read_insets(vbox, 12.0, 8.0)
		var inset_x := insets.x - insets.z
		var inset_y := insets.y - insets.w
		_apply_insets(vbox, insets)
		desc.custom_minimum_size.x = maxf(180.0, width - inset_x)
		var content_h := vbox.get_combined_minimum_size().y + inset_y + 4.0
		tooltip.size.y = clampf(content_h, TOOLTIP_MIN_HEIGHT, minf(TOOLTIP_MAX_HEIGHT, vp.y - 16.0))
		_apply_insets(vbox, insets)
	var rect := anchor.get_global_rect()
	var panel_size := tooltip.size
	var px: float = rect.position.x - panel_size.x - 8.0
	if px < 8.0:
		px = rect.end.x + 8.0
	px = clampf(px, 8.0, maxf(8.0, vp.x - panel_size.x - 8.0))
	var py: float = clampf(rect.get_center().y - panel_size.y * 0.5, 8.0, maxf(8.0, vp.y - panel_size.y - 8.0))
	tooltip.global_position = Vector2(px, py)


static func center_in_viewport(board: Control, panel: Control) -> void:
	var vp := board.get_viewport_rect()
	var pos := vp.get_center() - panel.size * 0.5
	panel.global_position = Vector2(
		clampf(pos.x, vp.position.x + EDGE_MARGIN * 0.5, maxf(vp.position.x + EDGE_MARGIN * 0.5, vp.end.x - panel.size.x - EDGE_MARGIN * 0.5)),
		clampf(pos.y, vp.position.y + EDGE_MARGIN * 0.5, maxf(vp.position.y + EDGE_MARGIN * 0.5, vp.end.y - panel.size.y - EDGE_MARGIN * 0.5))
	)


static func _read_insets(box: Control, default_h: float = 16.0, default_v: float = -1.0) -> Vector4:
	if box.has_meta("_modal_insets"):
		return box.get_meta("_modal_insets") as Vector4
	var fallback_v := default_h if default_v < 0.0 else default_v
	var left := box.offset_left if box.offset_left >= 0.0 else default_h
	var right := box.offset_right if box.offset_right <= 0.0 else -left
	var top := box.offset_top if box.offset_top >= 0.0 else fallback_v
	var bottom := box.offset_bottom if box.offset_bottom <= 0.0 else -top
	var insets := Vector4(left, top, right, bottom)
	box.set_meta("_modal_insets", insets)
	return insets


static func _apply_insets(box: Control, insets: Vector4) -> void:
	box.offset_left = insets.x
	box.offset_top = insets.y
	box.offset_right = insets.z
	box.offset_bottom = insets.w


static func _sync_options_scroll_height(panel: Control, box: Control, max_inner_h: float) -> void:
	var scroll := panel.get_node_or_null("Box/OptionsScroll") as ScrollContainer
	if scroll == null or not scroll.visible:
		return
	var rows := scroll.get_node_or_null("OptionsRow") as Control
	if rows == null:
		return
	var other_h := 0.0
	var visible_children := 0
	for child in box.get_children():
		if child is Control and child.visible:
			visible_children += 1
			if child != scroll:
				other_h += child.get_combined_minimum_size().y
	var sep := box.get_theme_constant("separation") if box is BoxContainer else 0
	other_h += float(maxi(0, visible_children - 1) * sep)
	var avail_h := maxf(80.0, minf(OPTIONS_MAX_SCROLL_HEIGHT, max_inner_h - other_h))
	var needed_rows_h := rows.get_combined_minimum_size().y
	scroll.custom_minimum_size.y = minf(avail_h, needed_rows_h)
