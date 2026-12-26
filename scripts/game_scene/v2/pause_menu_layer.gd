extends CanvasLayer
## 暂停菜单显示期间拦截整张战板上的鼠标输入，包括滚轮。

@onready var _shield: Control = $InputShield
@onready var _menu: Control = $PauseMenu


func _ready() -> void:
	_shield.mouse_force_pass_scroll_events = false
	_menu.visibility_changed.connect(_sync_shield)
	_sync_shield()


func _sync_shield() -> void:
	_shield.visible = _menu.visible
	if _menu.visible:
		($PauseMenu/Box/BtnResume as Button).grab_focus()
