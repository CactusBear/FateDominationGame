extends RefCounted
## 选牌弹窗布局、效果说明拆分、卡槽悬停/选中徽标与拖拽缩放联动（纯表现层）。

const Chrome := preload("res://scripts/game_scene/v2/modal_gothic_chrome.gd")
const ModalDragResize := preload("res://scripts/game_scene/v2/modal_drag_resize.gd")

const SERIF_FONT := Chrome.SERIF_FONT
const GOLD_BRIGHT := Chrome.GOLD_BRIGHT
const GOLD_SOFT := Chrome.GOLD_SOFT
const INK_DARK := Chrome.INK_DARK
const TEXT_HINT_GOLD := Chrome.TEXT_HINT_GOLD

const CARD_BASE_W := 182.0
const CARD_BASE_H := 254.0
const CARD_MIN_W := 132.0
const CARD_GAP := 24.0
const PANEL_PAD_X := 36.0
const PANEL_PAD_Y := 24.0


static func ensure_backdrop(board: Control, panel: Control) -> ColorRect:
	return Chrome.ensure_backdrop(board, panel)


static func set_backdrop_visible(panel: Control, shown: bool) -> void:
	Chrome.set_backdrop_visible(panel, shown)


static func apply_panel_chrome(panel: Control) -> void:
	Chrome.apply_panel_chrome(panel)


static func style_primary_button(btn: Button, min_h: float = 42.0) -> void:
	Chrome.style_primary_button(btn, min_h)


static func style_secondary_button(btn: Button, min_h: float = 42.0) -> void:
	Chrome.style_secondary_button(btn, min_h)


static func ensure_rule_line(box: VBoxContainer, node_name: String, before_node: Node) -> void:
	Chrome.ensure_rule_line(box, node_name, before_node)


static func setup_card_select_panel(board: Control, panel: Control) -> void:
	if panel == null:
		return
	apply_panel_chrome(panel)
	ensure_backdrop(board, panel)
	if not panel.visibility_changed.is_connected(_sync_visibility_backdrop.bind(panel)):
		panel.visibility_changed.connect(_sync_visibility_backdrop.bind(panel))

	var box := panel.get_node_or_null("Box") as VBoxContainer
	if box == null:
		return
	box.offset_left = PANEL_PAD_X
	box.offset_top = PANEL_PAD_Y
	box.offset_right = -PANEL_PAD_X
	box.offset_bottom = -PANEL_PAD_Y
	box.add_theme_constant_override("separation", 14)

	var title := box.get_node_or_null("Title") as Label
	if title != null:
		title.add_theme_font_override("font", SERIF_FONT)
		title.add_theme_font_size_override("font_size", 20)
		title.add_theme_color_override("font_color", GOLD_BRIGHT)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var hint := box.get_node_or_null("Hint") as Label
	if hint != null:
		hint.add_theme_font_override("font", SERIF_FONT)
		hint.add_theme_font_size_override("font_size", 14)
		hint.add_theme_color_override("font_color", TEXT_HINT_GOLD)
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		var hsb := StyleBoxFlat.new()
		hsb.bg_color = Color(0.06, 0.085, 0.135, 0.88)
		hsb.border_color = GOLD_SOFT
		hsb.set_border_width_all(1)
		hsb.content_margin_left = 14.0
		hsb.content_margin_right = 14.0
		hsb.content_margin_top = 4.0
		hsb.content_margin_bottom = 4.0
		hint.add_theme_stylebox_override("normal", hsb)

	var scroll := box.get_node_or_null("CardScroll") as ScrollContainer
	if scroll != null:
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		var row := scroll.get_node_or_null("CardRow") as HBoxContainer
		if row != null:
			row.alignment = BoxContainer.ALIGNMENT_CENTER
			row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.size_flags_vertical = Control.SIZE_EXPAND_FILL
			row.add_theme_constant_override("separation", int(CARD_GAP))
		ensure_rule_line(box, "_HeaderRule", scroll)

	var btn_row := box.get_node_or_null("ButtonsRow") as HBoxContainer
	if btn_row != null:
		btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
		btn_row.add_theme_constant_override("separation", 18)
		_ensure_effect_summary(box, btn_row)
		ensure_rule_line(box, "_FooterRule", btn_row)
		style_primary_button(btn_row.get_node_or_null("BtnConfirmSelect") as Button, 44.0)
		style_secondary_button(btn_row.get_node_or_null("BtnCancelSelect") as Button, 44.0)

	ModalDragResize.attach(board, panel, Vector2(520.0, 360.0), _on_card_select_resized.bind(board))


static func _ensure_effect_summary(box: VBoxContainer, before_node: Node) -> Label:
	var lbl := box.get_node_or_null("EffectSummary") as Label
	if lbl == null:
		lbl = Label.new()
		lbl.name = "EffectSummary"
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_override("font", SERIF_FONT)
		lbl.add_theme_font_size_override("font_size", 15)
		lbl.add_theme_color_override("font_color", Color(0.92, 0.85, 0.68, 0.96))
		lbl.visible = false
		box.add_child(lbl)
		if before_node != null and before_node.get_parent() == box:
			box.move_child(lbl, before_node.get_index())
	return lbl


## 将“确认 弃置1-3张牌，然后抽取相同数量的牌”拆分为：按钮固定显示“确认”，效果描述显示在底部红圈处。
static func split_confirm_text(raw: String) -> Dictionary:
	var text := raw.strip_edges()
	if text.is_empty():
		return {"button": "确认", "effect": ""}
	var effect := text
	if effect.begins_with("确认"):
		effect = effect.substr(2).strip_edges()
	elif effect.begins_with("确定"):
		effect = effect.substr(2).strip_edges()
	# “选择”过于空泛时不再重复铺一行
	if effect == "选择":
		effect = ""
	return {"button": "确认", "effect": effect}


static func set_effect_summary(panel: Control, text: String) -> void:
	if panel == null:
		return
	var box := panel.get_node_or_null("Box") as VBoxContainer
	if box == null:
		return
	var lbl := box.get_node_or_null("EffectSummary") as Label
	if lbl == null:
		lbl = _ensure_effect_summary(box, box.get_node_or_null("ButtonsRow"))
	var clean := text.strip_edges()
	lbl.text = clean
	lbl.visible = not clean.is_empty()


static func _on_card_select_resized(panel: Control, board: Control) -> void:
	if not is_instance_valid(panel) or not is_instance_valid(board):
		return
	var scroll := panel.get_node_or_null("Box/CardScroll") as ScrollContainer
	var row := panel.get_node_or_null("Box/CardScroll/CardRow") as HBoxContainer
	if scroll == null or row == null:
		return
	var box := panel.get_node_or_null("Box") as VBoxContainer
	var other_h := PANEL_PAD_Y * 2.0 + 12.0
	if box != null:
		var vis_count := 0
		for child in box.get_children():
			if child is Control and child.visible:
				vis_count += 1
				if child != scroll:
					var c := child as Control
					var h := c.size.y if c.size.y > 0.0 else c.get_combined_minimum_size().y
					# 避免未完成宽布局时 autowrap Label 给出异常偏高的最小高度
					if c is Label and c.autowrap_mode != TextServer.AUTOWRAP_OFF and h > 96.0:
						h = minf(h, 64.0)
					other_h += h
		other_h += float(maxi(0, vis_count - 1) * box.get_theme_constant("separation"))
	var target_scroll_h := maxf(160.0, panel.size.y - other_h)
	var target_scroll_w := maxf(300.0, panel.size.x - PANEL_PAD_X * 2.0)
	scroll.custom_minimum_size = Vector2(target_scroll_w, target_scroll_h)
	# 卡牌随缩放高度等比调整（保持 5:7 比例），同时尊重水平可用宽度
	var slot_count := maxi(1, row.get_child_count())
	var fit_h_by_w := 380.0
	if slot_count <= 5:
		var max_card_w := floorf((target_scroll_w - 40.0 - float(maxi(0, slot_count - 1)) * CARD_GAP) / float(slot_count))
		fit_h_by_w = maxf(120.0, floorf(max_card_w * (254.0 / 182.0)))
	var card_h := clampf(minf(target_scroll_h - 32.0, fit_h_by_w), 120.0, 420.0)
	var card_w := floorf(card_h * (182.0 / 254.0))
	var card_sz := Vector2(card_w, card_h)
	for child in row.get_children():
		if child is TextureRect:
			var slot := child as TextureRect
			slot.custom_minimum_size = card_sz
			slot.pivot_offset = card_sz * 0.5


static func _sync_visibility_backdrop(panel: Control) -> void:
	Chrome.sync_visibility_backdrop(panel)


static func setup_simple_choice_modal(board: Control, panel: Control, confirm_path: String, cancel_path: String) -> void:
	if panel == null:
		return
	apply_panel_chrome(panel)
	ensure_backdrop(board, panel)
	if not panel.visibility_changed.is_connected(_sync_visibility_backdrop.bind(panel)):
		panel.visibility_changed.connect(_sync_visibility_backdrop.bind(panel))
	var box := panel.get_node_or_null("Box") as VBoxContainer
	if box != null:
		box.offset_left = 26.0
		box.offset_top = 22.0
		box.offset_right = -26.0
		box.offset_bottom = -22.0
		box.add_theme_constant_override("separation", 16)
		var btn_row := box.get_node_or_null("ButtonsRow") as HBoxContainer
		if btn_row != null:
			btn_row.add_theme_constant_override("separation", 14)
			ensure_rule_line(box, "_FooterRule", btn_row)
	style_primary_button(panel.get_node_or_null(confirm_path) as Button, 42.0)
	style_secondary_button(panel.get_node_or_null(cancel_path) as Button, 42.0)
	ModalDragResize.attach(board, panel, Vector2(400.0, 220.0))


static func card_slot_size(board: Control, count: int) -> Vector2:
	var vp := board.get_viewport_rect().size
	var avail_w := maxf(480.0, vp.x - 160.0)
	var card_w := CARD_BASE_W
	if count > 0 and count <= 5:
		var fit_w := floorf((avail_w - PANEL_PAD_X * 2.0 - float(maxi(0, count - 1)) * CARD_GAP) / float(count))
		card_w = clampf(fit_w, CARD_MIN_W, CARD_BASE_W)
	elif count > 5:
		card_w = 158.0
	var max_h := clampf(vp.y * 0.34, 190.0, CARD_BASE_H)
	var card_h := minf(max_h, floorf(card_w * (254.0 / 182.0)))
	card_w = floorf(card_h * (182.0 / 254.0))
	return Vector2(card_w, card_h)


static func fit_panel_for_cards(board: Control, panel: Control, count: int) -> Vector2:
	var vp := board.get_viewport_rect()
	var card_sz := card_slot_size(board, count)
	var shown_count := clampi(count, 1, 6)
	var cards_w := float(shown_count) * card_sz.x + float(maxi(0, shown_count - 1)) * CARD_GAP + 48.0
	var min_w := 680.0 if count <= 3 else 820.0
	var max_w := maxf(480.0, vp.size.x - 96.0)
	var target_w := clampf(cards_w + PANEL_PAD_X * 2.0, min_w, max_w)
	var scroll_h := card_sz.y + 40.0
	var target_h := clampf(scroll_h + 244.0, 418.0, maxf(418.0, vp.size.y - 80.0))

	var scroll := panel.get_node_or_null("Box/CardScroll") as Control
	if scroll != null:
		scroll.custom_minimum_size = Vector2(maxf(320.0, target_w - PANEL_PAD_X * 2.0), scroll_h)
	panel.size = Vector2(target_w, target_h)
	var pos := vp.get_center() - panel.size * 0.5
	panel.global_position = Vector2(
		clampf(pos.x, vp.position.x + 24.0, maxf(vp.position.x + 24.0, vp.end.x - panel.size.x - 24.0)),
		clampf(pos.y, vp.position.y + 24.0, maxf(vp.position.y + 24.0, vp.end.y - panel.size.y - 24.0))
	)
	return card_sz


static func decorate_card_slot(slot: TextureRect, card_size: Vector2) -> void:
	slot.custom_minimum_size = card_size
	slot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	slot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	slot.pivot_offset = card_size * 0.5
	slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	# 底层微暗卡托框
	var frame := slot.get_node_or_null("_IdleFrame") as Panel
	if frame == null:
		frame = Panel.new()
		frame.name = "_IdleFrame"
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.z_index = -1
		var fsb := StyleBoxFlat.new()
		fsb.bg_color = Color(0.018, 0.024, 0.042, 0.92)
		fsb.border_color = Color(0.79, 0.64, 0.36, 0.34)
		fsb.set_border_width_all(1)
		fsb.set_expand_margin_all(4.0)
		fsb.shadow_color = Color(0.0, 0.0, 0.0, 0.48)
		fsb.shadow_size = 10
		fsb.shadow_offset = Vector2(0, 5)
		frame.add_theme_stylebox_override("panel", fsb)
		slot.add_child(frame)
		frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	if not slot.mouse_entered.is_connected(_on_slot_hover.bind(slot, true)):
		slot.mouse_entered.connect(_on_slot_hover.bind(slot, true))
		slot.mouse_exited.connect(_on_slot_hover.bind(slot, false))


static func _on_slot_hover(slot: TextureRect, entered: bool) -> void:
	if not is_instance_valid(slot):
		return
	var selected := bool(slot.get_meta("_card_selected", false))
	var target_scale := Vector2(1.045, 1.045) if entered else (Vector2(1.02, 1.02) if selected else Vector2.ONE)
	slot.pivot_offset = slot.size * 0.5
	var tw := slot.create_tween()
	tw.tween_property(slot, "scale", target_scale, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var frame := slot.get_node_or_null("_IdleFrame") as Panel
	if frame != null:
		var fsb := frame.get_theme_stylebox("panel") as StyleBoxFlat
		if fsb != null:
			fsb.border_color = GOLD_BRIGHT if entered else Color(0.79, 0.64, 0.36, 0.34)


static func set_selected_mark(node: Control, selected: bool, required: bool = false, pick_index: int = -1, any_picked: bool = false) -> void:
	if not is_instance_valid(node):
		return
	node.set_meta("_card_selected", selected)
	node.pivot_offset = node.size * 0.5
	var mark := node.get_node_or_null("SelectMark") as Panel
	if mark == null and selected:
		mark = Panel.new()
		mark.name = "SelectMark"
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.95, 0.82, 0.45, 0.08)
		style.border_color = GOLD_BRIGHT
		style.set_border_width_all(2)
		style.set_expand_margin_all(5.0)
		style.shadow_color = Color(0.91, 0.74, 0.38, 0.40)
		style.shadow_size = 12
		mark.add_theme_stylebox_override("panel", style)
		node.add_child(mark)
		mark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

		# 内层淡金细线框
		var inner := Panel.new()
		inner.name = "Inner"
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var isb := StyleBoxFlat.new()
		isb.draw_center = false
		isb.border_color = Color(0.99, 0.93, 0.74, 0.68)
		isb.set_border_width_all(1)
		inner.add_theme_stylebox_override("panel", isb)
		mark.add_child(inner)
		inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

		# 右上角精致直角签标
		var badge := Label.new()
		badge.name = "Badge"
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_override("font", SERIF_FONT)
		badge.add_theme_font_size_override("font_size", 13)
		badge.add_theme_color_override("font_color", INK_DARK)
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = GOLD_BRIGHT
		bsb.border_color = Color(0.99, 0.94, 0.78, 1.0)
		bsb.set_border_width_all(1)
		bsb.content_margin_left = 7.0
		bsb.content_margin_right = 7.0
		bsb.content_margin_top = 2.0
		bsb.content_margin_bottom = 2.0
		badge.add_theme_stylebox_override("normal", bsb)
		badge.anchor_left = 1.0
		badge.anchor_right = 1.0
		badge.anchor_top = 0.0
		badge.anchor_bottom = 0.0
		badge.offset_left = -36.0
		badge.offset_right = 6.0
		badge.offset_top = -10.0
		badge.offset_bottom = 14.0
		mark.add_child(badge)

	if mark != null:
		mark.visible = selected
		var badge := mark.get_node_or_null("Badge") as Label
		if badge != null:
			if required:
				badge.text = "必选"
				badge.offset_left = -46.0
			elif pick_index >= 0:
				badge.text = "✓ %d" % (pick_index + 1)
				badge.offset_left = -44.0
			else:
				badge.text = "✓"
				badge.offset_left = -28.0

	var target_mod := Color.WHITE if (selected or not any_picked) else Color(0.76, 0.76, 0.80, 1.0)
	node.self_modulate = target_mod
	node.scale = Vector2(1.02, 1.02) if selected else Vector2.ONE
