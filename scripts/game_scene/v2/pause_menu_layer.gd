extends CanvasLayer
## 暂停菜单显示期间拦截底层界面的鼠标输入，包括滚轮。

@export var menu_theme: Theme
@export var menu_font: Font

@onready var _shield: Control = $InputShield
@onready var _menu: Control = $PauseMenu
var _previous_focus: Control


static func attach(host: Control, return_to_menu: Callable, handle_escape := true) -> CanvasLayer:
	var layer := (load("res://assets/scenes/game_scene/pause_menu_layer.tscn") as PackedScene).instantiate()
	host.add_child(layer)
	layer.set_process_unhandled_key_input(handle_escape)
	var menu: Control = layer.get_node("PauseMenu")
	menu.get_node("Box/Hint").hide()
	menu.get_node("Box/BtnQuit").hide()
	menu.get_node("Box/BtnMainMenu").pressed.connect(func():
		menu.hide()
		return_to_menu.call()
	)
	menu.get_node("Box/BtnResume").pressed.connect(menu.hide)
	AudioSettingsDialog.attach_to_pause_menu(menu)
	menu.visibility_changed.connect(layer.center_menu)
	menu.resized.connect(layer.center_menu)
	host.get_viewport().size_changed.connect(layer.center_menu)
	return layer


func _ready() -> void:
	set_process_unhandled_key_input(false)
	if menu_theme != null:
		_menu.theme = menu_theme
	else:
		_menu.add_theme_stylebox_override("panel", _menu.get_theme_stylebox("panel", "PanelContainer"))
	if menu_font != null:
		_menu.get_node("Title").add_theme_font_override("font", menu_font)
		for child in _menu.get_node("Box").get_children():
			child.add_theme_font_override("font", menu_font)
	_shield.mouse_force_pass_scroll_events = false
	_menu.visibility_changed.connect(_sync_shield)
	_sync_shield()


func _sync_shield() -> void:
	_shield.visible = _menu.visible
	if _menu.visible:
		_previous_focus = get_viewport().gui_get_focus_owner()
		($PauseMenu/Box/BtnResume as Button).grab_focus()
	elif is_instance_valid(_previous_focus) and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
		_previous_focus = null


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		toggle_menu()
		get_viewport().set_input_as_handled()


func toggle_menu() -> void:
	_menu.visible = not _menu.visible


func center_menu() -> void:
	if _menu.visible:
		_menu.position = (get_viewport().get_visible_rect().size - _menu.size) * 0.5
