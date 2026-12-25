extends Control

signal area_clicked(id: String)
signal edge_clicked(index: int)

const BASE := Vector2(800, 520)
const HALF := Vector2(84, 33)
const GOLD := Color("efc270")
const INK := Color("101622")
const ROUTE := Color("75e4ce")
const STEPS := 32

class Link:
	var index: int
	var label: String
	var hint: String
	var color: Color
	var points := PackedVector2Array()
	var badge: Rect2

var _links: Array[Link] = []
var _edges: Array
var _selected: int
var _route: Array
var _hover: Variant
var _areas := {}
var _centers := {}
var _moved := {}
var _map_id := ""
var _origin := ""
var _pressed := ""
var _start := Vector2.ZERO
var _offset := Vector2.ZERO
var _dragging := false

func reset_layout() -> void:
	_moved.clear()
	_pressed = ""

static func edge_cost(edge: Dictionary, area: Dictionary) -> int:
	return int(edge.get("cost", area.get("move_cost", 0)))

func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	resized.connect(_layout)
	mouse_exited.connect(_set_hover.bind(null))

func display(data: Dictionary, selected: int, origin: String, route_ids: Array) -> void:
	if _map_id != data.get("id", ""):
		_moved.clear()
	_map_id = data.get("id", "")
	_origin = origin
	_edges = data.get("edges", [])
	_selected = selected
	_route = route_ids
	_areas.clear()
	for area in data.get("areas", []):
		if area is Dictionary and not str(area.get("id", "")).is_empty():
			_areas[str(area.id)] = area
	for id in _moved.keys():
		if not _areas.has(id):
			_moved.erase(id)
	_pressed = ""
	_set_hover(null)
	_layout()

func _layout() -> void:
	var count := _areas.size()
	var bounds := BASE.max(Vector2(88, 63) * count)
	var field := bounds.max(size)
	_centers.clear()
	var ids := _areas.keys()
	for i in count:
		var angle := PI + TAU * i / count
		if count == 4:
			angle = [PI, -PI / 2, PI / 2, 0.0][i]
		var center := field / 2
		if count > 1:
			center += Vector2.from_angle(angle) * (center - Vector2(122, 100))
		_centers[ids[i]] = _moved.get(ids[i], center.round())
	for pos: Vector2 in _moved.values():
		bounds = bounds.max(pos + HALF + Vector2(20, 20))
	custom_minimum_size = bounds
	_build_links()
	queue_redraw()

func _build_links() -> void:
	_links.clear()
	var groups := {}
	for i in _edges.size():
		var edge = _edges[i]
		if not edge is Dictionary or not _areas.has(edge.get("from")) or not _areas.has(edge.get("to")):
			continue
		var pair := [edge.from, edge.to]
		pair.sort()
		groups.get_or_add(pair, []).append(i)
	for group: Array in groups.values():
		for lane in group.size():
			var link := Link.new()
			link.index = group[lane]
			var edge: Dictionary = _edges[link.index]
			var a: Vector2 = _centers[edge.from]
			var b: Vector2 = _centers[edge.to]
			var cost := edge_cost(edge,_areas[edge.from])
			link.label = str(cost)
			link.hint = "%s  ·  %s → %s\n%s %s" % [edge.get("id", ""), edge.from, edge.to, "指定费用" if edge.has("cost") else "离开费用", cost]
			link.color = ROUTE if edge.get("id") in _route else Color("a4b4cd")
			if a == b:
				var rise := (78.0 + 36 * lane) * (-1 if a.y >= 98 + lane * 36 else 1)
				var bend := Vector2(86 + 18 * lane, rise / 0.75)
				for step in STEPS + 1:
					link.points.append(a.bezier_interpolate(a + bend, a + Vector2(-bend.x, bend.y), b, float(step) / STEPS))
			else:
				# 两个方向共用同一法线，避免反向边与正向边重合。
				var normal := (b - a).normalized().orthogonal()
				if edge.from > edge.to:
					normal = -normal
				var offset := ((group.size() - 1) * 0.5 - lane) * 48.0
				for step in STEPS + 1:
					var t := float(step) / STEPS
					link.points.append(a.lerp(b, t) + normal * offset * 4 * t * (1 - t))
			_links.append(link)
	for link in _links:
		_place_price(link)

func _place_price(link: Link) -> void:
	var font := get_theme_default_font()
	var width := font.get_string_size(link.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var badge_size := Vector2(maxf(38, width + 18), 26)
	var best := INF
	for step in [16, 12, 20, 10, 22, 14, 18]:
		var badge := Rect2((link.points[step] - badge_size / 2).round(), badge_size)
		var penalty := 0
		for id in _centers:
			if _card(id).grow(14).intersects(badge):
				penalty += 20
		for other in _links:
			if other == link:
				continue
			if other.badge.has_area() and other.badge.grow(5).intersects(badge):
				penalty += 10
			for point in other.points:
				if badge.grow(5).has_point(point):
					penalty += 1
					break
		if penalty < best:
			link.badge = badge
			best = penalty
		if penalty == 0:
			break

func _card(id: String) -> Rect2:
	return Rect2(_centers[id] - HALF, HALF * 2)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), INK)
	for x in range(20, int(size.x), 32):
		for y in range(20, int(size.y), 32):
			draw_circle(Vector2(x, y), 1, Color("293348"))
	if _centers.is_empty():
		_text(size / 2, "添加战区后，可在这里绘制连线", 17, Color("a4b4cd"), size.x)
	for link in _links:
		var color := _link_color(link)
		draw_polyline(link.points, INK, 7, true)
		draw_polyline(link.points, color, 3 if color == GOLD or color == ROUTE else 2, true)
		var target := _card(_edges[link.index].to).grow(5)
		for step in range(STEPS, 0, -1):
			var p := link.points[step - 1]
			if not target.has_point(p):
				var direction := p.direction_to(link.points[step])
				var base := p - direction * 13
				var side := direction.orthogonal() * 6
				draw_colored_polygon([p, base + side, base - side], color)
				break
	for link in _links:
		var color := _link_color(link)
		_box(link.badge, color if link.index == _selected else INK, color, 12)
		_text(link.badge.get_center(), link.label, 16, INK if link.index == _selected else color, link.badge.size.x)
	for id in _centers:
		var rect := _card(id)
		var active: bool = id == _origin
		var border := GOLD if active or is_same(_hover, id) else Color("687995")
		_box(rect.grow(4), INK, INK, 11)
		_box(rect, Color("403221") if active else Color("202b3d"), border, 8)
		draw_line(rect.position + Vector2(56, 0), rect.position + Vector2(112, 0), GOLD, 3)
		_text(rect.get_center() + Vector2(0, -10), str(_areas[id].get("name", "")), 18, Color.WHITE, 150)
		_text(rect.get_center() + Vector2(0, 14), id, 13, GOLD, 150)

func _link_color(link: Link) -> Color:
	if link.index == _selected:
		return GOLD
	return Color.WHITE if is_same(_hover, link.index) else link.color

func _box(rect: Rect2, fill: Color, border: Color, radius: int) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	draw_style_box(style, rect)

func _text(center: Vector2, value: String, pixels: int, color: Color, width: float) -> void:
	var font := get_theme_default_font()
	var baseline := center + Vector2(-width / 2, font.get_ascent(pixels) - font.get_height(pixels) / 2)
	draw_string(font, baseline.round(), value, HORIZONTAL_ALIGNMENT_CENTER, width, pixels, color)

func _hit(pos: Vector2) -> Variant:
	for id in _centers:
		if _card(id).has_point(pos):
			return id
	for link in _links:
		if link.badge.has_point(pos):
			return link.index
	var nearest: Variant = null
	var distance := 9.0
	for link in _links:
		for i in STEPS:
			var point := Geometry2D.get_closest_point_to_segment(pos, link.points[i], link.points[i + 1])
			if pos.distance_to(point) < distance:
				distance = pos.distance_to(point)
				nearest = link.index
	return nearest

func _set_hover(hit: Variant) -> void:
	if is_same(_hover, hit):
		return
	_hover = hit
	mouse_default_cursor_shape = CURSOR_POINTING_HAND if hit != null else CURSOR_ARROW
	tooltip_text = ""
	if hit is String:
		tooltip_text = "%s · %s\n拖动调整位置" % [_areas[hit].get("name", ""), hit]
	elif hit is int:
		for link in _links:
			if link.index == hit:
				tooltip_text = link.hint
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if _pressed == "":
			_set_hover(_hit(event.position))
		elif _dragging or _start.distance_to(event.position) > 5:
			_dragging = true
			_moved[_pressed] = (event.position + _offset).max(HALF + Vector2(18, 18))
			_layout()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var hit: Variant = _hit(event.position)
			if hit is String:
				_pressed = hit
				_start = event.position
				_offset = _centers[hit] - _start
				_dragging = false
			elif hit is int:
				edge_clicked.emit(hit)
		elif _pressed != "":
			var id := _pressed
			_pressed = ""
			if not _dragging and _card(id).has_point(event.position):
				area_clicked.emit(id)
