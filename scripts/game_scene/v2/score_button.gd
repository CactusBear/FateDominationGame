extends Button

## 角饰随按钮的绘制状态更新，不添加额外的输入节点。
func _draw() -> void:
	var mode := get_draw_mode()
	var hover := mode == DRAW_HOVER
	var down := mode == DRAW_PRESSED or mode == DRAW_HOVER_PRESSED
	var gold := Color("ffdf91") if hover else Color("c8a15a")
	var light := Color("fff0bf") if hover else Color("f6d48b")
	if disabled or down:
		gold = gold.darkened(0.5 if disabled else 0.2)
		light = gold
	var w := size.x - 1.0
	var h := size.y - 1.0
	var frame := PackedVector2Array([Vector2(7, 0), Vector2(w-7, 0), Vector2(w, 7), Vector2(w, h-7), Vector2(w-7, h), Vector2(7, h), Vector2(0, h-7), Vector2(0, 7), Vector2(7, 0)])
	draw_polyline(frame, gold, 1.0, true)
	for side in [-1, 1]:
		var x := 0.0 if side == 1 else w
		var mid := Vector2(x + side * 18, h * 0.5)
		var axis := Vector2(side, 0)
		var tip := Vector2(0, 5)
		draw_polyline(PackedVector2Array([mid-tip, mid+axis*4, mid+tip, mid-axis*4, mid-tip]), gold, 1.0, true)
		draw_colored_polygon(PackedVector2Array([mid-tip*0.55, mid+axis*2, mid+tip*0.55, mid-axis*2]), light)
		draw_line(mid-axis*12, mid-axis*4, gold)
		draw_line(mid+axis*4, mid+axis*14, gold)
		for edge in [-1, 1]:
			var corner := Vector2(x, 0 if edge == 1 else h)
			var inset := Vector2(0, edge)
			draw_polyline(PackedVector2Array([corner+axis*3+inset*12, corner+axis*3+inset*8, corner+axis*8+inset*3, corner+axis*25+inset*3]), Color(gold, 0.7), 1.0, true)
			draw_line(corner+axis*7, corner+axis*19, light, 1.0)
