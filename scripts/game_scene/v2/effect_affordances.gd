extends RefCounted
## 御主与局势的发动入口共用现有的效果按钮和命令路由。

const CardStyles = preload("res://scripts/game_scene/v2/master_skill_tags.gd")

var _played_state: Array = []

## 选牌回执与局面可分帧到达。只更新发动入口，不重建卡位或重播飞牌。
func sync_played(board: Control, observer: int, rebound: bool) -> void:
	if observer < 0:
		return
	var ready: bool = board._held_input_available()
	var actions: Dictionary = board._source.read_actions() if ready else {}
	var state := [ready, actions.get("effects", [])]
	if not rebound and state == _played_state:
		return
	_played_state = state.duplicate(true)
	if rebound:
		return
	var rows: Array = []
	for group in board._play_group_nodes():
		if group.get_meta("player_id") == observer:
			rows.append(group.get_node("Cards/Row"))
	var residue := board.get_node_or_null("LocalResiduePile/Cards/Row")
	if residue != null:
		rows.append(residue)
	for row in rows:
		for slot in row.get_children():
			var effects: Array = board._manual_effects_of(slot.get_meta("card"), actions)
			bind_played_button(board, slot, effects, ready)

func bind_played_button(board: Control, slot: Control, effects: Array, ready: bool) -> void:
	slot.set_meta("manual_effects", effects)
	var available: bool = board._can_resume_effect_from(slot) or (ready and not effects.is_empty())
	board._sync_manual_affordance_frame(slot, available)
	var button := slot.get_node("EffectButton") as Button
	button.visible = available
	button.disabled = not available
	if not available:
		(button.get_node("Effects") as PopupMenu).hide()

static func matches_source(card: Dictionary, effect: Dictionary) -> bool:
	var card_id: int = int(card.get("id", 0))
	return card_id > 0 and bool(card.get("visible", false)) and not bool(card.get("concealed", true)) \
		and effect.get("source_card", 0) == card_id


static func source_cards(view: Dictionary, observer: int) -> Array[Dictionary]:
	var cards: Array[Dictionary] = [{}, view.get("situation", {})]
	for player in view.get("players", []):
		if int(player.get("id", -1)) == observer and observer >= 0:
			cards[0] = player.get("master", {})
			break
	return cards


## 待答可能早于卷轴绑定，按本人视图中的牌面声明识别效果。
static func declared_card_effect_ids(view: Dictionary, observer: int, spells_only: bool) -> Array:
	var declared: Array = []
	for player in view.get("players", []):
		if player.get("id") != observer:
			continue
		var cards: Array = player.get("command_spells", [])
		if not spells_only:
			cards = cards.duplicate()
			for entry in player.get("held_cards", []):
				cards.append(entry.card)
			cards.append_array(player.get("played_cards", []))
			for entry in player.get("zone_hand_entries", []):
				cards.append(entry.card)
		for card in cards:
			for id in card.get("effects", []):
				if id is int and id > 0 and not declared.has(id):
					declared.append(id)
		break
	return declared


static func activation_ids(view: Dictionary, actions: Dictionary, observer: int) -> Array:
	return _source_effects(source_cards(view, observer), actions).keys()


static func _source_effects(cards: Array[Dictionary], actions: Dictionary) -> Dictionary:
	var effects: Dictionary = {}
	for effect: Dictionary in actions.get("effects", []):
		var id: Variant = effect.get("id", 0)
		if not (id is int or id is float) or id <= 0 or id != int(id) or effects.has(int(id)):
			continue
		for card in cards:
			if matches_source(card, effect):
				effects[int(id)] = effect
				break
	return effects


func sync(board: Control) -> void:
	if board._source == null:
		return
	var view: Dictionary = board._source.read_view()
	var cards := source_cards(view, int(view.get("observer", -1)))
	var can_activate: bool = board._battle_command_input_available("activate") and not board._is_progress_blocked() \
		and board._held_input_available() and board._source.read_pending().is_empty()
	var actions: Dictionary = board._source.read_actions() if can_activate else {}
	var master_slot := board.get_node_or_null("Self/MasterCard") as Control
	var situation_slot := board.get_node_or_null("Situation/SituCard") as Control
	var skills := board.get_node_or_null("Self/SelfSkillBar") as Control
	var can_resume := Callable(board, "_can_resume_effect_from")
	sync_slot(master_slot, cards[0], actions, board._bind_effect_button, true, can_resume)
	sync_slot(situation_slot, cards[1], actions, board._bind_effect_button, false, can_resume)
	if skills != null:
		var master_effects: Array = master_slot.get_meta("manual_effects", []) if master_slot != null else []
		var master_resume: bool = master_slot != null and bool(can_resume.call(master_slot))
		_sync_skill_bar(skills, not master_effects.is_empty() or master_resume)


static func sync_slot(slot: Control, card: Dictionary, actions: Dictionary, bind_button: Callable, decorate: bool = false, can_resume: Callable = Callable()) -> void:
	if slot == null:
		return
	var effects: Array = _source_effects([card], actions).values() if slot.is_visible_in_tree() else []
	var resume: bool = slot.is_visible_in_tree() and can_resume.is_valid() and bool(can_resume.call(slot))
	var available := resume or not effects.is_empty()
	slot.set_meta("manual_effects", effects)
	if slot.get_meta("card", {}) != card:
		slot.set_meta("card", card)
	if decorate or available or slot.has_node("ManualSourceOutline"):
		_sync_outline(slot, (decorate and not card.is_empty()) or available, available)
	if available and not slot.has_node("EffectButton"):
		bind_button.call(slot)
		var button := slot.get_node("EffectButton") as Button
		button.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		button.offset_left = 2.0
		button.offset_right = -2.0
		button.offset_bottom = -2.0
		button.offset_top = button.offset_bottom - button.get_combined_minimum_size().y
		# 御主牌与从者牌通过各自的 z_index 交换前后，子控件不越过前牌。
		button.z_index = 0 if decorate else 8
	var button := slot.get_node_or_null("EffectButton") as Button
	if button == null:
		return
	button.visible = available
	button.disabled = not available
	if not available:
		(button.get_node("Effects") as PopupMenu).hide()
		return
	button.text = "发动效果"
	var names := PackedStringArray()
	for effect: Dictionary in effects:
		names.append(str(effect.get("label", "")))
	button.tooltip_text = "%s\n手动发动：%s\n点击「发动效果」" % [card.get("name", ""), "、".join(names)]


static func _sync_outline(host: Control, shown: bool, available: bool) -> void:
	var outline := host.get_node_or_null("ManualSourceOutline") as Panel
	if outline == null:
		outline = Panel.new()
		outline.name = "ManualSourceOutline"
		outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# 描边添加在牌面之后，保持与父牌同层。
		outline.z_index = 0
		var plate := CardStyles.make_gothic_panel_style(0.0, 0.76)
		outline.add_theme_stylebox_override("panel", plate)
		host.add_child(outline)
		outline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outline.visible = shown
	var style := outline.get_theme_stylebox("panel") as StyleBoxFlat
	if not outline.has_meta("available") or outline.get_meta("available") != available:
		outline.set_meta("available", available)
		_set_outline_style(style, available)


static func _sync_skill_bar(host: Control, available: bool) -> void:
	if not host.has_meta("skill_outline"):
		var plate := CardStyles.make_gothic_panel_style(0.95, 0.76)
		host.set_meta("skill_outline", plate)
		host.draw.connect(func() -> void:
			if host.get_child_count() == 0: return
			var rim := Rect2(Vector2.ZERO, host.size).grow(3.0)
			host.draw_style_box(plate, rim)
			var ink := plate.border_color.lightened(0.28)
			var crest := Vector2(rim.get_center().x, rim.position.y)
			host.draw_colored_polygon(PackedVector2Array([crest + Vector2(-6,0), crest + Vector2(0,-5), crest + Vector2(6,0), crest + Vector2(0,5)]), ink)
			for side in [-1, 1]:
				var x: float = rim.position.x if side == 1 else rim.end.x
				for edge in [1, -1]:
					var p := Vector2(x, rim.position.y if edge == 1 else rim.end.y)
					host.draw_polyline(PackedVector2Array([p + Vector2(side*20,edge*3), p + Vector2(side*8,edge*3), p + Vector2(side*3,edge*8), p + Vector2(side*3,edge*12)]), ink, 1.3, true)
				host.draw_line(crest + Vector2(side*9, -3), crest + Vector2(side*32, -3), ink, 1.0)
		)
		host.child_order_changed.connect(host.queue_redraw)
	if not host.has_meta("skill_available") or host.get_meta("skill_available") != available:
		host.set_meta("skill_available", available)
		_set_outline_style(host.get_meta("skill_outline"), available)
		host.queue_redraw()


static func _set_outline_style(style: StyleBoxFlat, available: bool) -> void:
	style.border_color = Color(1.0, 0.84, 0.46) if available else Color(0.79, 0.64, 0.36, 0.76)
	style.set_border_width_all(2 if available else 1)
