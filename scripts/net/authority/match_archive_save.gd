extends RefCounted

## 同一存档入口供游戏投票与本机管理员组合；不关闭、不释放、不删除。
const SaveFile = preload("res://scripts/match/save_file.gd")
const GuardPoint = preload("res://scripts/match/replay_guard_list_point.gd")
const RecoverySeats = preload("res://scripts/net/session/recovery_seat_bindings.gd")

static func save(authority, persist_recovery:Callable, verify:bool = false, retain_copy:bool = false) -> Dictionary:
	if not authority.confirm_audit(): return {"ok":false,"error":authority.error}
	if not authority.started or authority.recorder == null: return {"ok":false,"error":"当前对局未启用录制，不能声明存档成功"}
	var recorder = authority.recorder
	if not recorder.error.is_empty(): return {"ok":false,"error":recorder.error}
	if verify: EffectManager.report_execution_scene()
	if not recorder.save_ready(): return {"ok":false,"error":"存在尚未记入存档的状态，未保存"}
	var saved_hash:String = recorder.state_hash()
	if not recorder.error.is_empty(): return {"ok":false,"error":recorder.error}
	if not recorder.save.flush(): return {"ok":false,"error":"对局日志刷新失败"}
	# 流程游标与已处理目标在 GameProgress 中录制，只有效果暂停另需保护检查点。
	var guard := EffectManager.runtime_guard_status()
	var effect_paused:bool = guard.paused and guard.reason != "phase_flow_budget"
	if verify or guard.paused:
		var parsed:Dictionary = SaveFile.read(recorder.save.path)
		if not parsed.ok or parsed.truncated or not parsed.incomplete.is_empty():
			return {"ok":false,"error":"存档读回校验失败，未退出：" + str(parsed.error)}
		var records:Array = [parsed.header]
		records.append_array(recorder.change_records(parsed.records))
		var points:Dictionary = recorder.PendingPoint.archive_points(records)
		if not points.error.is_empty(): return {"ok":false,"error":"存档停点校验失败，未退出：" + str(points.error)}
		if not recorder.PendingPoint.unsupported_reason(points.pending.back()).is_empty():
			if not effect_paused:
				return {"ok":false,"error":"当前停点暂不能续玩，本次未退出。请先处理当前暂停或选择，再保存并退出。"}
			var seats:Dictionary = RecoverySeats.validate(parsed.header, authority.controllers)
			if not seats.ok: return {"ok":false,"error":seats.error}
			var failure := GuardPoint.append(recorder)
			if not failure.is_empty(): return {"ok":false,"error":"暂停现场未落盘，未退出：" + failure}
			var confirmed:Dictionary = SaveFile.read(recorder.save.path)
			if not confirmed.ok or confirmed.truncated or not confirmed.incomplete.is_empty() or not GuardPoint.is_tail(confirmed):
				return {"ok":false,"error":"保护停点末尾记录未通过存档读回"}
		elif effect_paused:
			return {"ok":false,"error":"保护现场没有对应的暂停检查点"}
	if not persist_recovery.is_valid() or not persist_recovery.call(): return {"ok":false,"error":"房间恢复状态写入失败"}
	if not authority.confirm_audit(): return {"ok":false,"error":authority.error}
	var notice := ""
	if retain_copy:
		var copy := preload("res://scripts/match/archive_retained_copy.gd").capture(recorder.save)
		if not copy.ok: return copy
		var previous:Dictionary = recorder.retained_copy_claim
		recorder.retained_copy_claim = copy.claim
		var managed = preload("res://scripts/match/managed_archive_claim.gd")
		managed.remember(copy.claim)
		if not previous.is_empty():
			var owned = preload("res://scripts/io/archive_delete.gd").new()
			if previous.identity.is_empty() or not owned.delete_owned(previous.root,previous.path,previous.identity).ok:
				notice = "新存档已保留；旧副本未确认清理"
			else: managed.forget(previous)
	recorder.mark_saved(saved_hash)
	return {"ok":true,"notice":notice,"result":{"state_hash":saved_hash,"records":recorder.save.written_records(),"saved":true}}
