extends RefCounted

const Clock = preload("res://scripts/net/authority/phase_clock.gd")
const LABELS := {"prepare":"准备", "outpost":"前哨", "action":"行动", "battle":"战斗"}
var _open := Button.new()
var _dialog := ConfirmationDialog.new()
var _inputs := {}
var _current: Dictionary = {}

func attach(screen, row: Control) -> void:
	_open.text = "限时"
	_open.hide()
	row.add_child(_open)
	_dialog.title = "玩家阶段限时"
	_dialog.ok_button_text = "应用"
	_dialog.cancel_button_text = "取消"
	screen.add_child(_dialog)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_dialog.add_child(box)
	for phase in LABELS:
		var field := SpinBox.new()
		field.prefix = LABELS[phase]
		field.suffix = "秒"
		field.min_value = Clock.MIN_SECONDS
		field.max_value = Clock.MAX_SECONDS
		_inputs[phase] = field
		box.add_child(field)
	var help := Label.new()
	help.text = "每位玩家单独计时。断线暂停。\n超时将代做必选操作并结束阶段。"
	box.add_child(help)
	_open.pressed.connect(func():
		for phase in LABELS: _inputs[phase].value = _current[phase]
		_dialog.popup_centered(Vector2i(410, 300)))
	_dialog.confirmed.connect(func():
		if not screen._owner or screen.session.view.get("phase") != "lobby": return
		var values := {}
		for phase in LABELS:
			if _inputs[phase].get_line_edit().has_focus(): _inputs[phase].apply()
			values[phase] = int(_inputs[phase].value)
		if values != _current and screen.session.request("settings", {"changes":{"phase_seconds":values}}) != OK:
			screen.status.text = "阶段限时未发送，请重试")

func refresh(settings: Dictionary, editable: bool, in_lobby: bool) -> void:
	_current = settings.get("phase_seconds", Clock.DEFAULTS)
	_open.visible = in_lobby
	_open.disabled = not editable
	if not editable: _dialog.hide()
	var hints := PackedStringArray()
	for phase in LABELS: hints.append("%s %d 秒" % [LABELS[phase], _current[phase]])
	_open.tooltip_text = " · ".join(hints)
