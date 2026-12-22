extends RefCounted

## 客户端战板挂载：
## 1. 在暂停菜单增加「强制结束并退回房间」（仅联机房主显示），点击弹二次确认后立即发 match_owner_force_exit；
## 2. 在战板顶层挂载 DisconnectReconnectOverlay（layer=135），掉线玩家即使开着弹窗也能第一时间看到重连提示与按钮。
const ReconnectOverlay = preload("res://scripts/net/ui/disconnect_reconnect_overlay.gd")

var _board_ref: WeakRef
var _session_ref: WeakRef
var _btn_force_room: Button = null
var _confirm_dialog: ConfirmationDialog = null
var _reconnect_overlay: CanvasLayer = null
var _inflight: bool = false

static func is_tutorial_board(board) -> bool:
	return board != null and (board.get_node_or_null("InteractiveBattleGuide") != null or board.get_node_or_null("Tutorial") != null)

static func should_direct_leave(session, board) -> bool:
	return session == null or session.read_match().get("game_over", false) or is_tutorial_board(board)

func attach_to_battle_menu(save_exit_ui: Control, board: Control, session, menu: Control, overlay_layer: CanvasLayer) -> void:
	_board_ref = weakref(board)
	_session_ref = weakref(session)
	var box := menu.get_node_or_null("Box")
	if box != null:
		_btn_force_room = Button.new()
		_btn_force_room.name = "BtnOwnerForceLobby"
		_btn_force_room.text = "强制结束并退回房间"
		_btn_force_room.theme_type_variation = &"GoldButtonV"
		_btn_force_room.add_theme_font_size_override("font_size", 18)
		_btn_force_room.custom_minimum_size = Vector2(100, 44)
		_btn_force_room.pressed.connect(_prompt_owner_force_exit)
		box.add_child(_btn_force_room)
		box.move_child(_btn_force_room, mini(5, box.get_child_count() - 1))
		menu.size.y = maxf(menu.size.y, 528.0)

	_confirm_dialog = ConfirmationDialog.new()
	_confirm_dialog.title = "立即强制结束对局"
	_confirm_dialog.ok_button_text = "立即退回房间"
	_confirm_dialog.cancel_button_text = "取消"
	_confirm_dialog.dialog_text = "无需等待其他玩家投票，立即强制结束当前对局（不保存本局未存档进度，已有历史存档不受影响），所有在线玩家将一同退回到房间大厅。确定执行吗？"
	_confirm_dialog.confirmed.connect(_send_owner_force_exit)
	overlay_layer.add_child(_confirm_dialog)

	_reconnect_overlay = ReconnectOverlay.new()
	board.add_child(_reconnect_overlay)
	_reconnect_overlay.configure(session, true)
	_reconnect_overlay.leave_requested.connect(func():
		if is_instance_valid(save_exit_ui):
			save_exit_ui.call("_ask_leave", false)
	)

	if session != null:
		session.request_rejected.connect(func(_seq: int, _reason: String): _inflight = false)
		session.request_completed.connect(func(_seq: int, _ok: bool, _reason: String): _inflight = false)

func sync_button_state() -> void:
	if _btn_force_room == null:
		return
	var s = _session_ref.get_ref() if _session_ref != null else null
	if s == null or bool(s.local_solo) or s.get("read_only_replay") == true:
		_btn_force_room.visible = false
		return
	var is_owner: bool = s.authority_host != null or bool(s._host) or int(s.view.get("owner", -1)) == int(s.peer_id())
	var game_over: bool = bool(s.read_match().get("game_over", false))
	_btn_force_room.visible = is_owner and not game_over
	var live: bool = bool(s._host) or s.match_connection_live()
	_btn_force_room.disabled = _inflight or not live or str(s.view.get("phase", "")) != "playing"

func cleanup() -> void:
	if is_instance_valid(_reconnect_overlay):
		_reconnect_overlay.queue_free()
	_reconnect_overlay = null

func _prompt_owner_force_exit() -> void:
	if _confirm_dialog != null and not _confirm_dialog.visible:
		_confirm_dialog.popup_centered()

func _send_owner_force_exit() -> void:
	var s = _session_ref.get_ref() if _session_ref != null else null
	var board = _board_ref.get_ref() if _board_ref != null else null
	if s == null:
		return
	_inflight = true
	if board != null and is_instance_valid(board.get_node_or_null("ModalLayer/PauseMenu")):
		board.get_node("ModalLayer/PauseMenu").hide()
	var err: Error = s.request("match_owner_force_exit", {})
	if err != OK:
		_inflight = false
		if board != null and board.has_method("_say"):
			board.call("_say", "强制退出请求未发送：" + error_string(err))
