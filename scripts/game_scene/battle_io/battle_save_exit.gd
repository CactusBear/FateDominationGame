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
var _force_leave:Button
var _force_prompt:ConfirmationDialog
var _force_quit := false
var _confirmed_target_quit := false
const WAIT_LIMIT := 15.0
var _waiting_for_vote := false
var _wait_key := ""
var _wait_seconds := 0.0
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
const CloseGuard = preload("res://scripts/system/global/window_close_guard.gd")
var _owner_force = preload("res://scripts/game_scene/battle_io/battle_owner_force_exit_ui.gd").new()
var _attempted_vote:String = ""

func _enter_tree() -> void:
	CloseGuard.acquire(get_tree(), self)

func _exit_tree() -> void:
	_owner_force.cleanup()
	if is_instance_valid(_overlay_layer):
		_overlay_layer.queue_free()
	CloseGuard.release(get_tree(), self)

func _notification(what:int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST or not is_inside_tree() or _leaving: return
	var session = _session.get_ref() if _session != null else null
	var board = _board.get_ref() if _board != null else null
	if session == null or session.read_match().get("game_over", false):
		_quit_after_vote = true
		if board != null: _leave(board)
		else: get_tree().quit()
		return
	_ask_leave(true)

func configure(board:Control, session, menu:Control) -> void:
	_board = weakref(board)
	_session = weakref(session)
	name = "SaveExitVote"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	var panel_sb := board.theme.get_stylebox("panel", "GoldPanel") if board.theme != null else null
	if panel_sb != null:
		panel.add_theme_stylebox_override("panel", panel_sb)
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
	_force_leave = _button(buttons, "强制离开", _offer_force_leave)
	_force_prompt = ConfirmationDialog.new()
	_overlay_layer.add_child(_force_prompt)
	_force_prompt.cancel_button_text = "取消"
	_force_prompt.confirmed.connect(_force_leave_now)
	var wait_row := board.get_node_or_null("NetworkChoices/ConnectionWait/Margin/Row")
	if wait_row != null:
		var leave_button := _button(wait_row, "返回主菜单", _ask_leave.bind(false))
		leave_button.name = "LeaveLocal"
		leave_button.hide()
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
	_force_leave.hide()
	_leave_prompt = ConfirmationDialog.new()
	_overlay_layer.add_child(_leave_prompt)
	_leave_prompt.cancel_button_text = "继续游戏"
	_skip_save = _leave_prompt.add_button("不保存并离开", true, "leave_unsaved")
	_leave_prompt.confirmed.connect(_leave_choice.bind(true))
	_leave_prompt.custom_action.connect(func(action:StringName):
		if action == &"leave_unsaved": _leave_choice(false))
	menu.get_node("Box/BtnMainMenu").pressed.connect(_ask_leave.bind(false))
	menu.get_node("Box/BtnQuit").pressed.connect(_ask_leave.bind(true))
	_owner_force.attach_to_battle_menu(self, board, session, menu, _overlay_layer)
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
		_leave_failed(reason)

func _leave_failed(reason:String) -> void:
	_force_quit = _quit_after_vote
	_leave_vote_id = ""
	_waiting_for_vote = false
	_leave_sequence = 0
	_unsaved_leave_tag = ""
	_quit_after_vote = false
	_last_notice = reason if not reason.is_empty() else "离开请求失败"
	_dismissed = ""
	_force_leave.show()
	_set_overlay_visible(true)

func _leave_requests_invalidated(_generation:int, _reason:String) -> void:
	if (_waiting_for_vote or not _leave_vote_id.is_empty()) and not _leaving:
		_leave_failed("连接已变化，无法确认离开请求的结果。")
		return
	_unsaved_leave_tag = ""
	_leave_sequence = 0
	_quit_after_vote = false

func _ask_leave(quit_app:bool) -> void:
	var session = _session.get_ref()
	if _leaving or _force_prompt.visible or _leave_prompt.visible: return
	if session == null or _lost(session):
		_confirm_force(quit_app, "连接已中断，无法确认对局状态。")
		return
	if session.read_match().get("game_over", false):
		_quit_after_vote = quit_app
		_leave(_board.get_ref())
		return
	var vote := _vote()
	if _close_started or vote.get("paused", false) or _waiting_for_vote or _force_leave.visible:
		_confirm_force(quit_app, "投票或保存结果尚未确认。")
		return
	_prompt_role = _leave_role(session)
	_prompt_quit = quit_app
	_leave_prompt.title = "退出游戏" if quit_app else "返回主菜单"
	_skip_save.visible = _prompt_role != "guest"
	_skip_save.disabled = not vote.get("can_leave_unsaved", vote.get("can_discard", false))
	_skip_save.text = "发起不保存离开投票" if _prompt_role == "owner" else "不保存并离开"
	_leave_prompt.get_ok_button().disabled = _prompt_role != "guest" and not vote.get("can_start", false)
	if _leave_prompt.get_ok_button().disabled and _skip_save.disabled:
		_confirm_force(quit_app, "当前无法发起离开请求。")
		return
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
	if _prompt_role != "guest" and not _skip_save.disabled and not vote.get("can_discard", false):
		_leave_prompt.dialog_text = "不保存离开会保留工作档，但无法保证本次进展能续玩。此前保留的存档不变。"
		if _prompt_role == "owner": _leave_prompt.dialog_text += "两种操作都须全体参战玩家同意。"
	_leave_prompt.popup_centered()

func _leave_choice(save:bool) -> void:
	_leave_prompt.hide()
	var session = _session.get_ref()
	if _close_started or _leaving: return
	if session == null or _lost(session):
		_confirm_force(_prompt_quit, "连接已中断。")
		return
	if session.read_match().get("game_over", false): return
	var role := _leave_role(session)
	var vote := _vote()
	if role != _prompt_role or vote.get("paused", false): return
	if role == "guest":
		if save:
			_quit_after_vote = _prompt_quit
			_leave(_board.get_ref())
		return
	if not (vote.get("can_start", false) if save else vote.get("can_leave_unsaved", vote.get("can_discard", false))):
		_confirm_force(_prompt_quit, "当前无法发起离开请求。")
		return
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
	# 已回大厅且回执匹配即证明对局结束。ok 只表示工作档清理结果。
	return report.get("ok") is bool and report.get("leave_tag") == _unsaved_leave_tag and not id.is_empty() and (_leave_vote_id.is_empty() or _leave_vote_id == id)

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
	button.add_theme_font_size_override("font_size", 18)
	button.custom_minimum_size = Vector2(100, 44)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func blocks_input() -> bool:
	return visible

func _send_start() -> void:
	_quit_after_vote = false
	_vote_before_leave = str(_vote().get("vote_id", ""))
	_leave_vote_id = ""
	_request("match_exit_start", {}, true)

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
	if leaving:
		_waiting_for_vote = true
		_wait_seconds = 0.0
		_force_quit = _quit_after_vote
		_last_notice = ""
	var result:Error = session.request(kind, args, _register_leave if leaving else Callable())
	if result != OK:
		if leaving:
			if _waiting_for_vote: _leave_failed("请求未发送：" + error_string(result))
			return
		_last_notice = "请求未发送：" + error_string(result)
		_dismissed = ""
		_set_overlay_visible(true)

func _vote() -> Dictionary:
	var session = _session.get_ref() if _session != null else null
	return session.read_actions().get("exit_vote", {}) if session != null else {}

func _dismiss_notice() -> void:
	var session = _session.get_ref() if _session != null else null
	if has_confirmed_unsaved_leave() or (session != null and session.local_solo and not session.read_discard_report().is_empty()):
		var board = _board.get_ref()
		if board != null: _leave(board)
		return
	_dismissed = str(_vote().get("vote_id", "")) + str(_vote().get("state", ""))
	_last_notice = ""
	_set_overlay_visible(false)
	_force_leave.hide()

func _lost(session) -> bool:
	return not session.local_solo and not session._host and not session.match_connection_live()

func _offer_force_leave() -> void:
	_confirm_force(_force_quit, _label.text)

func _confirm_force(quit_app:bool, reason:String) -> void:
	_leave_prompt.hide()
	_force_prompt.title = "强制退出游戏" if quit_app else "强制返回主菜单"
	_force_prompt.ok_button_text = _force_prompt.title
	_force_prompt.dialog_text = reason + "\n只离开本机，未保存进度可能丢失；若本机托管房间，其他玩家将断线。"
	_confirmed_target_quit = quit_app
	_force_prompt.popup_centered()

func _force_leave_now() -> void:
	_quit_after_vote = _confirmed_target_quit
	_leave(_board.get_ref())

func _process(delta:float) -> void:
	if _leaving or _session == null: return
	var session = _session.get_ref()
	var board = _board.get_ref()
	if session == null or board == null: return
	_owner_force.sync_button_state()
	if not session.local_solo and not has_confirmed_unsaved_leave() and session.view.get("phase") == "lobby" and session.read_match().is_empty():
		_set_overlay_visible(false)
		return
	var discard_report:Dictionary = session.read_discard_report()
	var confirmed_leave := has_confirmed_unsaved_leave()
	if confirmed_leave and discard_report.ok:
		_leave(board)
		return
	if confirmed_leave or (session.local_solo and not discard_report.is_empty()):
		_force_leave.hide()
		_yes.hide()
		_no.hide()
		_cancel.hide()
		_dismiss.show()
		_label.text = str(discard_report.reason)
		_set_overlay_visible(true)
		return
	var vote:Dictionary = _vote()
	var state:String = str(vote.get("state", "idle"))
	if _waiting_for_vote or not _leave_vote_id.is_empty():
		var current_id := str(vote.get("vote_id", ""))
		if not current_id.is_empty() and current_id != _vote_before_leave:
			_waiting_for_vote = false
			_leave_sequence = 0
			if _leave_vote_id.is_empty(): _leave_vote_id = current_id
			if current_id != _leave_vote_id or state in ["failed", "cancelled"]:
				if state == "failed" and current_id == _leave_vote_id:
					_leave_failed(str(vote.get("reason", "")))
				_quit_after_vote = false
				_unsaved_leave_tag = ""
				_leave_vote_id = ""
	var active:bool = vote.get("paused", false)
	var waiting := active or _close_started or _waiting_for_vote
	var key := str([vote.get("vote_id", ""), state, vote.get("agreed", 0)]) if waiting else ""
	if key != _wait_key:
		_wait_key = key
		_wait_seconds = 0.0
		if waiting:
			if _waiting_for_vote or not _leave_vote_id.is_empty(): _force_quit = _quit_after_vote
			elif _last_notice.is_empty(): _force_quit = false
			if not _close_started: _last_notice = ""
		elif _last_notice.is_empty(): _force_leave.hide()
	if waiting:
		_wait_seconds += delta
		_force_leave.visible = _lost(session) or _wait_seconds >= WAIT_LIMIT
	_start.disabled = _waiting_for_vote or not vote.get("can_start", false)
	_save_only.disabled = _start.disabled
	_discard.visible = vote.get("show_discard", vote.get("can_discard", false))
	_discard.disabled = _waiting_for_vote or not vote.get("can_discard", false)
	var discard_error:String = str(vote.get("discard_error", "")) if _discard.visible else ""
	_menu_hint.text = SAVE_HINT if discard_error.is_empty() else "作废不可用：" + discard_error
	for path in ["ModalLayer/PauseMenu/Box/BtnMainMenu", "ModalLayer/PauseMenu/Box/BtnQuit"]:
		(board.get_node(path) as Button).disabled = active or _close_started
	_yes.visible = vote.get("can_answer", false)
	_no.visible = _yes.visible
	_cancel.visible = vote.get("can_cancel", false)
	_dismiss.visible = not waiting
	if _waiting_for_vote and not active:
		_label.text = "正在等待离开请求的结果…"
	elif state in ["pending", "ready"]:
		var ask:String = "是否作废本局？本局存档将被删除，不可恢复。" if vote.get("purpose", "") == "discard" else "是否保存并退出？"
		if vote.get("unsaved_leave", false): ask = "房主希望不保存本次进展并离开。是否同意？之前保留的存档不会删除。"
		if vote.get("purpose") == "leave_unsaved": ask = "不保存本次进展并离开"
		if vote.get("purpose") == "save_continue": ask = "是否存档后继续对局？"
		_label.text = "%s\n已同意 %d / %d 位玩家；对局已暂停。" % [ask, vote.get("agreed",0), vote.get("total",0)]
	elif state == "saving":
		_label.text = "正在离开对局…" if vote.get("purpose") == "leave_unsaved" or vote.get("unsaved_leave", false) else "正在保存本局…"
	elif state == "saved":
		_label.text = "本局已保存，正在确认退出…"
		_confirm_close(session, board, vote)
	else:
		_label.text = str(vote.get("reason", ""))
	if not _last_notice.is_empty(): _label.text = _last_notice
	if waiting and _force_leave.visible:
		_label.text += "\n连接已中断。" if _lost(session) else "\n等待时间较长，可继续等待或强制离开本机。"
	if not discard_report.is_empty(): _label.text = str(discard_report.reason)
	_set_overlay_visible(waiting or (not _label.text.is_empty() and (not discard_report.is_empty() or _dismissed != str(vote.get("vote_id", "")) + state)))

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
		_leave(board)

func _leave(board) -> void:
	if _leaving: return
	_leaving = true
	if _quit_after_vote: get_tree().quit()
	else: board.call_deferred("_return_to_main_menu")
