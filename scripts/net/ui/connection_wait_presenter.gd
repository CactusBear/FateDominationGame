extends RefCounted

## 只把会话的公开等待/重连状态投影到连接等待面板；不改会话或对局状态。
static func refresh(presenter) -> void:
	var session = presenter.session
	var waiting: Dictionary = session.read_actions().get("connection_wait", {})
	var panel: Control = presenter.board.get_node("NetworkChoices/ConnectionWait")
	var lost: bool = not session.local_solo and not session._host and not session.match_connection_live()
	var leave := panel.get_node_or_null("Margin/Row/LeaveLocal") as Button
	if leave != null:
		leave.visible = lost
	var management_paused: bool = session.read_actions().get("management_paused", false)
	panel.visible = waiting.get("paused", false) or lost or management_paused or not session.lan_restore_result.is_empty()
	var message: Label = panel.get_node("Margin/Row/Message")
	message.text = "对局已暂停\n等待重新连接\n" + "、".join(PackedStringArray(waiting.get("names", [])))
	if management_paused:
		message.text = "管理员已暂停对局" + ("\n等待重新连接\n" + "、".join(PackedStringArray(waiting.get("names", []))) if waiting.get("paused", false) else "")
	if lost:
		message.text = "正在重新连接" if session.is_reconnecting() or session.transport.is_connecting() else "与房主连接中断"
		if not session.error.is_empty() and session.error != message.text:
			message.text += "\n" + session.error
	if not session.lan_restore_result.is_empty():
		message.text = session.lan_restore_result
	var button: Button = panel.get_node("Margin/Row/Reconnect")
	button.visible = lost and session.reconnect_available()
	button.disabled = not session.can_reconnect()
	presenter._refresh_inheritance_targets()
