extends Panel

## 只读取本席位的合法操作。动画、待答和网络抖动都不重置同一玩家阶段的提醒。
signal alert
var _last_alert: Array = []
var _warned: Array = []
var _time: Label
var _required_spell := false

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

func attach_time(header: HBoxContainer) -> void:
	_time = Label.new()
	_time.name = "PhaseTime"
	_time.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time.add_theme_font_size_override("font_size", 18)
	_time.hide()
	header.add_child(_time)

func update_time(view: Dictionary, state: Dictionary) -> void:
	var mine: bool = state.get("seat", -2) == view.get("observer", -1)
	var current: bool = not state.is_empty() and state.round == view.get("round") and state.phase == view.get("phase") \
		and state.actor == view.get("current_player") and not view.get("game_over", false)
	var label := "操作完成，请结束阶段" if visible else ""
	var urgent := false
	if current:
		var secs: int = state.seconds
		var prefix := "%02d:%02d  " % [floori(secs / 60.0), secs % 60]
		urgent = mine and secs <= 10 and not state.paused
		if state.has("blocked"):
			label = str(state.blocked) if mine else "等待玩家处理必选操作"
		elif state.paused:
			label = "计时暂停"
		elif urgent:
			label = "超时将代做必选操作并结束阶段" if secs > 0 else "已超时，正在处理必选操作"
			if _required_spell and secs > 0: label = "超时将代用必选令咒、完成必选操作并结束阶段"
			var key := [state.round, state.phase, state.seat, view.get("current_player")]
			if key != _warned:
				_warned = key
				alert.emit()
		elif not mine:
			label = "等待玩家操作"
		label = prefix + label
	if _time.text != label:
		_time.text = label
		_time.visible = not label.is_empty()
		_time.add_theme_color_override("font_color", Color("ff9a75") if urgent else Color("ffeaad"))

func sync(view: Dictionary, actions: Dictionary, available: bool) -> void:
	_required_spell = actions.get("requires_spell", false)
	var actor: int = view.get("current_player", -1)
	visible = available and actor >= 0 and actor == view.get("observer") and not view.get("game_over", false) \
		and actions.get("regular_play_completed", false) and actions.get("can_end", false) and actions.get("effects", []).is_empty()
	set_process(visible)
	if not visible: return
	var key := [view.get("round"), view.get("phase"), actor]
	if key != _last_alert:
		_last_alert = key
		alert.emit()

func _process(_delta: float) -> void:
	self_modulate.a = 0.76 + 0.24 * sin(Time.get_ticks_msec() * 0.006)

static func blocked_look(button: Button, blocked: bool) -> void:
	if bool(button.get_meta("blocked_look", false)) == blocked: return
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
