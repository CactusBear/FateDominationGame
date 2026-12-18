extends RefCounted

## 每个会话独立维护。反馈不参与对局 seq、规则请求或重连凭据交换。
const COMMANDS := ["confirm_broadcast", "cancel_choice", "location_choice", "activate", "player_choice", "card_choice", "option_choice", "active_choice", "set_concealed", "move", "play_group", "end_action", "deploy"]
const WINDOW_MS := 60000
const MEMBER_LIMIT := 3
const ROOM_LIMIT := 12
var commands:Array = []
var _pending:Array[String] = []
var _recent:Array[Dictionary] = []

static func valid_id(id:Variant) -> bool:
	if not id is String or id.length() != 32: return false
	for c in id:
		if c not in "0123456789abcdef": return false
	return true

func reset() -> void:
	_pending.clear()
	_recent.clear()
	commands.clear()

func record(command:String, authority, sender:int, sequence:int) -> Dictionary:
	var service = Engine.get_main_loop().root.get_node_or_null('BugFeedback')
	if service == null or service.logger == null or command not in COMMANDS: return {}
	var entry := {'command':command,'seat':authority.observer_for(sender),'seq':sequence,'ticks_ms':Time.get_ticks_msec()}
	commands.append(entry)
	if commands.size() > 64: commands.pop_front()
	return entry

func request(session, id:String) -> Error:
	if not valid_id(id): return ERR_INVALID_PARAMETER
	if session._host:
		if not session.local_solo or not session.room.members.get(1,{}).get("connected",false): return ERR_UNAVAILABLE
		session.feedback_result.emit(id,_save(session,id))
		return OK
	if not session.match_connection_live(): return ERR_UNAVAILABLE
	for member in session.view.get("members",[]):
		if member is Dictionary and member.get("id") == session.peer_id() and member.get("connected") == true:
			if id in _pending: return ERR_ALREADY_IN_USE
			var result:Error = session.transport.send(1,{"kind":"feedback_request","id":id})
			if result == OK:
				_pending.append(id)
				if _pending.size() > ROOM_LIMIT: _pending.pop_front()
			return result
	return ERR_UNAVAILABLE

func receive(session, connection:int, member:int, message:Dictionary) -> void:
	var id = message.get("id")
	if not valid_id(id): return
	if not session._host:
		if connection != 1 or message.kind != "feedback_result" or message.size() != 3 or not message.get("ok") is bool or id not in _pending: return
		_pending.erase(id)
		session.feedback_result.emit(id,message.ok)
		return
	if message.kind != "feedback_request" or message.size() != 2 or not session.dedicated or connection <= 1: return
	if session._member_by_peer.get(connection) != member or session._peer_by_member.get(member) != connection: return
	if not session.room.members.get(member,{}).get("connected",false): return
	var ok := _admit(member,id) and _save(session,id)
	session.transport.send(connection,{"kind":"feedback_result","id":id,"ok":ok})

func _admit(member:int, id:String) -> bool:
	var now := Time.get_ticks_msec()
	while not _recent.is_empty() and now - _recent.front().time >= WINDOW_MS: _recent.pop_front()
	if _recent.size() >= ROOM_LIMIT: return false
	if not _recent.is_empty() and now - _recent.back().time < 2000: return false
	var count := 0
	for item in _recent:
		if item.id == id: return false
		if item.member == member: count += 1
	if count >= MEMBER_LIMIT: return false
	_recent.append({"time":now,"member":member,"id":id})
	return true

static func _save(session, id:String) -> bool:
	var service = Engine.get_main_loop().root.get_node_or_null("BugFeedback")
	return service != null and service.has_method("save_authority") and service.save_authority(session,id)
