extends RefCounted

const MapView = preload("res://scripts/match/map_view.gd")
# 只从内置表选图，网络投影不能指定本机路径。原作参考图发布前须核验授权。
const ROOT := "res://assets/images/game_scene/v2/board_alternatives/"
const ART := {
	"magic_workshop":["magic_workshop.png", "MAGIC WORKSHOP", "魔术工房"],
	"miyama":["miyama.png", "MIYAMA", "深山町"],
	"shinto":["shinto.png", "SHINTO", "新都"],
	"scout":["scout.png", "SCOUT", "侦察"]
}

static func image(area: Dictionary) -> String:
	return ROOT + ART[area.area_key][0] if ART.has(area.get("area_key")) else ""

static func latin(area: Dictionary) -> String:
	var record: Array = ART.get(area.get("area_key"), [])
	return record[1] if not record.is_empty() and area.name == record[2] else ""

static func supports_lesson(areas: Array) -> bool:
	if areas.size() != ART.size(): return false
	var order := ART.keys()
	for i in areas.size():
		if areas[i].area_key != order[i] or areas[i].name != ART[order[i]][2]: return false
	return true

static func _bind_texture(layer: TextureRect, view: Dictionary, key: String) -> void:
	var paths: Dictionary = view.get("map_image_paths", {})
	var raw: String = view.get("map_images", {}).get(key, "")
	var source := [paths.get(key, ""), raw, LoadHelper.get_data_dir(), LoadHelper.image_fallback_root]
	if layer.get_meta("map_source", []) == source: return
	layer.set_meta("map_source", source)
	if view.has("map_image_paths"):
		layer.texture = LoadHelper.load_texture(paths.get(key, ""))
	else:
		layer.texture = preload("res://scripts/system/map_images.gd").load_texture(raw)

static func bind_map(board, view: Dictionary) -> void:
	_bind_texture(board.get_node("Background"), view, "background_img")
	_bind_texture(board.get_node("MapBoard"), view, "board_img")
	var areas: Array = view.get("areas", [])
	var choices: Node = board.get_node("EventDiscardMenu/Choices")
	for group in MapView.GROUPS:
		var button := choices.get_node(group.capitalize()) as Button
		button.visible = group == "other"
		if button.visible: continue
		for area in areas:
			if area.area_key == group:
				button.text = area.name
				button.show()
				break

static func bind_strip(board, strip: Control, area: Dictionary, index: int) -> void:
	board._set_img(strip, "Background", image(area))
	var background: TextureRect = board.get_node("Background")
	var backdrop: TextureRect = background.get_child(index)
	backdrop.texture = strip.get_node("Background").texture
	backdrop.visible = background.texture == null

static func bind_discard(board, title_format: String, toggle: bool) -> void:
	board._piles.get_node("EventPile/Open").pressed.connect(board._open_event_discard_menu.bind(toggle))
	for group in MapView.GROUPS:
		var button := board.get_node("EventDiscardMenu/Choices/" + group.capitalize()) as Button
		button.pressed.connect(func(): board._open_event_discard(group, title_format % button.text))

# 在增删卷轴之前读取旧焦点，保持同一个战区展开。已收起时不自动打开。
static func remap(board, view: Dictionary) -> int:
	var current: int = board._main_area_index
	var strips: Node = board._strips
	if current < 0 or view.get("areas", []).is_empty(): return -1
	if current < strips.get_child_count():
		var key: String = strips.get_child(current).get_meta("area_key", "")
		for i in view.areas.size():
			if view.areas[i].area_key == key: return i
	return MapView.focus(view)
