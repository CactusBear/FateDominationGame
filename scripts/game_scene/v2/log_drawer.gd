extends Control

signal requested

const Sections := preload("res://scripts/game_scene/battle_io/shared_view_sections.gd")
const LogDisplay := preload("res://scripts/ui/text/game_log_display.gd")

@onready var button: Button = $"../Top/LogButton"
@onready var panel: Panel = $Panel
var motion: Tween
var closing := false
var leave := Timer.new()

func _ready() -> void:
	leave.one_shot = true
	leave.wait_time = 0.18
	add_child(leave)
	leave.timeout.connect(collapse)
	button.mouse_entered.connect(_request)
	button.pressed.connect(_request)
	var inset := StyleBoxEmpty.new()
	inset.content_margin_bottom = 6.0
	for state in ["normal", "hover", "pressed", "disabled"]:
		button.add_theme_stylebox_override(state, inset)
	button.add_theme_color_override("font_hover_color", Color("fff1bd"))
	button.add_theme_color_override("font_pressed_color", Color("dcb470"))
	button.draw.connect(_arrow)
	button.resized.connect(_align)
	$Panel/Close.pressed.connect(collapse)
	panel.draw.connect(func(): panel.draw_line(Vector2(16, 48), Vector2(panel.size.x - 16, 48), Color("8a693e")))
	visibility_changed.connect(_visibility_changed)
	set_process_input(false)

func _arrow() -> void:
	var center := Vector2(button.size.x * 0.5, button.size.y - 6.0)
	var opened := visible and not closing
	var dy := -4.5 if opened else 4.5
	var color := Color("ffdf98") if opened else Color("d6b367")
	if button.disabled: color = Color("806f54")
	var rim := Color("debf79") if opened else Color("8a6a32")
	var w := button.size.x - 0.5
	var y := center.y - 0.5
	button.draw_polyline(PackedVector2Array([Vector2(center.x - 15, y), Vector2(0.5, y), Vector2(0.5, 0.5), Vector2(w, 0.5), Vector2(w, y), Vector2(center.x + 15, y)]), rim, 1.0)
	var tip := center + Vector2(0, dy)
	for side in [-1, 1]:
		var wing := center + Vector2(7 * side, -0.5)
		button.draw_line(tip, wing, color, 1.6, true)
		button.draw_circle(wing + Vector2(5 * side, 0), 1.15, color, true, -1, true)

func _request() -> void:
	leave.stop()
	if button.disabled: return
	if closing: expand()
	elif not visible: requested.emit()

func _align() -> void:
	var anchor: Vector2 = get_parent().get_global_transform().affine_inverse() * button.get_global_rect().end
	position = Vector2(maxf(0, anchor.x - panel.size.x), anchor.y)
	size.x = panel.size.x

func open_snapshot(snapshot: Dictionary) -> void:
	var lines: Array = snapshot.get("public_log", []).duplicate()
	lines.reverse()
	var summary := Sections.public_battle_result_lines(snapshot.get("battle_result", {}), snapshot.get("players", []))
	if not summary.is_empty():
		lines = summary + [""] + lines
	if lines.is_empty(): lines.append("暂无公开日志")
	LogDisplay.render($Panel/Entries, PackedStringArray(lines))
	expand()

func expand() -> void:
	_align()
	show()
	_animate(false)

func collapse() -> void:
	if visible and not closing: _animate(true)

func _animate(shut: bool) -> void:
	closing = shut
	button.queue_redraw()
	if motion: motion.kill()
	motion = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	motion.tween_property(self, "size:y", 0.0 if shut else panel.size.y, 0.12 if shut else 0.18)
	if shut: motion.tween_callback(hide)

func _visibility_changed() -> void:
	set_process_input(visible)
	if not visible:
		leave.stop()
		if motion: motion.kill()
		closing = false
		size.y = 0
	button.queue_redraw()

func _input(event: InputEvent) -> void:
	if not event is InputEventMouse: return
	if button.get_global_rect().has_point(event.position) or panel.get_global_rect().has_point(event.position):
		leave.stop()
	elif leave.is_stopped() and not closing:
		leave.start()
