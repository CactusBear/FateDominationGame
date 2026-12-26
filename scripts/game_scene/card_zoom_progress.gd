extends Control

const DIAMETER := 30.0
const RADIUS := 10.0
const OPENING := Color("ffe2a1")
const CLOSING := Color("a1defd")

var _progress := 0.0
var _opening := true


static func update_ring(board: Control, ring_name: String, target: Control, progress: float, opening: bool) -> void:
	var ring = board.get_node_or_null(ring_name)
	if target == null:
		if ring != null:
			ring.hide()
		return
	if ring == null:
		ring = new()
		ring.name = ring_name
		ring.size = Vector2(DIAMETER, DIAMETER)
		ring.z_index = board.get_node("HoverZoom").z_index + 1
		ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
		board.add_child(ring)
	var rect := target.get_global_rect()
	var corner := Vector2(rect.end.x, rect.position.y)
	var viewport_rect := board.get_viewport_rect().grow(-DIAMETER * 0.5)
	ring.global_position = corner.clamp(viewport_rect.position, viewport_rect.end) - Vector2.ONE * DIAMETER * 0.5
	ring._progress = clampf(progress, 0.0, 1.0)
	ring._opening = opening
	ring.show()
	ring.queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	draw_circle(center, DIAMETER * 0.5 - 1.0, Color(0.03, 0.05, 0.09, 0.94), true, -1.0, true)
	draw_arc(center, RADIUS, 0.0, TAU, 36, Color("5b6679"), 2.0, true)
	if _progress > 0.0:
		var start := -PI * 0.5
		var sweep := TAU * _progress
		draw_arc(center, RADIUS, start if _opening else start - sweep, start + sweep if _opening else start, 36, OPENING if _opening else CLOSING, 3.0, true)
