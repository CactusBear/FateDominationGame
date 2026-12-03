extends Node2D

@export var center := Vector2(1110, 540)
@export var radius := Vector2(420, 420)
@export var half_span := 0.92
@export var ink := Color(0.56, 0.83, 0.88, 0.24)

func _draw() -> void:
	var column_x := [210.0, 420.0, 630.0, 1290.0, 1500.0, 1710.0]
	for column in 6:
		var points := PackedVector2Array()
		for row in 29:
			var t := float(row) / 28.0
			var y := lerpf(120.0, 960.0, t)
			var normalized_y := t * 2.0 - 1.0
			var arc_depth: float = [92.0, 116.0, 140.0, 140.0, 116.0, 92.0][column]
			var side: float = -1.0 if column < 3 else 1.0
			var x: float = column_x[column] + side * arc_depth * (1.0 - normalized_y * normalized_y)
			points.append(Vector2(x, y))
		draw_polyline(points, ink, 1.5, true)
