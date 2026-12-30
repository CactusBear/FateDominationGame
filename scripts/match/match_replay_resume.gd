extends RefCounted

## 读档后续录开写与截断另存（MatchReplayLoader 单职责子模块）。
## 只处理已通过还原与审计确认后的截断复制、回读核验、变化记录器开写及守卫接管落盘。

static func resume_after_load(r, target: String, maintenance: Callable) -> bool:
	var guard:Dictionary = r.last_restore.get("guard_point", {})
	if guard.is_empty() and not str(r.last_restore.get("resume_error", "")).is_empty():
		push_warning("待答停点不支持续玩，步号 %d" % int(r.last_restore.get("applied", 0)))
		r.error = r.PendingPoint.UNSUPPORTED
		return false
	if r.last_restore.is_empty() or not bool(r.last_restore.get("loaded", false)):
		r.error = "尚未读档，不能续录"
		return false
	if target.is_empty() or DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
		r.error = "续录存档已存在，不覆盖"
		return false
	var records: Array = r.last_restore.get("records", [])
	var stopped_at: int = int(r.last_restore.get("stopped_at", 0))
	var complete_steps: int = int(r.last_restore.get("applied", 0))
	var keep: int = r.Fold.records_through_step(records, complete_steps)
	if keep < 1:
		r.error = "无法换算截断位置（完整还原 %d 个根步）" % complete_steps
		return false
	var prefix: Array = records.slice(0, keep)
	var tail: Dictionary = r.last_restore.get("side_tail", {})
	prefix.append_array(tail.get("before", []))
	if not save_truncated(r, target, prefix, maintenance):
		return false
	# 只数已复制且读回校验的 change 条目；未复制的尾部、头和步界不占坐标。
	var prefix_change_entries := 0
	for index in range(1, prefix.size()):
		var record: Dictionary = prefix[index]
		if record.kind == "change":
			prefix_change_entries += record.entries.size()
	var numbers = r.Numbers.new(r.last_restore.get("bindings", {}), int(r.initial_allocation_next_id(r.last_restore)))
	if not numbers.error.is_empty():
		r.error = numbers.error
		return false
	var graph = r.InstallLifetime.publication_backing().get("result")
	if graph != null:
		for group in graph.context_groups:
			numbers.context_ids[graph.context_groups[group]] = group
	if not open_resumed(r, target, numbers, r.last_restore.get("dictionaries", {}), maintenance, prefix_change_entries):
		return false
	if not guard.is_empty():
		var effect:BaseEffect = r.last_restore.bindings[guard.root_effect]
		var adopt := Callable(r._undo, "adopt_archive_window").bind(r._changes, guard.window)
		var failure := EffectManager.restore_archive_guard_list(effect, guard.next_index, guard.applied, guard.budget, r._context, adopt)
		if not failure.is_empty():
			r.error = failure + ("：" + r._undo.error if not r._undo.error.is_empty() else "")
			return false
		if not r.append_side_record(guard): return false
		var after: Array = tail.after
		for row in after:
			if not r._tick(maintenance) or not r.save.append(row):
				if r.error.is_empty(): r.error = r.save.error
				return false
		if not verify_copy(r, target, prefix + [guard] + after, maintenance): return false
		r.last_restore.resume_error = ""
	if not preload("res://scripts/system/global/match_phase_advance.gd").restore_choice(GameProgress, r._context):
		r.error = "流程待选状态与恢复的请求不一致"
		return false
	r._loaded_files.clear()
	r.truncated = r.truncated or stopped_at > 0
	return true


static func save_truncated(r, target: String, records: Array, maintenance: Callable) -> bool:
	var copy = r.SaveFile.new()
	if not copy.create(target, records[0]):
		r.error = copy.error
		return false
	var names: Array = r._loaded_files.keys()
	names.sort()
	for name in names:
		if not r._tick(maintenance) or not copy.append_file(str(name), r._loaded_files[name]):
			if r.error.is_empty(): r.error = copy.error
			copy.close()
			return false
	for index in range(1, records.size()):
		if not r._tick(maintenance) or not copy.append(records[index]):
			if r.error.is_empty(): r.error = copy.error
			copy.close()
			return false
	copy.close()
	return verify_copy(r, target, records, maintenance)


static func verify_copy(r, target:String, records:Array, maintenance:Callable) -> bool:
	var verified: Dictionary = r.SaveFile.read(target, maintenance)
	if not verified.ok or verified.truncated or not verified.incomplete.is_empty() or verified.header != records[0] \
			or verified.files != r._loaded_files or verified.records != records.slice(1):
		r.error = "续录存档另存校验失败"
		return false
	return true


static func open_resumed(r, target: String, numbers, dictionaries: Dictionary, maintenance: Callable, prefix_change_entries: int) -> bool:
	if not r.save.open_append(target, maintenance):
		r.error = r.save.error
		return false
	r._changes = r.ChangeRecorder.new()
	r._changes.patch_min_items = r.patch_min_items
	r._changes.start(dictionaries, {"next_id": numbers.next_id()}, numbers, Callable(r, "_write_change_record"), prefix_change_entries)
	if not r._changes.error.is_empty():
		r.error = r._changes.error
		r._close_unchecked()
		return false
	var containers: Array = []
	for id in r.last_restore.get("bindings", {}):
		var value = r.last_restore.bindings[id]
		if value is Array or value is Dictionary:
			containers.append(value)
	if not r._changes.seed_container_baselines(containers, [], r.last_restore.get("deleted_slots", {})):
		r.error = r._changes.error
		r._close_unchecked()
		return false
	r._change_known_objects.clear()
	for object_id in range(1, numbers.next_id()):
		r._change_known_objects.append(int(object_id))
	r._recording = true
	r.ChangeRecorder.install(r._changes)
	r._undo = r.UndoWiring.build(r._context)
	r.UndoSlot.install(r._undo)
	EffectManager.seed_execution_scene()
	var guard_cfg: Dictionary = r.last_restore.get("header", {}).get("runtime_guard", {})
	if not guard_cfg.is_empty() and not EffectManager.configure_runtime_guard(guard_cfg):
		r.error = "恢复运行时保护配置无效"
		r._close_unchecked()
		return false
	GameLog.add_record_hook(r._on_fact_recorded)
	return true
