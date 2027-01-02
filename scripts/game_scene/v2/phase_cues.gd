extends Panel

## 只读取本席位的合法操作。动画、待答和网络抖动都不重置同一玩家阶段的提醒。
signal alert
var _last_alert: Array = []
var _warned: Array = []
var _required_spell := false

var _time_badge: PanelContainer
var _time_dot: ColorRect
var _time: Label
var _time_status: Label
var _time_bar_fill: ColorRect
var _sparks: ColorRect
var _time_max_key: Array = []
var _time_max_secs: int = 1
var _time_urgent: bool = false

const SERIF_FONT := preload("res://assets/fonts/battle_cn_serif.tres")
const COL_NORMAL := Color(0.95, 0.85, 0.56, 1.0)
const COL_WARN := Color(1.0, 0.72, 0.34, 1.0)
const COL_URGENT := Color(1.0, 0.44, 0.36, 1.0)
const COL_PAUSED := Color(0.72, 0.78, 0.88, 1.0)


func attach(button: Button) -> void:
	name = "EndCue"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	button.add_child(self)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(1, 0.8, 0.25, 0.12)
	frame.border_color = Color("fff3b0")
	frame.set_border_width_all(3)
	frame.set_corner_radius_all(8)
	frame.shadow_color = Color(1, 0.73, 0.15, 0.62)
	frame.shadow_size = 8
	add_theme_stylebox_override("panel", frame)
	set_process(false)


func attach_time(top_center: HBoxContainer) -> void:
	_time_badge = PanelContainer.new()
	_time_badge.name = "PhaseTime"
	_time_badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_time_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_badge.hide()

	var inset := StyleBoxEmpty.new()
	inset.content_margin_left = 12.0
	inset.content_margin_right = 12.0
	inset.content_margin_top = 2.0
	inset.content_margin_bottom = 4.0
	_time_badge.add_theme_stylebox_override("panel", inset)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 2)
	_time_badge.add_child(vbox)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	vbox.add_child(row)

	_time_dot = ColorRect.new()
	_time_dot.custom_minimum_size = Vector2(7, 7)
	_time_dot.pivot_offset = Vector2(3.5, 3.5)
	_time_dot.rotation_degrees = 45.0
	_time_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_time_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_dot.color = COL_NORMAL
	row.add_child(_time_dot)

	_time = Label.new()
	_time.name = "Clock"
	_time.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time.add_theme_font_override("font", SERIF_FONT)
	_time.add_theme_font_size_override("font_size", 15)
	_time.add_theme_color_override("font_color", COL_NORMAL)
	row.add_child(_time)

	_time_status = Label.new()
	_time_status.name = "Status"
	_time_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_status.add_theme_font_override("font", SERIF_FONT)
	_time_status.add_theme_font_size_override("font_size", 12)
	_time_status.add_theme_color_override("font_color", Color(0.84, 0.78, 0.64, 0.92))
	row.add_child(_time_status)

	var bar_bg := ColorRect.new()
	bar_bg.custom_minimum_size = Vector2(0, 2)
	bar_bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar_bg.color = Color(0.79, 0.64, 0.36, 0.16)
	bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(bar_bg)
	bar_bg.draw.connect(_draw_track_ends.bind(bar_bg))

	_time_bar_fill = ColorRect.new()
	_time_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_bar_fill.anchor_left = 0.0
	_time_bar_fill.anchor_top = 0.0
	_time_bar_fill.anchor_bottom = 1.0
	_time_bar_fill.anchor_right = 1.0
	_time_bar_fill.color = COL_NORMAL
	var shine := Shader.new()
	shine.code = """shader_type canvas_item;
void fragment() {
	float sweep = fract(TIME * 0.43) * 1.46 - 0.23;
	float glow = 1.0 - smoothstep(0.0, 0.20, abs(UV.x - sweep));
	COLOR.rgb = mix(COLOR.rgb * 0.68, vec3(1.0, 0.98, 0.85), glow * 0.92);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shine
	_time_bar_fill.material = material
	bar_bg.add_child(_time_bar_fill)
	_sparks = ColorRect.new()
	_sparks.name = "TimerSparks"
	_sparks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_bar_fill.add_child(_sparks)
	_sparks.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	_sparks.offset_left = -27.0
	_sparks.offset_right = 27.0
	_sparks.offset_top = -20.0
	_sparks.offset_bottom = 6.0
	var sparks_material := ShaderMaterial.new()
	sparks_material.shader = preload("res://scripts/game_scene/v2/timer_sparks.gdshader")
	_sparks.material = sparks_material

	top_center.add_child(_time_badge)


func _draw_track_ends(track: ColorRect) -> void:
	for x in [-5.0, track.size.x + 5.0]:
		var p := Vector2(x, track.size.y * 0.5)
		var a := Vector2(3, 0)
		var b := Vector2(0, 3)
		track.draw_polyline(PackedVector2Array([p-a, p-b, p+a, p+b, p-a]), Color("c9a463"), 1.0, true)


func update_time(view: Dictionary, state: Dictionary) -> void:
	if _time_badge == null:
		return
	var mine: bool = not state.is_empty() and int(state.get("seat", -2)) == int(view.get("observer", -1))
	var current: bool = not state.is_empty() \
		and int(state.get("round", -1)) == int(view.get("round", -2)) \
		and str(state.get("phase", "")) == str(view.get("phase", "")) \
		and int(state.get("actor", -1)) == int(view.get("current_player", -2)) \
		and not bool(view.get("game_over", false))
	var clock_text := ""
	var status_text := "操作完成，请结束阶段" if visible else ""
	var urgent := false
	var warn := false
	var paused := false
	var ratio := 1.0

	if current:
		var secs: int = maxi(0, int(state.get("seconds", 0)))
		var key := [int(state.get("round", -1)), str(state.get("phase", "")), int(state.get("actor", -1))]
		if key != _time_max_key:
			_time_max_key = key
			_time_max_secs = maxi(1, secs)
		elif secs > _time_max_secs:
			_time_max_secs = secs
		ratio = clampf(float(secs) / float(_time_max_secs), 0.0, 1.0)
		clock_text = "%02d:%02d" % [floori(secs / 60.0), secs % 60]
		paused = bool(state.get("paused", false))
		urgent = mine and secs <= 10 and not paused
		warn = mine and not urgent and secs <= 30 and not paused
		if state.has("blocked"):
			status_text = str(state.blocked) if mine else "等待处理必选操作"
		elif paused:
			status_text = "计时暂停"
		elif urgent:
			status_text = "超时将代做并结束" if secs > 0 else "已超时，处理中"
			if _required_spell and secs > 0:
				status_text = "超时将代用必选令咒"
			var wkey := [int(state.get("round", -1)), str(state.get("phase", "")), int(state.get("seat", -2)), int(view.get("current_player", -1))]
			if wkey != _warned:
				_warned = wkey
				alert.emit()
		elif not mine:
			status_text = "等待操作"
		elif status_text.is_empty():
			status_text = "剩余时间"

	var show := not clock_text.is_empty() or not status_text.is_empty()
	_time_badge.visible = show
	if not show:
		_time_urgent = false
		return

	_time.text = clock_text
	_time.visible = not clock_text.is_empty()
	_time_status.text = status_text
	_time_status.visible = not status_text.is_empty()
	_time_bar_fill.anchor_right = ratio if current else 1.0
	_time_bar_fill.get_parent().visible = current
	_sparks.visible = current and not paused and ratio > 0.0
	var heat := clampf((11.0 - float(state.get("seconds", 0))) / 10.0, 0.0, 1.0)
	var spark_material := _sparks.material as ShaderMaterial
	spark_material.set_shader_parameter("heat", heat)
	spark_material.set_shader_parameter("edge_bias", clampf((0.08 - ratio) / 0.08, 0.0, 1.0) - clampf((ratio - 0.92) / 0.08, 0.0, 1.0))

	var fg := COL_URGENT if urgent else (COL_WARN if warn else (COL_PAUSED if paused else COL_NORMAL))
	_time.add_theme_color_override("font_color", fg)
	_time_dot.color = fg
	_time_bar_fill.color = fg
	_time_urgent = urgent
	set_process(visible or _time_urgent)


func sync(view: Dictionary, actions: Dictionary, available: bool) -> void:
	_required_spell = actions.get("requires_spell", false)
	var actor: int = int(view.get("current_player", -1))
	visible = available and actor >= 0 and actor == int(view.get("observer", -1)) and not bool(view.get("game_over", false)) \
		and bool(actions.get("regular_play_completed", false)) and bool(actions.get("can_end", false))
	if visible and not actions.get("effects", []).is_empty():
		var spell_effect_ids := preload("res://scripts/game_scene/v2/effect_affordances.gd").declared_card_effect_ids(view, actor, true)
		for effect in actions.effects:
			if not spell_effect_ids.has(effect.get("id")):
				visible = false
				break
	set_process(visible or _time_urgent)
	if not visible:
		return
	var key := [view.get("round"), view.get("phase"), actor]
	if key != _last_alert:
		_last_alert = key
		alert.emit()


func _process(_delta: float) -> void:
	var pulse := 0.76 + 0.24 * sin(Time.get_ticks_msec() * 0.006)
	if visible:
		self_modulate.a = pulse
	if _time_badge != null and _time_urgent:
		_time_badge.modulate.a = 0.78 + 0.22 * sin(Time.get_ticks_msec() * 0.010)
	elif _time_badge != null:
		_time_badge.modulate.a = 1.0


static func blocked_look(button: Button, blocked: bool) -> void:
	if bool(button.get_meta("blocked_look", false)) == blocked:
		return
	button.set_meta("blocked_look", blocked)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
		if blocked:
			button.add_theme_color_override(color_name, Color(0.80, 0.80, 0.83, 1.0))
		else:
			button.remove_theme_color_override(color_name)
	for style_name in ["normal", "hover", "pressed"]:
		if not blocked:
			button.remove_theme_stylebox_override(style_name)
			continue
		var base := button.get_theme_stylebox(style_name)
		if base is StyleBoxFlat:
			var tinted := base.duplicate() as StyleBoxFlat
			tinted.border_color = Color(0.66, 0.66, 0.70, 1.0)
			button.add_theme_stylebox_override(style_name, tinted)
