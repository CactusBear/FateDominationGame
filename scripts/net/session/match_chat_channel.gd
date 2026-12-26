extends RefCounted

## 房间与对局内轻量实时聊天协调器（权威转发 + 客户端缓存 100 条消息）：
## 支持联机（LAN / P2P / 专用服务器网关）与单机对局，不侵入规则引擎与录像回放数据。

const MAX_HISTORY := 100
const MAX_TEXT_CHARS := 160

static func forward_on_authority(s, sender: int, args: Variant) -> Dictionary:
	if not args is Dictionary or not args.get("text") is String:
		return {"ok": false, "reason": "聊天内容无效"}
	var text: String = str(args.get("text", "")).strip_edges()
	text = text.replace("\r", " ").replace("\n", " ")
	if text.is_empty():
		return {"ok": false, "reason": "聊天内容不能为空"}
	if text.length() > MAX_TEXT_CHARS:
		text = text.left(MAX_TEXT_CHARS)
	if not s.room.members.has(sender):
		return {"ok": false, "reason": "未在房间中"}
	var member_row: Dictionary = s.room.members[sender]
	var sender_name: String = str(member_row.get("name", "玩家 %d" % sender)).strip_edges()
	if sender_name.is_empty():
		sender_name = "玩家 %d" % sender
	var master_name := ""
	if s.room.phase == "playing" and s.match_authority != null and s.match_authority.started:
		var seat: int = s.match_authority.observer_for(sender)
		if seat >= 0:
			# 只读已发布视图，聊天不能重新签发或作废玩家正在使用的对局序号。
			var view_state: Dictionary = s.read_match()
			for p in view_state.get("players", []):
				if int(p.get("id", -1)) == seat:
					master_name = str(p.get("master", {}).get("name", "")).strip_edges()
					break
	var entry := {
		"sender": sender,
		"name": sender_name,
		"master": master_name,
		"spectator": bool(member_row.get("spectator", false)),
		"text": text,
		"time": Time.get_time_string_from_system().left(5),
	}
	var packet := {"kind": "room_chat", "entry": entry}
	# 若房主在本进程（单机或 P2P 内存主），写入本地历史；远端成员通过可靠通道广播。
	s._accept_chat_entry(entry)
	var failed := false
	for id in s._peers:
		if s.room.members.has(id) and id != 1 and s.room.members[id].connected:
			if s._send(id, packet, 1) != OK: failed = true
	if failed: return {"ok":false, "reason":"部分在线成员未收到消息"}
	return {"ok": true, "entry": entry}

static func append_client_entry(history: Array, message: Dictionary) -> bool:
	var entry = message.get("entry")
	if not entry is Dictionary:
		return false
	var text: String = str(entry.get("text", "")).strip_edges()
	if text.is_empty():
		return false
	history.append(entry.duplicate(true))
	while history.size() > MAX_HISTORY:
		history.pop_front()
	return true
