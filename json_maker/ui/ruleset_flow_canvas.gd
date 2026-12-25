extends Control

signal node_selected(id: String)

const HALF := Vector2(88, 30)
const BASE := Vector2(760, 480)
const TYPE_COLORS := {
	"stage": Color("2a4158"),
	"operation": Color("4e3e20"),
	"condition": Color("472d58"),
	"loop": Color("1f4b48"),
	"choice": Color("254d32"),
	"end": Color("58252c"),
}
const TYPE_NAMES := {
	"stage": "阶段",
	"operation": "操作",
	"condition": "条件",
	"loop": "循环",
	"choice": "等待选择",
	"end": "结束",
}

var _flow: Dictionary = {}
var _selected := ""
var _error_node := ""
var _centers: Dictionary = {}
var _moved: Dictionary = {}
var _pressed := ""
var _offset := Vector2.ZERO
var _dragging := false
var _start := Vector2.ZERO


func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	resized.connect(_layout)


func reset_layout() -> void:
	_moved.clear()
	_pressed = ""
	_dragging = false


func display(flow: Dictionary, selected: String, error_node: String = "") -> void:
	_flow = flow
	_selected = selected
	_error_node = error_node
	var nodes: Dictionary = _flow.get("nodes", {})
	for id in _moved.keys():
		if not nodes.has(id):
			_moved.erase(id)
	_layout()


static func outgoing_links(node: Dictionary) -> Array:
	var out: Array = []
	match str(node.get("type", "")):
		"stage", "operation":
			out.append(["", str(node.get("next", ""))])
		"condition":
			out.append(["是", str(node.get("if_true", ""))])
			out.append(["否", str(node.get("if_false", ""))])
		"loop":
			out.append(["循环体", str(node.get("body", ""))])
			out.append(["退出", str(node.get("next", ""))])
		"choice":
			for opt in node.get("options", []):
				if opt is Dictionary:
					out.append([str(opt.get("label", opt.get("id", "选"))), str(opt.get("next", ""))])
	return out


func _layout() -> void:
	_centers.clear()
	var nodes: Dictionary = _flow.get("nodes", {})
	if nodes.is_empty():
		custom_minimum_size = BASE
		queue_redraw()
		return
	var levels: Dictionary = {}
	var order: Array = []
	var entry := str(_flow.get("entry", ""))
	if nodes.has(entry):
		levels[entry] = 0
		order.append(entry)
	var head := 0
	while head < order.size():
		var cur: String = order[head]
		head += 1
		var lvl: int = levels[cur]
		for pair in outgoing_links(nodes[cur]):
			var nxt: String = pair[1]
			if nodes.has(nxt) and not levels.has(nxt):
				levels[nxt] = lvl + 1
				order.append(nxt)
	var max_lvl := 0
	for v in levels.values():
		max_lvl = maxi(max_lvl, int(v))
	for id in nodes:
		if not levels.has(id):
			max_lvl += 1
			levels[id] = max_lvl
			order.append(id)
	var columns: Dictionary = {}
	for id in order:
		var col: int = int(levels[id])
		if not columns.has(col):
			columns[col] = []
		columns[col].append(id)
	var bounds := BASE
	for col in columns:
		var list: Array = columns[col]
		for row in list.size():
			var id: String = list[row]
			var auto_pos := Vector2(120 + int(col) * 230, 88 + row * 116)
			var pos: Vector2 = _moved.get(id, auto_pos)
			_centers[id] = pos
			bounds = bounds.max(pos + HALF + Vector2(60, 50))
	custom_minimum_size = bounds
	queue_redraw()


func _card_rect(id: String) -> Rect2:
	return Rect2(_centers[id] - HALF, HALF * 2)


func _has_broken_link(node: Dictionary, nodes: Dictionary) -> bool:
	for pair in outgoing_links(node):
		var target: String = pair[1]
		if target.is_empty() or not nodes.has(target):
			return true
	return false


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("141311"))
	var nodes: Dictionary = _flow.get("nodes", {})
	var font := get_theme_default_font()
	if nodes.is_empty():
		draw_string(font, Vector2(36, 60), "尚未启用自定义流程。点击上方「由阶段生成流程」开始图形编排。", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("a89e8e"))
		return
	for id in nodes:
		var node = nodes[id]
		if not node is Dictionary or not _centers.has(id):
			continue
		var a: Vector2 = _centers[id]
		var links := outgoing_links(node)
		for i in links.size():
			var lbl: String = links[i][0]
			var to_id: String = links[i][1]
			if not _centers.has(to_id):
				continue
			var b: Vector2 = _centers[to_id]
			var col := Color("75e4ce") if (id == _selected or to_id == _selected) else Color("8c9ab0")
			_draw_arrow(a, b, lbl, col, i, links.size(), font)
	var entry := str(_flow.get("entry", ""))
	for id in nodes:
		if not _centers.has(id):
			continue
		var node: Dictionary = nodes[id]
		var rect := _card_rect(id)
		var kind := str(node.get("type", ""))
		var fill: Color = TYPE_COLORS.get(kind, Color("33302b"))
		var broken := _has_broken_link(node, nodes)
		var border := Color("e6495c") if (id == _error_node or broken) else (Color("f0d99b") if id == _selected else Color("6c6355"))
		var width := 3.0 if (id == _selected or id == _error_node or broken) else 1.5
		draw_rect(rect, fill, true)
		draw_rect(rect, border, false, width)
		var title := "%s · %s" % [TYPE_NAMES.get(kind, kind), id]
		draw_string(font, rect.position + Vector2(10, 22), title, HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 16, 13, Color("f5efe4"))
		draw_string(font, rect.position + Vector2(10, 44), _subtitle(node), HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 16, 12, Color("cfc6b6"))
		if id == entry:
			var tag := Rect2(rect.position + Vector2(rect.size.x - 54, -10), Vector2(52, 18))
			draw_rect(tag, Color("c9a45c"), true)
			draw_string(font, tag.position + Vector2(6, 13), "ENTRY", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("161513"))
		if broken or id == _error_node:
			var btag := Rect2(rect.position + Vector2(6, -10), Vector2(44, 18))
			draw_rect(btag, Color("b82d3e"), true)
			draw_string(font, btag.position + Vector2(8, 13), "异常", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("ffffff"))


func _subtitle(node: Dictionary) -> String:
	match str(node.get("type", "")):
		"stage": return "阶段: " + str(node.get("phase", "?"))
		"operation":
			var fn := str(node.get("func_name", ""))
			return "抽1张牌" if fn == "draw_card_from_pl_deck_to_hand" else "%s %+d" % [fn, int(node.get("amount", 0))]
		"condition": return "%s >= %d" % [str(node.get("query", "")), int(node.get("minimum", 0))]
		"loop": return "循环 %d 次" % int(node.get("count", 0))
		"choice": return "%d 项 · %s" % [node.get("options", []).size(), str(node.get("prompt", ""))]
		"end": return "轮内结束"
	return ""


func _draw_arrow(a: Vector2, b: Vector2, lbl: String, color: Color, idx: int, total: int, font: Font) -> void:
	var dir := (b - a).normalized()
	if dir == Vector2.ZERO:
		return
	var perp := dir.orthogonal()
	var bend := ((idx - (total - 1) * 0.5) * 28.0) + (36.0 if b.x <= a.x else 0.0)
	var mid := (a + b) * 0.5 + perp * bend
	var pts := PackedVector2Array()
	for step in 17:
		var t := float(step) / 16.0
		pts.append(a.lerp(mid, t).lerp(mid.lerp(b, t), t))
	draw_polyline(pts, color, 2.0, true)
	var tip: Vector2 = pts[pts.size() - 3]
	var head_dir := (pts[pts.size() - 1] - tip).normalized()
	var head_pos := b - head_dir * 38.0
	draw_colored_polygon(PackedVector2Array([
		head_pos,
		head_pos - head_dir * 10.0 + head_dir.orthogonal() * 5.0,
		head_pos - head_dir * 10.0 - head_dir.orthogonal() * 5.0,
	]), color)
	if not lbl.is_empty():
		var lp := pts[8]
		draw_string(font, lp + Vector2(-12, -4), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("f0d99b"))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var hit := _hit(event.position)
			if not hit.is_empty():
				_pressed = hit
				_start = event.position
				_offset = _centers[hit] - event.position
				_dragging = false
				node_selected.emit(hit)
		else:
			_pressed = ""
			_dragging = false
	elif event is InputEventMouseMotion and not _pressed.is_empty():
		if not _dragging and event.position.distance_to(_start) > 4.0:
			_dragging = true
		if _dragging:
			_moved[_pressed] = (event.position + _offset).max(HALF + Vector2(12, 16)).round()
			_layout()


func _hit(pos: Vector2) -> String:
	for id in _centers:
		if _card_rect(id).has_point(pos):
			return id
	return ""
