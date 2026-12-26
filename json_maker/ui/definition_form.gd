extends RefCounted

# 定义编辑共用控件。由各页决定字段语义，避免将节点引用写进 JSON。
var widgets: JsonMakerUiWidgets
var _source := ""
var _digest := ""

func remember(file: String) -> void:
	_source = ProjectSettings.globalize_path(file).simplify_path() if not file.is_empty() else ""
	_digest = FileAccess.get_sha256(file) if not file.is_empty() else ""

func matches(file: String) -> bool:
	if _source.is_empty(): return false
	var target := ProjectSettings.globalize_path(file).simplify_path()
	return _source.nocasecmp_to(target) == 0 if OS.get_name() == "Windows" else _source == target

func save_error(file: String) -> String:
	if file.get_file() in MatchSaveContent.GENERATED_FILES:
		return "该文件名由游戏保留，请更换标识。"
	if matches(file) and (_digest.is_empty() or not FileAccess.file_exists(file) or FileAccess.get_sha256(file) != _digest):
		return "磁盘上的原件已变化。请另存编辑内容或重新打开原件。"
	return ""

func _init(source: JsonMakerUiWidgets) -> void:
	widgets = source

func row(parent: Control, gap := 10) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", gap)
	parent.add_child(box)
	return box

func column(parent: Control, gap := 10) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", gap)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	return box

func panel(parent: Control, width := 0) -> VBoxContainer:
	var shell := PanelContainer.new()
	shell.add_theme_stylebox_override("panel", widgets.flat(Color("24221f"), 7, 18, Color("504531")))
	if width > 0: shell.custom_minimum_size.x = width
	else: shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(shell)
	return column(shell, 12)

func title(parent: Control, text: String, size := 19) -> Label:
	var label := widgets.label(text, size, Color("f0d99b"))
	parent.add_child(label)
	return label

func button(parent: Control, key: String, text: String, action: Callable, primary := false) -> Button:
	var item := Button.new()
	item.name = key
	item.text = text
	item.custom_minimum_size.y = 34
	item.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		item.add_theme_stylebox_override("normal", widgets.flat(Color("604921"), 4, 8, Color("c9a45c")))
		item.add_theme_color_override("font_color", Color("fff1c3"))
	item.pressed.connect(action)
	parent.add_child(item)
	return item

func field(parent: Control, key: String, label: String, input: Control) -> void:
	var line := row(parent)
	var caption := widgets.label(label, 15, Color("d3c8b4"))
	caption.custom_minimum_size.x = 84
	line.add_child(caption)
	input.name = key
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.custom_minimum_size.y = 34
	line.add_child(input)

func text(parent: Control, key: String, label: String, value: String, change: Callable, hint := "") -> LineEdit:
	var input := LineEdit.new()
	input.text = value
	input.placeholder_text = hint
	input.text_changed.connect(change)
	field(parent, key, label, input)
	return input

func number(parent: Control, key: String, label: String, value: float, change: Callable, minimum := -9007199254740991.0) -> SpinBox:
	var input := widgets.spin(value, false)
	input.allow_lesser = false
	input.min_value = minimum
	input.value_changed.connect(func(next): change.call(int(next)))
	field(parent, key, label, input)
	return input

func toggle(parent: Control, key: String, label: String, value: bool, change: Callable) -> CheckBox:
	var input := CheckBox.new()
	input.name = key
	input.text = label
	input.button_pressed = value
	input.toggled.connect(change)
	parent.add_child(input)
	return input

func choice(parent: Control, key: String, label: String, items: Array, selected: String, change: Callable) -> OptionButton:
	var input := OptionButton.new()
	var picked := -1
	for i in items.size():
		var pair = items[i]
		input.add_item(str(pair[1]))
		input.set_item_metadata(i, str(pair[0]))
		if str(pair[0]) == selected:
			picked = i
	if picked >= 0:
		input.select(picked)
	input.item_selected.connect(func(index: int):
		change.call(str(input.get_item_metadata(index))))
	field(parent, key, label, input)
	return input
