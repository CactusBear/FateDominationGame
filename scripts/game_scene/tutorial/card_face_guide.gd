extends Control

## 只给战板当前展示的正面大图加注。用同一张牌的屏幕位置，避免改变悬浮命中或翻面状态。
const Diagrams = preload("res://scripts/game_scene/tutorial/tutorial_diagrams.gd")
const FONT = preload("res://assets/fonts/JiangChengJianRenHei.ttf")
var _rect := Rect2()
var _kind := ""

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE

func sync(board: Control, view: Dictionary) -> String:
	var zoom := board.get_node("HoverZoom/BigCard") as TextureRect
	var kind := ""
	var rect := Rect2()
	if zoom.is_visible_in_tree() and zoom.texture != null:
		var slot := board.get("_hover_zoom_source") as Control
		if is_instance_valid(slot) and not slot.get_meta("zoom_title", "").is_empty():
			var card = slot.get_meta("zoom_obj", null)
			if card is Dictionary and card.get("visible", false) and card.get("image", "") == slot.get_meta("zoom_img", ""):
				if card.get("kind") in ["attack", "skill"]:
					kind = card.kind
				elif slot == board.get_node("Situation/SituCard"):
					kind = "situation"
				elif slot.has_meta("event_index"):
					kind = "event"
				elif board.get_node("Self/Spells").is_ancestor_of(slot):
					kind = "spell"
				elif card.get("zoom_kind") == "card" and view.get("players", []).any(func(p): return p.get("master", {}).get("id", -1) == card.get("id", -2)):
					kind = "master"
			var transform_to_guide := get_global_transform_with_canvas().affine_inverse() * zoom.get_global_transform_with_canvas()
			rect = transform_to_guide * Rect2(Vector2.ZERO, zoom.size)
	if kind != _kind or rect != _rect:
		_kind = kind
		_rect = rect
		queue_redraw()
	return kind

func _draw() -> void:
	match _kind:
		"attack", "skill":
			_mark(Diagrams.ATTR, "属性", Diagrams.RED, Vector2.LEFT)
			_mark(Diagrams.COST, "魔力消耗", Diagrams.GREEN, Vector2.UP)
			_mark(Diagrams.POWER, "基本威力", Diagrams.GOLD, Vector2.RIGHT)
			_mark(Diagrams.BODY, "词条与效果", Diagrams.VIOLET, Vector2.LEFT)
		"situation":
			_mark(Diagrams.CORNER, "全员回复魔力", Diagrams.GREEN, Vector2.RIGHT)
			_mark(Diagrams.BODY, "全局规则", Diagrams.BLUE, Vector2.LEFT)
		"event":
			_mark(Diagrams.CORNER, "事件战果", Diagrams.GOLD, Vector2.RIGHT)
			_mark(Diagrams.BODY, "战场效果", Diagrams.BLUE, Vector2.LEFT)
		"spell": _mark(Diagrams.BODY, "行动阶段选一项", Diagrams.GREEN, Vector2.LEFT)
		"master": _mark(Diagrams.BODY, "御主能力", Diagrams.GOLD, Vector2.LEFT)

func _mark(region: Array, text: String, tint: String, direction: Vector2) -> void:
	var area := Rect2(_rect.position + _rect.size * Vector2(region[0], region[1]), _rect.size * Vector2(region[2], region[3]))
	var color := Color(tint)
	var dark := Color("080f1df5")
	var start := area.get_center() + area.size * direction * 0.5
	var dims := Vector2(FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 19).x + 24, 36)
	var end := start + direction * 23.0
	var tag := Rect2(end + dims * (direction - Vector2.ONE) * 0.5, dims)
	draw_rect(area, dark, false, 4.0)
	draw_rect(area, color, false, 2.0)
	draw_line(start, end, color, 2.0)
	draw_rect(tag, dark)
	draw_rect(tag, color, false, 1.5)
	draw_string(FONT, tag.position + Vector2(0, 25), text, HORIZONTAL_ALIGNMENT_CENTER, dims.x, 19, color)
