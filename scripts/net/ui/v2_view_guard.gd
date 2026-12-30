extends RefCounted

## 联机暂停/重开守卫面板：持有请求中序号与按钮/信号接线；只消费会话动作与既有节点，不执行规则。
var presenter
var board: Control
var session
var _guard_requested_seq: int = -1
var _guard_request_sequence: int = 0

func _init(host) -> void:
	presenter = host
	board = host.board
	session = host.session
	board.get_node("NetworkChoices/Guard/Margin/Row/Actions/Skip").pressed.connect(_skip_guard)
	board.get_node("NetworkChoices/Guard/Margin/Row/Actions/Restart").pressed.connect(_show_restart_choices)
	board.get_node("NetworkChoices/Guard/Margin/Row/RestartChoices/Current").pressed.connect(_restart_guard)
	board.get_node("NetworkChoices/Guard/Margin/Row/RestartChoices/Lobby").pressed.connect(_return_guard_lobby)
	board.get_node("NetworkChoices/Guard/Margin/Row/RestartChoices/Cancel").pressed.connect(_cancel_restart_choices)
	session.request_rejected.connect(_guard_rejected)

## 身份继承重连后清空上一连接的请求序号，避免旧回执错配。
func reset_requests() -> void:
	_guard_requested_seq = -1
	_guard_request_sequence = 0

func refresh(sequence: int) -> void:
	var guard: Dictionary = session.read_actions().get("guard", {})
	var paused: bool = guard.get("paused", false)
	var allowed: bool = guard.get("can_continue", false)
	var panel: Control = board.get_node("NetworkChoices/Guard")
	panel.visible = paused
	if not paused or not allowed:
		panel.get_node("Margin/Row/RestartChoices").visible = false
	var diagnostic:Dictionary = guard.get("diagnostic", {})
	var message:String = "规则执行已暂停"
	if paused and allowed:
		message = "结算未完成，疑似异常\n玩家：%s\n卡牌：%s\n效果：%s\n跳过会撤销整个效果，重开会重新开始本局。" % [diagnostic.get("player_name", "未归属玩家"), diagnostic.get("card", "无来源卡牌"), diagnostic.get("effect", "未知效果")]
		if not diagnostic.get("can_skip", false):
			message += "\n缺少完整回滚检查点，不能跳过。"
	panel.get_node("Margin/Row/Message").text = message
	panel.get_node("Margin/Row/Waiting").visible = not allowed
	panel.get_node("Margin/Row/Actions").visible = allowed
	panel.get_node("Margin/Row/Actions/Skip").disabled = _guard_requested_seq == sequence or not diagnostic.get("can_skip", false)
	panel.get_node("Margin/Row/Actions/Restart").disabled = _guard_requested_seq == sequence or not diagnostic.get("can_restart", false)
	panel.get_node("Margin/Row/RestartChoices/Current").disabled = _guard_requested_seq == sequence
	panel.get_node("Margin/Row/RestartChoices/Lobby").disabled = _guard_requested_seq == sequence

func _show_restart_choices() -> void:
	board.get_node("NetworkChoices/Guard/Margin/Row/RestartChoices").visible = true

func _cancel_restart_choices() -> void:
	board.get_node("NetworkChoices/Guard/Margin/Row/RestartChoices").visible = false

func _return_guard_lobby() -> void:
	_request_guard_action("guard_lobby")

func _skip_guard() -> void:
	_request_guard_action("guard_skip")

func _restart_guard() -> void:
	_request_guard_action("guard_restart")

func _request_guard_action(action:String) -> void:
	if _guard_requested_seq == presenter._sequence or not session.read_actions().get("guard", {}).get("can_continue", false):
		return
	_guard_request_sequence = 0
	_guard_requested_seq = presenter._sequence
	refresh(presenter._sequence)
	if session.request(action, {"view_seq": presenter._sequence}, _register_guard_request) != OK:
		_guard_request_sequence = 0
		_guard_requested_seq = -1
		refresh(presenter._sequence)

func _register_guard_request(sequence: int) -> void:
	_guard_request_sequence = sequence

func _guard_rejected(sequence: int, _reason: String) -> void:
	if sequence <= 0 or sequence != _guard_request_sequence or _guard_requested_seq != presenter._sequence:
		return
	_guard_request_sequence = 0
	_guard_requested_seq = -1
	refresh(presenter._sequence)

func release() -> void:
	var skip:Button = board.get_node("NetworkChoices/Guard/Margin/Row/Actions/Skip")
	var restart:Button = board.get_node("NetworkChoices/Guard/Margin/Row/Actions/Restart")
	if skip.pressed.is_connected(_skip_guard): skip.pressed.disconnect(_skip_guard)
	if restart.pressed.is_connected(_show_restart_choices): restart.pressed.disconnect(_show_restart_choices)
	var choices = board.get_node("NetworkChoices/Guard/Margin/Row/RestartChoices")
	if choices.get_node("Current").pressed.is_connected(_restart_guard): choices.get_node("Current").pressed.disconnect(_restart_guard)
	if choices.get_node("Lobby").pressed.is_connected(_return_guard_lobby): choices.get_node("Lobby").pressed.disconnect(_return_guard_lobby)
	if choices.get_node("Cancel").pressed.is_connected(_cancel_restart_choices): choices.get_node("Cancel").pressed.disconnect(_cancel_restart_choices)
	if session.request_rejected.is_connected(_guard_rejected):
		session.request_rejected.disconnect(_guard_rejected)
	board = null
	session = null
