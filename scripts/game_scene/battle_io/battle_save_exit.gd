extends Control

## 共享战板的保存退出展示器。只发 session 请求、读权威投影；不碰规则对象或存档路径。
var _board:WeakRef
var _session:WeakRef
var _overlay_layer:CanvasLayer
var _overlay:Control
var _save_only:Button
var _start:Button
var _discard:Button
var _menu_hint:Label
const SAVE_HINT := "保存并退出须经本局玩家一致同意"
var _label:Label
var _yes:Button
var _no:Button
var _cancel:Button
var _dismiss:Button
var _leave_prompt:ConfirmationDialog
var _skip_save:Button
var _quit_after_vote := false
var _prompt_quit := false
var _prompt_role := ""
var _unsaved_leave_tag := ""
var _leave_sequence := 0
var _vote_before_leave := ""
var _leave_vote_id := ""

func _leave_role(session) -> String:
	if session.local_solo: return "solo"
	if session.authority_host != null or session._host or session.view.get("owner", -1) == session.peer_id(): return "owner"
	return "guest"
var _close_started:bool = false
var _close_host:RefCounted
var _request_id:String = ""
var _leaving:bool = false
var _last_notice:String = ""
var _dismissed:String = ""
var _attempted_vote:String = ""
var _previous_auto_quit:bool = true

func _enter_tree() -> void:
	_previous_auto_quit = get_tree().auto_accept_quit
	get_tree().auto_accept_quit = false

func _exit_tree() -> void:
	if is_instance_valid(_overlay_layer):
		_overlay_layer.queue_free()
	if get_tree() != null:
		get_tree().auto_accept_quit = _previous_auto_quit

func _notification(what:int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST or not is_inside_tree() or _leaving: return
	var session = _session.get_ref() if _session != null else null
	var board = _board.get_ref() if _board != null else null
	if session == null or session.read_match().get("game_over", false):
		_quit_after_vote = true
		if board != null: _leave(board)
		else: get_tree().quit()
		return
	var vote := _vote()
	if _close_started or vote.get("paused", false) or str(vote.get("state", "")) in ["open", "saving"]:
		_quit_after_vote = true
		return
	_ask_leave(true)

func configure(board:Control, session, menu:Control) -> void:
	_board = weakref(board)
	_session = weakref(session)
	name = "SaveExitVote"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 独立高优先级 CanvasLayer（layer=120 > NetworkChoices 90 > ModalLayer 0），
	# 彻底隔离 $ModalLayer 内效果弹窗/暂停菜单的 move_to_front() 抢鼠标。
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.name = "SaveExitLayer"
	_overlay_layer.layer = 120
	board.add_child(_overlay_layer)
	_overlay = Control.new()
	_overlay.name = "Overlay"
	_overlay.theme = board.theme
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay_layer.add_child(_overlay)
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.65)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(center)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"GoldPanel"
	panel.custom_minimum_size = Vector2(560, 220)
	center.add_child(panel)
	var margin := MarginContainer.new()
	for key in ["margin_left", "margin_right", "margin_top", "margin_bottom"]: margin.add_theme_constant_override(key, 24)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	margin.add_child(box)
	_label = Label.new()
	_label.custom_minimum_size.x = 510
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_label)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(buttons)
	_yes = _button(buttons, "同意", _answer.bind(true))
	_no = _button(buttons, "拒绝", _answer.bind(false))
	_cancel = _button(buttons, "取消投票", _send_cancel)
	_dismiss = _button(buttons, "知道了", _dismiss_notice)
	_start = _button(menu.get_node("Box"), "保存并退出", _send_start)
	menu.get_node("Box").move_child(_start, 3)
	_discard = _button(menu.get_node("Box"), "作废本局", _send_discard)
	menu.get_node("Box").move_child(_discard, 4)
	_save_only = _button(menu.get_node("Box"), "保存并继续", _request.bind("match_save_start", {}))
	menu.get_node("Box").move_child(_save_only, 3)
	menu.size.y = maxf(menu.size.y, 472)
	_menu_hint = menu.get_node("Box/Hint") as Label
	_menu_hint.text = SAVE_HINT
	_set_overlay_visible(false)
	_leave_prompt = ConfirmationDialog.new()
	_overlay_layer.add_child(_leave_prompt)
	_leave_prompt.cancel_button_text = "继续游戏"
	_skip_save = _leave_prompt.add_button("不保存并离开", true, "leave_unsaved")
	_leave_prompt.confirmed.connect(_leave_choice.bind(true))
	_leave_prompt.custom_action.connect(func(action:StringName):
		if action == &"leave_unsaved": _leave_choice(false))
	menu.get_node("Box/BtnMainMenu").pressed.connect(_ask_leave.bind(false))
	menu.get_node("Box/BtnQuit").pressed.connect(_ask_leave.bind(true))
	session.request_completed.connect(_leave_request_completed)
	session.request_rejected.connect(_leave_request_rejected)
	session.request_associations_invalidated.connect(_leave_requests_invalidated)
	visibility_changed.connect(_raise_when_shown)

func _leave_request_rejected(seq:int, reason:String) -> void:
	_leave_request_completed(seq, false, reason)

func _leave_request_completed(seq:int, ok:bool, reason:String) -> void:
	if _leave_sequence <= 0 or _leave_sequence != seq: return
	_leave_sequence = 0
	if not ok:
		_unsaved_leave_tag = ""
		_quit_after_vote = false
		_last_notice = reason
		_dismissed = ""

func _leave_requests_invalidated(_generation:int, _reason:String) -> void:
	_unsaved_leave_tag = ""
	_leave_sequence = 0
	_quit_after_vote = false

func _ask_leave(quit_app:bool) -> void:
	var session = _session.get_ref()
	if session == null or _close_started or _leaving: return
	if session.read_match().get("game_over", false):
		_quit_after_vote = quit_app
		_leave(_board.get_ref())
		return
	var vote := _vote()
	if vote.get("paused", false): return
	_prompt_role = _leave_role(session)
	_prompt_quit = quit_app
	_leave_prompt.title = "退出游戏" if quit_app else "返回主菜单"
	_skip_save.visible = _prompt_role != "guest"
	_skip_save.disabled = not vote.get("can_discard", false)
	_skip_save.text = "发起不保存离开投票" if _prompt_role == "owner" else "不保存并离开"
	_leave_prompt.get_ok_button().disabled = _prompt_role != "guest" and not vote.get("can_start", false)
	_leave_prompt.ok_button_text = "保存并离开"
	match _prompt_role:
		"guest":
			_leave_prompt.ok_button_text = "离开对局"
			_leave_prompt.dialog_text = "只断开你自己的连接，不保存或删除房间的存档。"
		"owner":
			_leave_prompt.ok_button_text = "发起保存退出投票"
			_leave_prompt.dialog_text = "是否保存当前进展？不保存将放弃本次工作档，之前保留的存档不变。两种操作都须全体参战玩家同意。"
		"solo":
			_leave_prompt.dialog_text = "要保存当前进度吗？不保存将放弃本次未保存的进展，之前的存档不会删除。"
			_skip_save.disabled = not vote.get("can_discard",false)
			if _skip_save.disabled: _leave_prompt.dialog_text += "\n当前不能安全清理工作档，可选择保存后离开。"
	_leave_prompt.popup_centered()

func _leave_choice(save:bool) -> void:
	_leave_prompt.hide()
	var session = _session.get_ref()
	if session == null or _close_started or _leaving or session.read_match().get("game_over", false): return
	var role := _leave_role(session)
	var vote := _vote()
	if role != _prompt_role or vote.get("paused", false): return
	if role == "guest":
		if save:
			_quit_after_vote = _prompt_quit
			_leave(_board.get_ref())
		return
	if not vote.get("can_start", false) or (not save and not vote.get("can_discard", false)): return
	_unsaved_leave_tag = ""
	_vote_before_leave = str(vote.get("vote_id", ""))
	_leave_vote_id = ""
	_quit_after_vote = _prompt_quit
	if not save and role == "owner":
		_unsaved_leave_tag = Crypto.new().generate_random_bytes(16).hex_encode()
		_request("match_discard_start", {"leave_tag":_unsaved_leave_tag}, true)
	else:
		_request("match_exit_start" if save else "local_leave_unsaved", {}, true)

func has_confirmed_unsaved_leave() -> bool:
	if _unsaved_leave_tag.is_empty(): return false
	var session = _session.get_ref()
	if session == null or session.view.get("phase") != "lobby" or not session.read_match().is_empty(): return false
	var report:Dictionary = session.read_discard_report()
	var id:String = str(report.get("vote_id", ""))
	return report.get("ok", false) and report.get("leave_tag") == _unsaved_leave_tag and not id.is_empty() and (_leave_vote_id.is_empty() or _leave_vote_id == id)

func _set_overlay_visible(shown:bool) -> void:
	visible = shown
	if is_instance_valid(_overlay):
		_overlay.visible = shown

func _raise_when_shown() -> void:
	if is_instance_valid(_overlay):
		_overlay.visible = visible

func _button(parent:Node, text:String, callback:Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.theme_type_variation = &"GoldButtonV"
	button.custom_minimum_size = Vector2(100, 44)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func blocks_input() -> bool:
	return visible

func _send_start() -> void:
	_quit_after_vote = false
	_request("match_exit_start", {})

func _send_discard() -> void:
	_quit_after_vote = false
	_request("match_discard_start", {})

func _answer(agree:bool) -> void:
	_request("match_exit_answer", {"vote_id":_vote().get("vote_id", ""),"agree":agree})

func _send_cancel() -> void:
	_request("match_exit_cancel", {"vote_id":_vote().get("vote_id", "")})

func _register_leave(seq:int) -> void:
	_leave_sequence = seq

func _request(kind:String, args:Dictionary, leaving:bool = false) -> void:
	var session = _session.get_ref()
	if session == null: return
	var result:Error = session.request(kind, args, _register_leave if leaving else Callable())
	if result != OK:
		if leaving:
			_leave_sequence = 0
			_quit_after_vote = false
		_last_notice = "请求未发送：" + error_string(result)
		_dismissed = ""

func _vote() -> Dictionary:
	var session = _session.get_ref() if _session != null else null
	return session.read_actions().get("exit_vote", {}) if session != null else {}

func _dismiss_notice() -> void:
	var session = _session.get_ref() if _session != null else null
	# 单机作废后没有大厅可回：确认提示即回主菜单；联机由大厅接管。
	if session != null and session.local_solo and not session.read_discard_report().is_empty():
		var board = _board.get_ref()
		if board != null: _leave(board)
		return
	_dismissed = str(_vote().get("vote_id", "")) + str(_vote().get("state", ""))
	_last_notice = ""
	_set_overlay_visible(false)

func _process(_delta:float) -> void:
	if _leaving or _session == null: return
	var session = _session.get_ref()
	var board = _board.get_ref()
	if session == null or board == null: return
	# 作废结束后权威不再发布战局动作；最终回执优先于最后一帧的 saving/paused。
	if has_confirmed_unsaved_leave():
		_leave(board)
		return
	var discard_report:Dictionary = session.read_discard_report()
	if session.local_solo and not discard_report.is_empty():
		if not discard_report.get("ok", false): _quit_after_vote = false
		_yes.hide()
		_no.hide()
		_cancel.hide()
		_dismiss.show()
		_label.text = str(discard_report.reason)
		_set_overlay_visible(true)
		return
	var vote:Dictionary = _vote()
	var state:String = str(vote.get("state", "idle"))
	if _quit_after_vote or not _unsaved_leave_tag.is_empty():
		var current_id := str(vote.get("vote_id", ""))
		if not current_id.is_empty() and current_id != _vote_before_leave:
			if _leave_vote_id.is_empty(): _leave_vote_id = current_id
			if current_id != _leave_vote_id or state in ["failed", "cancelled"]:
				_quit_after_vote = false
				_unsaved_leave_tag = ""
	var active:bool = vote.get("paused", false)
	_start.disabled = not vote.get("can_start", false)
	_save_only.disabled = _start.disabled
	_discard.visible = vote.get("show_discard", vote.get("can_discard", false))
	_discard.disabled = not vote.get("can_discard", false)
	var discard_error:String = str(vote.get("discard_error", "")) if _discard.visible else ""
	_menu_hint.text = SAVE_HINT if discard_error.is_empty() else "作废不可用：" + discard_error
	for path in ["ModalLayer/PauseMenu/Box/BtnMainMenu", "ModalLayer/PauseMenu/Box/BtnQuit"]:
		(board.get_node(path) as Button).disabled = active or _close_started
	_yes.visible = vote.get("can_answer", false)
	_no.visible = _yes.visible
	_cancel.visible = vote.get("can_cancel", false)
	_dismiss.visible = not active and not _close_started
	if state in ["pending", "ready"]:
		var ask:String = "是否作废本局？本局存档将被删除，不可恢复。" if vote.get("purpose", "") == "discard" else "是否保存并退出？"
		if vote.get("unsaved_leave", false): ask = "房主希望不保存本次进展并离开。是否同意？之前保留的存档不会删除。"
		if vote.get("purpose") == "leave_unsaved": ask = "不保存本次进展并离开"
		if vote.get("purpose") == "save_continue": ask = "是否存档后继续对局？"
		_label.text = "%s\n已同意 %d / %d 位玩家；对局已暂停。" % [ask, vote.get("agreed",0), vote.get("total",0)]
	elif state == "saving":
		_label.text = "正在清理未保留的进展…" if vote.get("purpose") == "leave_unsaved" else "正在保存本局…"
	elif state == "saved":
		_label.text = "本局已保存，正在确认退出…"
		_confirm_close(session, board, vote)
	else:
		_label.text = str(vote.get("reason", ""))
	if not _last_notice.is_empty(): _label.text = _last_notice
	if not discard_report.is_empty(): _label.text = str(discard_report.reason)
	_set_overlay_visible(active or _close_started or (not _label.text.is_empty() and (not discard_report.is_empty() or _dismissed != str(vote.get("vote_id", "")) + state)))

func _confirm_close(session, board, vote:Dictionary) -> void:
	if _attempted_vote == vote.vote_id and not _close_started: return
	if not _close_started:
		_attempted_vote = vote.vote_id
		_close_started = true
		if session.authority_host != null:
			_close_host = session.authority_host
			var status:Dictionary = AuthorityCloseKeeper.hand_off(_close_host, vote.vote_id)
			_request_id = str(status.get("request_id", ""))
		elif session.local_solo or session._host:
			if not session.match_authority.close_archive():
				_last_notice = "存档关闭未确认；保留本局，不退出"
				return
			_leave(board)
			return
	if _close_host != null:
		var status:Dictionary = _close_host.close_progress(_request_id)
		if status.get("saved") == true and status.get("exited") == true and status.get("released") == true:
			_leave(board)
		else:
			_last_notice = str(status.get("reason", "关闭结果未知，继续等待"))
	elif session.dedicated or not session.server_room_id.is_empty():
		var status:Dictionary = session.exit_close_status
		if status.get("vote_id") == vote.vote_id and status.get("saved") == true and status.get("exited") == true and status.get("released") == true:
			_leave(board)
		elif not status.is_empty(): _last_notice = str(status.get("reason", "退出结果未知"))
	elif not session._host:
		# 客机仅结束自己的连接；不声明或执行远端进程释放。
		_leave(board)

func _leave(board) -> void:
	if _leaving: return
	_leaving = true
	if _quit_after_vote: get_tree().quit()
	else: board.call_deferred("_return_to_main_menu")
