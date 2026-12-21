extends RefCounted

## 作废执行后的会话收尾：结束本局、把结果送给每个真人、联机回大厅。
## 只有执行器已关闭记录器后才调用；不删除文件、不投票。
## 单机（local_solo）没有大厅可回：房间保持原样，由战板读 discard_report 后让玩家自行回主菜单。
static func leave(s, ok:bool, reason:String, vote_id:String = "", leave_tag:String = "") -> void:
	s.match_authority.end_closed_match()
	var solo:bool = s.local_solo
	if not solo:
		if not s.room.return_to_lobby(s.room.owner):
			s._restore_failed_closed = true
			s.error = "作废已处理，但大厅迁移失败；权威已停止，请联系管理员：" + s.room.error
			return
		s.selection = preload("res://scripts/net/authority/selection_authority.gd").new()
		s._masters = GameStart.get_masters_can_use()
		s._servants = GameStart.get_servants_can_use()
		s._clear_match_views()
	# 房主（成员 1）在本进程内，不经传输层：直接写本地收件箱；其余真人走可靠通道。
	var report := {"kind":"match_discard_result", "ok":ok, "reason":reason, "vote_id":vote_id, "leave_tag":leave_tag}
	s._match_inbox.receive(report)
	for id in s._peers:
		if not s.room.members.has(id) or id == 1: continue
		s._send(id, report, 1)
		if not solo: s._send(id, {"kind":"match_reset"}, 1)
	s._publish()
