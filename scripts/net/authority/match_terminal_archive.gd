extends RefCounted

## 自然终局的幂等归档结算：关闭记录器、生成独立 .fatereplay 终局录像、
## 按运行期身份清理保留副本/本次工作档/托管来源甲档，不销毁内存终局视图。

static func reset(host) -> void:
	host._terminal_archive_settled = false
	host._terminal_archive_result = {}
	host.last_finished_replay_path = ""


static func settle(host) -> Dictionary:
	if not host.started or not GameProgress.is_game_over or host._archive_pulse_running:
		return {}
	if host._terminal_archive_settled:
		return host._terminal_archive_result
	if not host.close_archive():
		var reason:String = host.error
		if reason.is_empty() and host.recorder != null: reason = host.recorder.error
		host._terminal_archive_result = {"ok": false, "code": "archive_error", "reason": reason if not reason.is_empty() else "终局档案关闭失败"}
		host._terminal_archive_settled = true
		return host._terminal_archive_result
	var managed = preload("res://scripts/match/managed_archive_claim.gd")
	managed.retire_recording(host.archive_claim, true)
	var replay := preload("res://scripts/match/finished_replay.gd").publish(host.recorder, host.archive_claim)
	if not replay.ok:
		host._terminal_archive_result = {"ok": false, "code": "archive_error", "reason": replay.error}
		host._terminal_archive_settled = true
		return host._terminal_archive_result
	var cleaned:bool = replay.may_clean and replay.lease.verify_read()
	if cleaned:
		var owned := preload("res://scripts/io/archive_delete.gd").new()
		for claim in [host.recorder.retained_copy_claim, host.archive_claim]:
			if claim.is_empty(): continue
			if claim.get("identity", "").is_empty() or not owned.delete_owned(claim.root, claim.path, claim.identity).ok:
				cleaned = false
			else: managed.forget(claim)
		if not managed.remove_restored_source(host.restored_source_claim): cleaned = false
	replay.lease.close_read()
	host.archive_claim = {}
	host.restored_source_claim = {}
	host.last_finished_replay_path = str(replay.get("path", ""))
	host._terminal_archive_result = {"ok": true, "code": "finished", "reason": "" if cleaned else "整局录像已保留，部分存档未确认清理", "path": host.last_finished_replay_path}
	host._terminal_archive_settled = true
	return host._terminal_archive_result
