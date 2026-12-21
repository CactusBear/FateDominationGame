extends PanelContainer

const First = preload("res://scripts/game_scene/tutorial/first_round.gd")
const GOLD := Color("f3d594")
const INK := Color("09101eef")
const OBSTRUCTIONS := ["HoverZoom", "HoverDesc", "LogBrowser", "CardBrowser", "ModalLayer/OpponentDrawer", "ModalLayer/PauseMenu", "ModalLayer/TacticalConfirm", "Board", "BattleBroadcast"]
const BASICS := [
	["你与六名电脑争夺圣杯", "战斗比合计威力，夺杯看累计战果。准备补牌，前哨部署，行动出牌，战斗结算。每个阶段轮流行动。"],
	First.LOOK,
	["地图  /  选一处部署", "工房补魔力。通常深山町先公开事件，新都在行动阶段揭晓。看看卷轴上的牌面和空席，直接部署优先拿最好的空位。"],
	["移动  /  出牌前决定", "一般沿工房 → 深山町 → 新都 → 侦察单向移动。点目标卷轴空白处核对总费用。常规移动会失去地利，交战时通常不能移动。"],
	["出牌  /  留意牌的朝向", "左键选牌，再点撤下。右键点手牌翻面。通常一组两张，战场至少一张明置。暗置通常不付费、不计威力、不发动效果。"],
	["查看  /  返回战场", "点头像看详情，滚轮浏览卡列。点局势牌锁定大图，点空白收起。Esc 先关看牌或日志，再按打开暂停菜单。"]
]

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

func _ready() -> void:
	name = "Tutorial"
	_board = get_parent()
	_source = _board._source
	_build()
	_source.changed.connect(_schedule)
	_board._network_presenter.selection.changed.connect(_schedule)
	for path in OBSTRUCTIONS:
		_board.get_node(path).visibility_changed.connect(_schedule)
	_refresh()

func _build() -> void:
	position = Vector2(308, 245)
	z_index = 88
	mouse_filter = MOUSE_FILTER_IGNORE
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
	_title.clip_text = true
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

func _toggle() -> void:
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
	_title.text = ("◆  " if _page < 0 else "%02d  " % (_page + 1)) + item[0]
	_body.text = item[1]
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
	if not _source.read_pending().is_empty():
		hide()
		return
	for path in OBSTRUCTIONS:
		if _board.get_node(path).is_visible_in_tree():
			hide()
			return
	show()
	var view: Dictionary = _source.read_view()
	var actions: Dictionary = _source.read_actions()
	var group: Dictionary = _source.read_group_preview([], [])
	_live = First.hint(view, actions, group)
	if view.get("round", 0) <= 1 and view.get("phase", "") == "prepare" and actions.get("effects", []).is_empty():
		_live = First.LOOK
	_render()
