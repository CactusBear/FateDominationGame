extends VBoxContainer

signal follow(target: Dictionary)
signal link_created(button: Button)

const MapCanvas = preload("res://json_maker/ui/map_graph_canvas.gd")
const Images = preload("res://scripts/system/map_images.gd")
const FlowCanvas = preload("res://json_maker/ui/ruleset_flow_canvas.gd")
const Params = preload("res://json_maker/ui/ruleset_params_panel.gd")

func display(entry: Dictionary, section: Callable) -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 20)
	match entry.kind:
		"地图": _map(entry, section)
		"规则集": _rules(entry.data, entry.progress, section)
		"对局模式": _mode(entry, section)

func _map(entry: Dictionary, section: Callable) -> void:
	var data: Dictionary = entry.data
	var canvas := MapCanvas.new()
	canvas.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(canvas)
	canvas.display(data, -1, "", [])
	var layers := HBoxContainer.new()
	layers.add_theme_constant_override("separation", 20)
	add_child(layers)
	var root: String = entry.path.get_base_dir().get_base_dir()
	_layer(layers, "全屏背景", root, data.get("background_img", ""), "默认战区画面")
	_layer(layers, "版图", root, data.get("board_img", ""), "未设置")
	var areas := {}
	var stats := PackedStringArray()
	for area in data.areas:
		areas[area.id] = area
		stats.append("%s　战果 %d　离开费用 %d　位置 %d" % [area.name, area.score, area.move_cost, area.locations.size()])
	section.call("战区 · %d" % areas.size(), stats)
	var routes := PackedStringArray()
	for edge in data.edges:
		var origin: Dictionary = areas[edge.from]
		routes.append("%s → %s　费用 %d" % [origin.name, areas[edge.to].name, MapCanvas.edge_cost(edge, origin)])
	section.call("有向路线 · %d" % routes.size(), routes if not routes.is_empty() else PackedStringArray(["无"]))

func _layer(row: HBoxContainer, title: String, root: String, path: String, fallback: String) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(column)
	var image := TextureRect.new()
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.texture = Images.load_texture(path, root)
	if image.texture == null:
		title += " · " + (fallback if path.is_empty() else "无法读取图片")
	else:
		image.custom_minimum_size.y = 225
	image.tooltip_text = path
	column.add_child(image)
	var caption := Label.new()
	caption.tooltip_text = path
	caption.mouse_filter = MOUSE_FILTER_PASS
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.text = title
	column.add_child(caption)

func _rules(data: Dictionary, progress: Dictionary, section: Callable) -> void:
	var flow: Dictionary = progress.phase_flow
	if flow.is_empty():
		# 未启用自定义流程时，按阶段顺序绘制，不回写源定义。
		flow = {"entry": "end", "nodes": {"end": {"type": "end"}}}
		for i in range(data.phases.size() - 1, -1, -1):
			var phase: Dictionary = data.phases[i]
			var id: String = "stage_" + phase.name
			flow.nodes[id] = {"type": "stage", "phase": phase.name, "next": flow.entry}
			flow.entry = id
	var graph := ScrollContainer.new()
	graph.custom_minimum_size.y = 510
	add_child(graph)
	var canvas := FlowCanvas.new()
	canvas.mouse_filter = MOUSE_FILTER_IGNORE
	graph.add_child(canvas)
	canvas.display(flow, "")
	var phases := PackedStringArray()
	for phase in data.phases:
		phases.append(phase.label)
		var label := Label.new()
		label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		label.text = "%s  ·  %s\n%s → %s → %s" % [phase.label, phase.name, phase.start, phase.mid, phase.end]
		add_child(label)
	section.call("回合与阶段", PackedStringArray(["总回合数 %d" % data.total_rounds, "、".join(phases)]))
	var values := PackedStringArray()
	for field in Params.RESOURCE_FIELDS:
		values.append("%s %d" % [field[1], data.initial_resources[field[0]]])
	section.call("初始资源与上限", values)
	var scoring: Dictionary = progress.battle_scoring
	section.call("移动与计分", PackedStringArray([
		"%s　移动步数上限 %d" % [_choice(Params.ROUTE_CHOICES, progress.route_mode), progress.route_max_steps],
		"争胜人数门槛 %d　并列%s" % [scoring.competition_min_players, _choice(Params.ROUNDING_CHOICES, scoring.tie_rounding)],
		"决胜战区 " + (progress.victory_tiebreak_area_id if progress.victory_tiebreak_area_id != "" else "并列全负")]))
	var deals := PackedStringArray()
	for deal in data.card_deal_rules:
		deals.append("%s → %s　%s · %s" % [_choice(Params.DEAL_SOURCE_CHOICES, deal.special_key),
			_choice(Params.DEAL_AREA_CHOICES, deal.area), "洗牌" if deal.shuffle else "不洗牌", "暗置" if deal.concealed else "明置"])
	deals.append("补牌时重洗弃牌" if data.refill_reshuffle_discard else "补牌时不重洗弃牌")
	section.call("发牌与重洗", deals)
	var events := PackedStringArray()
	for event in data.event_placements:
		events.append("%s · %s" % [event.area_id, "暗置" if event.concealed else "明置"])
	section.call("事件放置", events)
	var schedule := PackedStringArray()
	for turn in data.climax_schedule:
		schedule.append("第 %s 回合 · %s" % [turn, data.climax_schedule[turn]])
	for turn in data.climax_keep_counts:
		schedule.append("第 %s 回合保留 %d 人" % [turn, data.climax_keep_counts[turn]])
	section.call("高潮回合", schedule)

func _choice(options: Array, key: String) -> String:
	for option in options:
		if option[0] == key:
			return option[1]
	return key

func _mode(entry: Dictionary, section: Callable) -> void:
	var data: Dictionary = entry.data
	var errors := PackedStringArray()
	for key in ["map", "ruleset"]:
		var target: Dictionary = entry[key]
		var kind := "地图" if key == "map" else "规则集"
		var id := str(data.get(key, ""))
		var label := Label.new()
		label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		label.text = "%s    /    %s" % [kind, id]
		add_child(label)
		var button := Button.new()
		button.custom_minimum_size.y = 105
		button.clip_text = true
		button.disabled = target.is_empty()
		button.text = target.get("title", "引用无效")
		button.tooltip_text = button.text
		link_created.emit(button)
		add_child(button)
		if target.is_empty():
			errors.append("%s不存在或无效 · %s" % [kind, id])
		else:
			button.pressed.connect(follow.emit.bind(target))
	var selection := str(data.get("selection", ""))
	var pool := str(data.get("card_pool", ""))
	if entry.selection.is_empty():
		errors.append("选人方式不存在或无效 · " + selection)
	if pool != "all" and entry.pool.is_empty():
		errors.append("卡池不存在或无效 · " + pool)
	if entry.issue != "":
		errors.append(entry.issue)
	section.call("引用或配置异常", errors)
	var players = data.get("players")
	if players is Dictionary:
		section.call("人数", PackedStringArray(["%s–%s 人" % [str(players.get("min")).trim_suffix(".0"), str(players.get("max")).trim_suffix(".0")]]))
	section.call("选人方式", PackedStringArray([str(entry.selection.get("name", "未解析")) + " · " + selection]))
	var pool_name := "全部卡牌" if pool == "all" else str(entry.pool.get("name", "自定义卡池"))
	var lines := PackedStringArray([pool_name + " · " + pool])
	if entry.issue == "":
		lines.append("共 %d 份卡牌定义" % entry.card_count)
	if entry.pool.get("cards") is Array:
		for file in entry.pool.cards:
			lines.append(str(file))
	section.call("卡池", lines)
	var roles := PackedStringArray()
	if data.get("area_roles") is Dictionary:
		for role in data.area_roles:
			roles.append("%s → %s" % [role, str(data.area_roles[role])])
	section.call("战区角色", roles)
