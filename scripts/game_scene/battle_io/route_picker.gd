extends VBoxContainer

const Preview = preload("res://scripts/match/route_preview.gd")
var board: Control
var graph: Dictionary
var offer: Dictionary
var names := {}
var target := ""
var path := []
var sequence: int
var confirm: Button
var undo: Button
var options: VBoxContainer
var scroll: ScrollContainer
var summary: Label
var digest: Control
var restore_digest := false
var auto_route := false

static func open(owner_board: Control, view: Dictionary, actions: Dictionary, area_id: int) -> void:
	var route: Dictionary = actions.get("move_routes", {}).get(str(area_id), {})
	if route.get("area") != area_id or not actions.has("move_graph"): return
	var box: VBoxContainer = owner_board._tactical_confirm.get_node("Box")
	var previous := box.get_node_or_null("RoutePicker")
	if previous != null: previous.dismiss()
	var picker = new()
	picker.name = "RoutePicker"
	box.add_child(picker)
	box.move_child(picker, 1)
	picker.setup(owner_board, view, actions.move_graph, route)


func setup(owner_board: Control, view: Dictionary, snapshot: Dictionary, route: Dictionary) -> void:
	board = owner_board
	graph = snapshot
	offer = route.duplicate(true)
	sequence = view.seq
	for area in view.areas:
		names[area.area_key] = area.name
		if area.id == offer.area: target = area.area_key
	if not names.has(graph.start) or target.is_empty():
		queue_free()
		return
	var panel: Control = board._tactical_confirm
	digest = board.get_node_or_null("OpeningDigest")
	if digest != null:
		digest.visibility_changed.connect(_hide_digest)
		_hide_digest()
	confirm = panel.get_node("Box/ButtonsRow/BtnConfirmAction")
	undo = panel.get_node("Box/ButtonsRow/BtnCancelAction").duplicate(0)
	undo.name = "UndoStep"
	undo.text = "撤销上一步"
	undo.pressed.connect(_undo)
	confirm.get_parent().add_child(undo)
	confirm.get_parent().move_child(undo, 0)
	custom_minimum_size.x = 500
	add_theme_constant_override("separation", 12)
	summary = Label.new()
	summary.name = "Summary"
	summary.add_theme_font_size_override("font_size", 20)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.max_lines_visible = 4
	summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(summary)
	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	options = VBoxContainer.new()
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	options.add_theme_constant_override("separation", 6)
	scroll.add_child(options)
	panel.visibility_changed.connect(_visibility)
	# 自动选路或原版单链直接给出完整预览；规则允许玩家选路且存在分支时从起点逐段选择。
	auto_route = str(graph.get("route_mode", Preview.Route.ROUTE_MODE_PLAYER)) == Preview.Route.ROUTE_MODE_AUTO
	var cursor: String = graph.start
	for id in offer.edges:
		if not graph.nodes.has(cursor):
			path.clear()
			break
		var links: Array = graph.nodes[cursor].edges
		var matched := {}
		for link in links:
			if link.id == id:
				matched = link
				break
		if matched.is_empty() or (not auto_route and links.size() != 1):
			path.clear()
			break
		path.append(matched)
		cursor = matched.to
	if auto_route:
		if path.size() != offer.edges.size() or cursor != target:
			dismiss()
			return
		undo.visible = false
	_render()


func _hide_digest() -> void:
	if digest.visible:
		restore_digest = true
		digest.hide()


func _visibility() -> void:
	if not board._tactical_confirm.visible: dismiss()


func dismiss() -> void:
	if is_queued_for_deletion(): return
	if is_instance_valid(digest):
		digest.visibility_changed.disconnect(_hide_digest)
		if restore_digest and (not digest.has_method("item_count") or digest.item_count() > 0):
			digest.show()
	board._tactical_confirm.visibility_changed.disconnect(_visibility)
	if is_instance_valid(confirm): confirm.disabled = false
	if is_instance_valid(undo):
		undo.get_parent().remove_child(undo)
		undo.queue_free()
	get_parent().remove_child(self)
	queue_free()


func _undo() -> void:
	if auto_route: return
	if not path.is_empty():
		path.pop_back()
		_render()


func _advance(edge: Dictionary, index: int) -> void:
	if index != path.size() or not is_inside_tree(): return
	path.append(edge)
	_render()


func _render() -> void:
	if sequence != board._read_battle_command_sequence():
		board._on_tactical_confirm_cancel()
		return
	var current: String = graph.start
	var stops := PackedStringArray([names[current]])
	var subtotal := 0
	for edge in path:
		current = edge.to
		stops.append(names[current])
		subtotal += edge.cost
	var total := Preview.Route.adjusted_cost(subtotal, graph.discount) if not path.is_empty() else 0
	var complete := current == target and not path.is_empty()
	undo.disabled = auto_route or path.is_empty()
	confirm.disabled = not complete
	var action := {"type":"move", "area":offer.area, "view_seq":sequence}
	if complete:
		var request := offer.duplicate(true)
		if not auto_route:
			request.edges = path.map(func(edge): return edge.id)
			request.cost = total
		action.route = request
	board._pending_tactical_action = action
	summary.text = "  →  ".join(stops)
	summary.tooltip_text = summary.text
	for child in options.get_children():
		options.remove_child(child)
		child.queue_free()
	var choices := [] if auto_route else Preview.choices(graph, path, target)
	var counts := {}
	for choice in choices: counts[choice.edge.to] = counts.get(choice.edge.to, 0) + 1
	for choice in choices:
		var edge: Dictionary = choice.edge
		var button := Button.new()
		button.theme_type_variation = &"GhostButton"
		button.add_theme_font_size_override("font_size", 18)
		button.custom_minimum_size.y = 48
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var label: String = names[edge.to]
		if counts[edge.to] > 1: label += " · " + edge.id
		button.text = "%s     本段 %d    全程最低 %d" % [label, edge.cost, choice.minimum]
		button.tooltip_text = button.text
		button.pressed.connect(_advance.bind(edge, path.size()))
		options.add_child(button)
	scroll.visible = not choices.is_empty()
	scroll.custom_minimum_size.y = mini(4, choices.size()) * 54
	scroll.scroll_vertical = 0
	var heading := "确认移动" if complete else "选择下一站"
	board._show_tactical_confirm("%s  ·  前往%s\n已选 %d 段    魔力消耗 %d" % [heading, names[target], path.size(), total])
