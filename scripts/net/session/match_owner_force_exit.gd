extends RefCounted

## 房主立即强制退出对局并带全员退回房间大厅的权威侧执行器。
## 纯净 session 层模块（无任何 UI 依赖），供 lobby_session.gd 调用。
const DiscardExecutor = preload("res://scripts/net/authority/match_discard_executor.gd")
const DiscardExit = preload("res://scripts/net/session/match_discard_exit.gd")

## 权威端处理 match_owner_force_exit：无需投票、无视其他玩家是否掉线，立即结束当前对局并使全员退回房间大厅。
static func execute_authority_force_exit(s, sender: int, args: Variant) -> Dictionary:
	if not args is Dictionary:
		return {"ok": false, "reason": "请求参数无效"}
	if s.local_solo:
		return {"ok": false, "reason": "单机对局没有房间大厅可退回"}
	if s.room.phase != "playing" or not s.match_authority.started:
		return {"ok": false, "reason": "当前没有进行中的联机对局"}
	if sender != s.room.owner:
		return {"ok": false, "reason": "只有房主可以立即强制退出到房间"}
	if not s.room.members.has(sender) or not s.room.members[sender].connected:
		return {"ok": false, "reason": "房主当前未在线"}
	if s.match_authority._archive_pulse_running:
		return {"ok": false, "reason": "当前动作正在写入记录，请稍候片刻再试"}
	# 若之前有未决保存退出投票，先解除暂停并重置投票状态。
	s.match_exit.phase = "idle"
	s.match_exit.purpose = "save_exit"
	s.match_exit.reason = ""
	s.match_authority.set_exit_vote_paused(false)
	var discard_ready: bool = not str(s.match_authority.archive_claim.get("identity", "")).is_empty()
	var cleanup: Dictionary
	if discard_ready:
		cleanup = DiscardExecutor.run(s.match_authority, true)
	else:
		var closed: bool = s.match_authority.close_archive()
		cleanup = {"ok": closed, "reason": "房主已强制结束本局并返回房间大厅"}
	var reason := "房主已强制结束本局，全员返回房间大厅"
	if not cleanup.get("ok", false) and not str(cleanup.get("reason", "")).is_empty():
		reason += "（" + str(cleanup.get("reason", "")) + "）"
	DiscardExit.leave(s, bool(cleanup.get("ok", true)), reason, "", "")
	return {"ok": true, "reason": reason}
