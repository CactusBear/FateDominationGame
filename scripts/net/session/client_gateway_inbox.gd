extends RefCounted

## 调用前会话已确认消息来自网关。
static func receive(session, message:Dictionary) -> bool:
	if message.kind == "server_attached" and not session._server_request.is_empty() and session._server_peer_id == 0:
		var id = message.get("route_id")
		if not id is String or id.is_empty():
			session.error = "服务器未提供房间连接标识，请核对程序版本"
			session.rejected.emit(session.error)
			return true
		if id != session._server_route_id and message.get("room") is String and message.get("peer_id") is int and message.peer_id > 1:
			if not session._server_route_id.is_empty(): session._match_inbox.reconnect_reset()
			session._server_route_id = id
			session.server_room_id = message.room
			session.server_room_code = message.get("code", message.room) if message.get("code", message.room) is String else message.room
			session._server_peer_id = message.peer_id
			session.changed.emit()
		return true
	if message.kind == "server_rooms" and message.get("rooms") is Array:
		if not message.get("server_name", "") is String or not message.get("motd", "") is String: return true
		session.server_info = {"server_name":message.get("server_name", ""),"motd":message.get("motd", "")}
		session.server_rooms = message.rooms.duplicate(true)
		session.changed.emit()
		return true
	return false
