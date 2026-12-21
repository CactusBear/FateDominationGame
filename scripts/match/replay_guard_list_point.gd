extends RefCounted

# 同一守卫记录同时承载执行位置和撤回窗口；两者只能一起通过校验。
const Tail = preload("res://scripts/match/replay_archive_tail.gd")
const KIND := Tail.GUARD
const Runtime = preload("res://scripts/system/effect_manager/guard_archive_list_runtime.gd")
const RandomPoint = preload("res://scripts/match/replay_random_checkpoint.gd")
const PendingPoint = preload("res://scripts/match/replay_pending_point.gd")
const Changes = preload("res://scripts/match/change_recorder.gd")
const WindowPoint = preload("res://scripts/match/replay_guard_window_point.gd")

static func _valid_boundary(row:Dictionary) -> bool:
	var id = row.get("step")
	return row.get("kind") == "step_end" and id is int and id > 0 and row.has(RandomPoint.KEY) and not PendingPoint.unsupported_reason(row.get(PendingPoint.KEY)).is_empty()

static func append(replay) -> String:
	if not replay._recording or replay._changes == null or not is_same(Changes.active(), replay._changes): return "没有本局写档器"
	var progress := GameProgress.archive_guard_progress_refusal()
	if not progress.is_empty(): return progress
	# 空录制栈上询问 current_step 会新开步，不能用它判断停点。
	if replay._change_step != 0 or not replay._changes._open.is_empty() or not replay._changes._stack.is_empty(): return "变化步尚未闭合"
	var state:Dictionary = EffectManager.archive_guard_list_description()
	if state.is_empty(): return "不支持此效果执行现场"
	var captured:Dictionary = replay._undo.portable_window(state.undo_token)
	if not captured.ok: return captured.error
	var parsed:Dictionary = MatchSaveFile.read(replay.save.path)
	if not parsed.ok or parsed.truncated or not parsed.incomplete.is_empty(): return "无法核验当前已写档案"
	var records:Array = [parsed.header] + replay.change_records(parsed.records)
	var boundary := Tail.last_rule(parsed.records)
	if not _valid_boundary(boundary) or boundary[RandomPoint.KEY] != RandomPoint.capture(replay._entropy): return "附属记录未对应当前完整根步及随机流"
	var selected := Tail.select(parsed.records, boundary)
	if not selected.error.is_empty(): return selected.error
	var effect_id:int = replay._changes._known_id(state.effect)
	if effect_id <= 0: return "根效果没有已有编号"
	var ids:Array = []
	for f in state.funcs:
		var id:int = replay._changes._known_id(f)
		if id <= 0: return "列表函数没有已有编号"
		ids.append(id)
	var row := {"kind":KIND, "step":boundary.step, "root_effect":effect_id, "funcs":ids,
		"next_index":state.next_index, "applied":state.applied, "budget":state.budget, "window":captured.window}
	var failure := WindowPoint.validate(row.window, effect_id, _initial_table(parsed), records)
	if not failure.is_empty(): return failure
	if not selected.guard.is_empty():
		return "" if selected.guard == row else "当前完整根步已有不同的守卫记录"
	return "" if replay.append_side_record(row) else replay.error

static func _initial_table(parsed:Dictionary) -> Dictionary:
	return bytes_to_var(parsed.files[parsed.header.initial.file])

static func prepare_loaded(replay, row:Dictionary, boundary:Dictionary, table:Dictionary, crash_recovery := false) -> Dictionary:
	var loaded:Dictionary = replay.last_restore
	if (replay.truncated and not crash_recovery) or loaded.get("stopped_at", -1) != 0 or str(loaded.get("resume_error", "")).is_empty():
		return {"error":"不是完整且暂停的存档点"}
	var progress := GameProgress.archive_guard_progress_refusal()
	if not progress.is_empty(): return {"error":progress}
	if not _valid_boundary(boundary) or not row.get("step") is int or row.step != boundary.step: return {"error":"效果层记录不在对应完整根步"}
	if row.size() != 8 or not row.get("root_effect") is int or row.root_effect <= 0 or not row.get("funcs") is Array or not row.get("next_index") is int or not row.get("applied") is bool or not Runtime.valid_budget(row.get("budget")):
		return {"error":"效果层字段或预算无效"}
	var effect = loaded.bindings.get(row.root_effect)
	if not effect is BaseEffect or row.funcs.size() != effect._funcs.size(): return {"error":"根效果或列表引用无效"}
	for i in range(row.funcs.size()):
		var id = row.funcs[i]
		if not id is int or id <= 0: return {"error":"列表函数编号无效"}
		var f = loaded.bindings.get(id)
		if not f is BaseFunc or not is_same(f, effect._funcs[i]): return {"error":"函数编号与已恢复效果列表不一致"}
	var failure := WindowPoint.validate(row.get("window"), row.root_effect, table, loaded.records)
	if not failure.is_empty(): return {"error":failure}
	var view = GameLog.fact_service_view()
	if view == null or view.journal.entries.size() != row.window.facts[1]: return {"error":"撤回事实尾不在已恢复局面"}
	return {"error":"", "effect":effect, "row":row}

static func is_tail(parsed:Dictionary) -> bool:
	var boundary := Tail.last_rule(parsed.records)
	if not _valid_boundary(boundary): return false
	var selected := Tail.select(parsed.records, boundary)
	if not selected.error.is_empty() or selected.guard.is_empty(): return false
	var step = selected.guard.get("step")
	return step is int and step == boundary.step
