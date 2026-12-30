extends RefCounted
## 通用弹窗拖拽移动与八向边缘缩放控制器（纯表现层，不接触规则状态）。
## 使用全局鼠标坐标计算位移与尺寸，避免快速拖出边缘时脱手；右下角绘制暗金斜纹缩放角标。

const EDGE_MARGIN := 10.0
const CORNER_MARGIN := 16.0
const GRIP_COLOR := Color(0.84, 0.69, 0.39, 0.62)
const GRIP_COLOR_HOVER := Color(0.96, 0.84, 0.54, 0.95)

var _panel: Control
var _board: Control
var _min_size := Vector2(420, 260)
var _on_resized: Callable = Callable()
var _grip: Control

var _mode := "" # "" | "move" | "resize"
var _edges := Vector4.ZERO # x=left, y=top, z=right, w=bottom (1=active)
var _press_mouse := Vector2.ZERO
var _press_rect := Rect2()


static func attach(board: Control, panel: Control, min_size: Vector2 = Vector2(480, 320), on_resized: Callable = Callable()) -> void:
	if board == null or panel == null:
		return
	if panel.has_meta("_drag_resize_ctrl"):
		return
	var ctrl = load("res://scripts/game_scene/v2/modal_drag_resize.gd").new()
	ctrl._board = board
	ctrl._panel = panel
	ctrl._min_size = min_size
	ctrl._on_resized = on_resized
	panel.set_meta("_drag_resize_ctrl", ctrl)
	# 复用既有 meta，防止 battle_board_v2._open_confirmation_panel 重复挂旧拖拽处理器
	panel.set_meta("drag_enabled", true)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_pass_through_passive_children(panel)
	ctrl._build_corner_grip()
	panel.gui_input.connect(ctrl._on_panel_input)
	panel.mouse_exited.connect(ctrl._on_mouse_exited)


static func _pass_through_passive_children(node: Node) -> void:
	for child in node.get_children():
		if child is Button or child is ScrollContainer or child is LineEdit or child is TextEdit or child is Range:
			continue
		if child is TextureRect and child.has_meta("select_card"):
			continue
		if child is Control:
			(child as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pass_through_passive_children(child)


func _build_corner_grip() -> void:
	var grip := _CornerGrip.new()
	grip.name = "_ResizeGrip"
	grip.mouse_filter = Control.MOUSE_FILTER_STOP
	grip.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	grip.anchor_left = 1.0
	grip.anchor_right = 1.0
	grip.anchor_top = 1.0
	grip.anchor_bottom = 1.0
	grip.offset_left = -22.0
	grip.offset_right = -2.0
	grip.offset_top = -22.0
	grip.offset_bottom = -2.0
	grip.z_index = 20
	grip.gui_input.connect(_on_grip_input)
	grip.mouse_entered.connect(func() -> void: grip.set_hovered(true))
	grip.mouse_exited.connect(func() -> void: grip.set_hovered(false))
	_panel.add_child(grip)
	_grip = grip


func _on_grip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_begin_drag("resize", Vector4(0, 0, 1, 1))
		else:
			_end_drag()
		_grip.accept_event()
	elif event is InputEventMouseMotion and _mode == "resize":
		_apply_drag()
		_grip.accept_event()


func _detect_edges(local_pos: Vector2) -> Vector4:
	var sz := _panel.size
	var l := 1.0 if local_pos.x <= EDGE_MARGIN else 0.0
	var r := 1.0 if local_pos.x >= sz.x - EDGE_MARGIN else 0.0
	var t := 1.0 if local_pos.y <= EDGE_MARGIN else 0.0
	var b := 1.0 if local_pos.y >= sz.y - EDGE_MARGIN else 0.0
	# 扩大右下角/四角命中区，便于精确拖拽
	if local_pos.x >= sz.x - CORNER_MARGIN and local_pos.y >= sz.y - CORNER_MARGIN:
		r = 1.0
		b = 1.0
	elif local_pos.x <= CORNER_MARGIN and local_pos.y <= CORNER_MARGIN:
		l = 1.0
		t = 1.0
	elif local_pos.x >= sz.x - CORNER_MARGIN and local_pos.y <= CORNER_MARGIN:
		r = 1.0
		t = 1.0
	elif local_pos.x <= CORNER_MARGIN and local_pos.y >= sz.y - CORNER_MARGIN:
		l = 1.0
		b = 1.0
	return Vector4(l, t, r, b)


func _cursor_for_edges(edges: Vector4) -> Control.CursorShape:
	var h := edges.x > 0.0 or edges.z > 0.0
	var v := edges.y > 0.0 or edges.w > 0.0
	if (edges.x > 0.0 and edges.y > 0.0) or (edges.z > 0.0 and edges.w > 0.0):
		return Control.CURSOR_FDIAGSIZE
	if (edges.z > 0.0 and edges.y > 0.0) or (edges.x > 0.0 and edges.w > 0.0):
		return Control.CURSOR_BDIAGSIZE
	if h:
		return Control.CURSOR_HSIZE
	if v:
		return Control.CURSOR_VSIZE
	return Control.CURSOR_ARROW


func _on_panel_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var edges := _detect_edges(event.position)
			if edges != Vector4.ZERO:
				_begin_drag("resize", edges)
			else:
				_begin_drag("move", Vector4.ZERO)
		else:
			_end_drag()
		_panel.accept_event()
	elif event is InputEventMouseMotion:
		if _mode != "":
			_apply_drag()
			_panel.accept_event()
		else:
			var edges := _detect_edges(event.position)
			_panel.mouse_default_cursor_shape = _cursor_for_edges(edges)


func _on_mouse_exited() -> void:
	if _mode == "":
		_panel.mouse_default_cursor_shape = Control.CURSOR_ARROW


func _begin_drag(mode: String, edges: Vector4) -> void:
	_mode = mode
	_edges = edges
	_press_mouse = _panel.get_global_mouse_position()
	_press_rect = Rect2(_panel.global_position, _panel.size)
	_raise_panel()


func _end_drag() -> void:
	_mode = ""
	_edges = Vector4.ZERO


func _apply_drag() -> void:
	if _board == null or not is_instance_valid(_board) or not is_instance_valid(_panel):
		return
	var vp := _board.get_viewport_rect()
	var delta := _panel.get_global_mouse_position() - _press_mouse
	_panel.set_meta("_modal_dragged", true)
	if _mode == "move":
		var pos := _press_rect.position + delta
		_panel.global_position = Vector2(
			clampf(pos.x, vp.position.x, maxf(vp.position.x, vp.end.x - _panel.size.x)),
			clampf(pos.y, vp.position.y, maxf(vp.position.y, vp.end.y - _panel.size.y))
		)
		return

	var left := _press_rect.position.x
	var top := _press_rect.position.y
	var right := _press_rect.end.x
	var bottom := _press_rect.end.y
	if _edges.x > 0.0:
		left = clampf(left + delta.x, vp.position.x, right - _min_size.x)
	if _edges.z > 0.0:
		right = clampf(right + delta.x, left + _min_size.x, vp.end.x)
	if _edges.y > 0.0:
		top = clampf(top + delta.y, vp.position.y, bottom - _min_size.y)
	if _edges.w > 0.0:
		bottom = clampf(bottom + delta.y, top + _min_size.y, vp.end.y)

	_panel.global_position = Vector2(left, top)
	_panel.size = Vector2(maxf(_min_size.x, right - left), maxf(_min_size.y, bottom - top))
	if _on_resized.is_valid():
		_on_resized.call(_panel)


func _raise_panel() -> void:
	var parent := _panel.get_parent()
	if parent == null:
		return
	var idx := parent.get_child_count() - 1
	if parent.get_child(idx) != _panel:
		parent.move_child(_panel, idx)


class _CornerGrip extends Control:
	var _hovered := false

	func set_hovered(val: bool) -> void:
		if _hovered != val:
			_hovered = val
			queue_redraw()

	func _draw() -> void:
		var col := GRIP_COLOR_HOVER if _hovered else GRIP_COLOR
		var w := size.x
		var h := size.y
		for step in [5.0, 10.0, 15.0]:
			draw_line(Vector2(w - step, h - 2.0), Vector2(w - 2.0, h - step), col, 1.4, true)
