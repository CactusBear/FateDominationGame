extends PanelContainer

const First = preload("res://scripts/game_scene/tutorial/first_round.gd")
const DisplayText = preload("res://scripts/game_scene/tutorial/display_text.gd")
const Lessons = preload("res://scripts/game_scene/tutorial/match_lessons.gd")
const GOLD := Color("f3d594")
const INK := Color("09101eef")
const OBSTRUCTIONS := ["HoverZoom", "HoverDesc", "LogBrowser", "CardBrowser", "ModalLayer/OpponentDrawer", "PauseLayer/PauseMenu"]
const BASICS := [
	["你与六名电脑争夺圣杯", "战斗比合计威力，夺杯看累计战果。准备补牌，前哨部署，行动出牌，战斗结算。每个阶段轮流行动。"],
	First.LOOK,
	["地图  /  选一处部署", Lessons.SHINTO_REVEAL_RULE + "工房补魔力。看看卷轴上的牌面和空席，直接部署优先拿最好的空位。"],
	[First.MOVE_TITLE, First.MOVE_ROUTE + "点目标卷轴空白处核对总费用。常规移动会失去地利，交战时通常不能移动。"],
	["出牌  /  留意牌的朝向", "左键选牌，再点撤下。右键点手牌翻面。通常一组两张。" + First.FACE_RULE + "暗置通常不付费、不计威力、不发动效果。"],
	["查看  /  返回战场", "点头像看详情，滚轮浏览卡列。点局势牌锁定大图，点空白收起。Esc 先关看牌或日志，再按打开暂停菜单。"]
] + Lessons.REFERENCE

var _board
var _source
var _title := Label.new()
var _body := Label.new()
var _row := HBoxContainer.new()
var _fold := Button.new()
var _previous := Button.new()
var _next := Button.new()
var _return := Button.new()
var _page := -1
var _live := First.LOOK
var _queued := false
var _digest_home: Vector2
var _interactive: Control
var _reference_open := false

func _ready() -> void:
	name = "Tutorial"
	_board = get_parent()
	_source = _board._source
	_board.move_child(self, _board.get_child_count() - 1)
	_digest_home = _board.get_node("OpeningDigest").position
	_board.get_node("OpeningDigest").item_rect_changed.connect(_fit_digest)
	_build()
	_source.changed.connect(_schedule)
	_board._network_presenter.selection.changed.connect(_schedule)
	for path in OBSTRUCTIONS + ["BattleBroadcast", "Board", "ModalLayer/TacticalConfirm"]:
		_board.get_node(path).visibility_changed.connect(_schedule)
	_refresh()

func set_reference_visible(opened: bool) -> void:
	_reference_open = opened
	if opened and not _body.visible:
		_toggle()
	_refresh()

## 摘要每次收到效果都会居中，教程开启或弹窗出现时把它抬到顶部安全带，避免压住中场与引导卡。
func _fit_digest() -> void:
	var digest: Control = _board.get_node("OpeningDigest")
	if digest.has_method("is_expanded") and bool(digest.call("is_expanded")):
		return
	var modal: bool = _board.get_node("BattleBroadcast").visible or _board.get_node("ModalLayer/TacticalConfirm").visible or not _source.read_pending().is_empty()
	var target := Vector2(_digest_home.x, 12.0 if modal else 82.0)
	if digest.position != target: digest.position = target

func _build() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = INK
	style.border_color = Color("bfa06b")
	style.set_border_width_all(1)
	style.border_width_left = 4
	style.content_margin_left = 18
	style.content_margin_right = 16
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	add_theme_stylebox_override("panel", style)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 9)
	stack.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(stack)
	var top := HBoxContainer.new()
	top.mouse_filter = MOUSE_FILTER_IGNORE
	stack.add_child(top)
	for label in [_title, _body]:
		label.mouse_filter = MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", 21)
		label.add_theme_color_override("font_color", GOLD if label == _title else Color("ece9e2"))
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.max_lines_visible = 2
	_title.add_theme_font_size_override("font_size", 19)
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(_title)
	_button(top, _fold, "收起", _toggle)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size.x = 404
	_body.add_theme_constant_override("line_spacing", 4)
	stack.add_child(_body)
	_row.mouse_filter = MOUSE_FILTER_IGNORE
	stack.add_child(_row)
	_button(_row, _previous, "上一页", _browse.bind(-1))
	_button(_row, _next, "下一页", _browse.bind(1))
	var space := Control.new()
	space.mouse_filter = MOUSE_FILTER_IGNORE
	space.size_flags_horizontal = SIZE_EXPAND_FILL
	_row.add_child(space)
	_button(_row, _return, "回到当前", _browse.bind(0))

func _button(parent: Control, button: Button, caption: String, callback: Callable) -> void:
	button.text = caption
	button.focus_mode = FOCUS_NONE
	button.add_theme_font_size_override("font_size", 18)
	button.add_theme_color_override("font_color", GOLD)
	button.pressed.connect(callback)
	parent.add_child(button)

func _input(event: InputEvent) -> void:
	if not _reference_open or not is_visible_in_tree():
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _fold.is_visible_in_tree() and _fold.get_global_rect().grow(6.0).has_point(event.position):
			_toggle()
			get_viewport().set_input_as_handled()
			return
		for btn in [_previous, _next, _return]:
			if btn.is_visible_in_tree() and not btn.disabled and btn.get_global_rect().grow(4.0).has_point(event.position):
				btn.pressed.emit()
				get_viewport().set_input_as_handled()
				return

func _toggle() -> void:
	if _reference_open:
		_reference_open = false
		if is_instance_valid(_interactive) and _interactive.has_method("set_help_open"):
			_interactive.call("set_help_open", false)
		hide()
		return
	_body.visible = not _body.visible
	_row.visible = _body.visible
	_title.visible = _body.visible
	_fold.text = "收起" if _body.visible else "新手教程"
	_render()

func _browse(step: int) -> void:
	_page = -1 if step == 0 else clampi(_page + step, 0, BASICS.size() - 1)
	_render()

func _render() -> void:
	var item: Array = _live if _page < 0 else BASICS[_page]
	_title.text = DisplayText.format(("◆  " if _page < 0 else "%02d/%02d  " % [_page + 1, BASICS.size()]) + str(item[0]).replace("\n", " "))
	tooltip_text = item[0]
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_body.text = DisplayText.format(item[1])
	_previous.visible = _page > 0
	_next.text = "翻阅教程" if _page < 0 else "下一页"
	_next.visible = _page < BASICS.size() - 1
	_return.visible = _page >= 0
	reset_size()

func _schedule() -> void:
	if not _queued:
		_queued = true
		_refresh.call_deferred()

func _refresh() -> void:
	_queued = false
	if not is_inside_tree(): return
	var view: Dictionary = _source.read_view()
	if not preload("res://scripts/game_scene/battle_io/map_presentation.gd").supports_lesson(view.get("areas", [])):
		if is_instance_valid(_interactive):
			_board.remove_child(_interactive)
			_interactive.queue_free()
			_interactive = null
		_reference_open = false
		_board.set_meta("tutorial_manual_phase", false)
		hide()
		return
	if not is_instance_valid(_interactive):
		_board.set_meta("tutorial_manual_phase", true)
		_interactive = preload("res://scripts/game_scene/tutorial/interactive_battle_guide.gd").new()
		_board.add_child(_interactive)
		_interactive.setup(_board, self)
	_fit_digest()
	if not _reference_open:
		hide()
		return
	for path in OBSTRUCTIONS:
		var obstruction := _board.get_node_or_null(path) as Control
		if obstruction != null and obstruction.is_visible_in_tree():
			hide()
			return
	show()
	if get_index() != _board.get_child_count() - 1:
		_board.move_child(self, _board.get_child_count() - 1)
	var actions: Dictionary = _source.read_actions()
	var pending: Dictionary = _source.read_pending()
	var group: Dictionary = _source.read_group_preview([], [])
	var report: bool = _board.get_node("BattleBroadcast").visible
	var confirm: bool = _board.get_node("ModalLayer/TacticalConfirm").visible
	var side: bool = report or confirm or (not pending.is_empty() and pending.get("kind") != "location_choice")
	# 1920 舞台中央留给效果摘要，右侧留出三条收起的卷轴。
	var ranking: bool = _board.get_node("Board").visible
	position = Vector2(22, 270) if side else (Vector2(215, 245) if ranking else Vector2(1292, 245))
	_body.custom_minimum_size.x = 380 if side or ranking else 308
	z_index = 250 if report else 245
	_live = Lessons.hint(view, actions, pending, group)
	if confirm and pending.is_empty() and not view.get("game_over", false):
		_live = Lessons.PROMPT if _board._effect_prompt_id > 0 else ["先核对再确认", "阅读中央提示。移动时检查消耗，确认部署后通常会自动结束本次行动。"]
	_render()
