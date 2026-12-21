extends RefCounted

## 大厅到对局视图的出站投影：座位显示名与基础操作集合。
## 只读取会话与权威状态，不推进对局、不修改规则数据。

static func seat_name(session, pid: int, fallback: String) -> String:
	if session.local_solo:
		return fallback
	var member: int = session.match_authority.controllers.get(pid, -1)
	if member == 0:
		var index := 1
		for seat in session.match_authority.controllers:
			if seat < pid and session.match_authority.controllers[seat] == 0:
				index += 1
		return "AI %d" % index
	var nickname := str(session.room.members.get(member, {}).get("name", "")).strip_edges()
	return fallback if nickname.is_empty() else nickname


static func bind_room_names(session, state: Dictionary) -> void:
	for player in state.get("players", []):
		player.player_name = seat_name(session, player.id, player.player_name)


static func base_actions(session, peer: int) -> Dictionary:
	var waiting: Array = session._disconnected_players()
	session.match_exit.synchronize(session)
	var actions: Dictionary = session.match_authority.actions_for(peer) if waiting.is_empty() and not session.management_paused and not session.match_exit.blocked() else {}
	actions["exit_vote"] = session.match_exit.projection(peer, peer == session.room.owner)
	actions["management_paused"] = session.management_paused
	var names: Array = []
	for pid in waiting:
		names.append(seat_name(session, pid, str(GameData.player_data_library[pid].get("player_name", "玩家"))))
	actions["connection_wait"] = {"paused": not waiting.is_empty(), "players": waiting, "names": names}
	var status: Dictionary = EffectManager.runtime_guard_status()
	# 只有当前房主收到异常效果归属，其他连接仅知道等待状态。
	actions["guard"] = {"paused": status.paused, "can_continue": status.paused and peer == session.room.owner and not session.management_paused and not session.match_exit.blocked()}
	if status.paused and peer == session.room.owner:
		actions["guard"]["diagnostic"] = session.match_authority.guard_diagnostic()
	if peer == session.room.owner and session.match_authority.recorder != null:
		actions["recording"] = {"active": session.match_authority.recorder._recording, "error": session.match_authority.recorder.error}
	return actions
