extends VBoxContainer

const MapCanvas = preload("res://json_maker/ui/map_graph_canvas.gd")
const Images = preload("res://scripts/system/map_images.gd")

func display(entry: Dictionary, section: Callable) -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 20)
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
