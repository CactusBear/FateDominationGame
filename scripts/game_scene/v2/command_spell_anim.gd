extends RefCounted
## 与公开战报同序。只消费新增加的使用记录，不根据资源增减或效果文本猜测。
const Layers = preload("res://scripts/game_scene/v2/match_settlement_layers.gd")
const DURATION := 1.35
var _layer: CanvasLayer
var _veil: ColorRect
var _circle: Layers.MagicCircle
var _crest: Crest
var _cursor := -1
var _elapsed := 0.0

func is_busy() -> bool:
	return is_instance_valid(_layer) and _layer.visible

func sync(board: Control, view: Dictionary, delta: float) -> void:
	var uses: Array = view.get("command_spell_uses", [])
	var replay: bool = board.network_session != null and board.network_session.get("read_only_replay") == true
	# 新建、重连、回滚或旧版快照先对齐历史。录像跳转不追播沿途的令咒。
	if _cursor < 0 or uses.size() < _cursor or replay or view.get("game_over", false) or not view.has("command_spell_uses"):
		_cursor = uses.size() if view.has("command_spell_uses") else -1
		if is_busy(): _layer.hide()
		return
	if not is_busy():
		if _cursor == uses.size(): return
		if not is_instance_valid(_layer): _build(board)
		var actor := int(uses[_cursor])
		_cursor += 1
		_crest.caster = board._player_name(actor).strip_edges().left(18)
		if _crest.caster.is_empty(): _crest.caster = "玩家 %d" % actor
		_elapsed = 0.0
		_layer.show()
	_elapsed += delta
	if _elapsed >= DURATION:
		_layer.hide()
		return
	var t := _elapsed / DURATION
	var alpha := smoothstep(0.0, 0.09, t) * (1.0 - smoothstep(0.72, 1.0, t))
	var bounds := board.get_viewport_rect().size
	var radius := minf(bounds.x, bounds.y) * 0.345
	var center := bounds * Vector2(0.5, 0.414)
	var spread := 0.55 + 0.45 * ease(minf(t / 0.23, 1.0), 0.24) + 0.14 * t
	_circle.size = Vector2.ONE * radius * 2.0 * spread
	_circle.position = center - _circle.size * 0.5
	_circle.age = 0.8 + _elapsed * 2.1
	_circle.modulate.a = alpha
	_circle.queue_redraw()
	_crest.modulate.a = alpha
	_crest.radius = radius
	_crest.center = center
	_crest.progress = t
	_crest.queue_redraw()
	_veil.modulate.a = alpha

func _build(board: Control) -> void:
	_layer = CanvasLayer.new()
	_layer.name = "CommandSpell"
	_layer.layer = 101
	board.add_child(_layer)
	_veil = ColorRect.new()
	_veil.color = Color(0.045, 0.006, 0.028, 0.70)
	_circle = Layers.MagicCircle.new()
	_circle.accent = Color("ff504d")
	_circle.accent_light = Color("ffebbc")
	_circle.aura = Color("ff9e58")
	_circle.ring_text = "COMMAND SPELL   ◆   ".repeat(4)
	_crest = Crest.new()
	for item: Control in [_veil, _circle, _crest]:
		item.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_layer.add_child(item)
		if item != _circle: item.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

class Crest extends Control:
	const FONT := preload("res://assets/fonts/battle_cn_serif.tres")
	const RED := Color("ff263b")
	const LIGHT := Color("ffe5b7")
	var caster: String
	var progress: float
	var radius: float
	var center: Vector2

	func _draw() -> void:
		var burst := ease(clampf((progress - 0.12) / 0.67, 0.0, 1.0), 0.45)
		draw_arc(center, radius * (0.18 + burst * 1.57), 0.0, TAU, 128, Color(RED, 0.72 * (1.0 - burst)), 3.0, true)
		for i in 72:
			var direction := Vector2.from_angle(i * 2.4)
			var length_factor := 0.8 + fmod(i * 0.73, 1.0)
			var tip := center + direction * radius * (0.28 + burst * length_factor)
			var tail := direction * radius * 0.18 * (1.0 - burst)
			draw_line(tip, tip - tail, Color(RED, 0.64), 1.5, true)
			draw_circle(tip, length_factor, LIGHT, true, -1.0, true)
		# 四片印记从外向内合拢，亮起后逐渐熄灭。沿用棋盘小令咒的外形。
		var converge := 1.0 - ease(minf(progress / 0.19, 1.0), 0.28)
		var unit := radius * (1.0 + converge * 0.35) / 43.0
		draw_set_transform(center, 0.0, Vector2.ONE * unit)
		_shard([Vector2(0,-25), Vector2(5,-14), Vector2(2,-4), Vector2(0,-8), Vector2(-2,-4), Vector2(-5,-14)], Vector2.UP * 12.0 * converge)
		for side in [-1.0, 1.0]:
			_shard([Vector2(17*side,-14), Vector2(7*side,-9), Vector2(3*side,2), Vector2(7*side,0), Vector2(7*side,6), Vector2(13*side,-2)], Vector2(side,-0.4) * 12.0 * converge)
		_shard([Vector2(-2,-1), Vector2(2,-1), Vector2(5,10), Vector2(0,25), Vector2(-5,10)], Vector2.DOWN * 12.0 * converge)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		var base := Vector2(0.0, center.y + radius * 1.29)
		_text(base, "令 咒 发 动", roundi(radius * 0.196), Color("fff1d6"))
		_text(base + Vector2.DOWN * radius * 0.17, caster, roundi(radius * 0.105), LIGHT)

	func _shard(points: PackedVector2Array, offset: Vector2) -> void:
		for i in points.size(): points[i] += offset
		var edge := points.duplicate()
		edge.append(points[0])
		for width in [7.0, 4.0, 2.0]:
			draw_polyline(edge, Color(RED, 0.13), width, true)
		var flash := 1.0 - smoothstep(0.16, 0.4, progress)
		var colors := PackedColorArray()
		for point in points:
			var hot := 1.0 - smoothstep(0.0, 25.0, point.length())
			var ruby := Color("940724").lerp(RED, hot * 0.85)
			colors.append(ruby.lerp(LIGHT, 0.65 * flash + 0.31 * hot * hot))
		draw_polygon(points, colors)
		draw_polyline(edge, LIGHT, 0.48, true)

	func _text(pos: Vector2, text: String, font_size: int, tint: Color) -> void:
		draw_string_outline(FONT, pos, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, 6, Color("390414"))
		draw_string(FONT, pos, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, tint)
