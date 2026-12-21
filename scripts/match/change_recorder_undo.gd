extends RefCounted

const Validator = preload("res://scripts/match/change_recorder_validator.gd")
const FACT_TYPE := "GameLog.fact"


static func record_undo(rec, window: Array, containers: Dictionary = {}, reborn: Dictionary = {}) -> bool:
	if not rec.enabled or not rec.error.is_empty():
		return false
	var born: Dictionary = {}
	var deleted: Dictionary = {}
	for entry in window:
		if entry is Array and entry.size() >= 3:
			if int(entry[1]) == 2:
				born[int(entry[0])] = true
			elif int(entry[1]) == 0:
				deleted[int(entry[0])] = true
	var adds: Array = []
	var changes: Array = []
	var retracts: Array = []
	var removes: Array = []
	var touched: Array = []
	for index in range(window.size() - 1, -1, -1):
		var entry = window[index]
		if not entry is Array or entry.size() < 2:
			continue
		var object_id: int = int(entry[0])
		match int(entry[1]):
			2:
				if deleted.has(object_id):
					continue
				var gone: Array = [object_id, 0, entry[2], [-1, -1, -1]]
				gone.append_array(entry.slice(3))
				if str(rec._codec.type_name(int(entry[2]))) == FACT_TYPE:
					retracts.append(gone)
				else:
					removes.append(gone)
			0:
				if born.has(object_id):
					continue
				var back: Array = [object_id, 2, entry[2]]
				back.append_array(entry.slice(4))
				adds.append(back)
			1:
				if born.has(object_id):
					continue
				var swapped: Array = [object_id, 1]
				for item in entry.slice(2):
					var declaration: Array = rec._codec.dicts.fields[int(item[0]) - 1] if int(item[0]) >= 1 and int(item[0]) <= (rec._codec.dicts.fields as Array).size() else []
					if not declaration.is_empty() and str(declaration[0]) in ["Array", "Dictionary"]:
						if not touched.has(object_id):
							touched.append(object_id)
						continue
					swapped.append([item[0], item[2], item[1]])
				if swapped.size() > 2:
					changes.append(swapped)
	removes = Validator.holders_first(removes)
	var rebound_backup: Array = []
	for item in adds:
		var add_id: int = int(item[0])
		if reborn.has(add_id):
			rebound_backup.append([add_id, snapshot_binding(rec, add_id)])
			rebind_object(rec, add_id, reborn[add_id])
	var contents: Array = []
	for container_id in touched:
		var live = containers.get(container_id)
		var before = rec._container_content.get(container_id)
		if live == null or before == null:
			restore_rebound(rec, rebound_backup)
			rec.error = "撤回入档：容器 %d 没有可用的撤回前内容或活容器" % container_id
			return false
		var after: Array = rec._content_code(live, false)
		if not rec.error.is_empty() or after.is_empty():
			restore_rebound(rec, rebound_backup)
			if rec.error.is_empty():
				rec.error = "撤回入档：容器 %d 撤回后内容含未编号的引用" % container_id
			return false
		if after == before:
			continue
		var owner: String = "Array" if live is Array else "Dictionary"
		var field_id: int = rec._codec.field_id(owner, "items" if live is Array else "entries", true, "list" if live is Array else "pairs")
		contents.append([container_id, 1, [field_id, before, after]])
	var entries: Array = []
	entries.append_array(adds)
	entries.append_array(changes)
	entries.append_array(contents)
	entries.append_array(retracts)
	entries.append_array(removes)
	if entries.is_empty():
		return true
	var step_id: int = rec.begin_step("undo")
	if step_id <= 0:
		restore_rebound(rec, rebound_backup)
		return false
	if not entries.is_empty():
		rec._begin_write()
		var step: Dictionary = rec._current_step()
		if not rec._emit("change", {"step": step_id, "entries": entries}):
			rec._abandon_write()
			restore_rebound(rec, rebound_backup)
			rec.end_step(step_id)
			return false
		rec._append_step_entries(step, entries)
	for item in removes:
		var removed_id: int = int(item[0])
		rec._born_emitted.erase(removed_id)
		rec._container_content.erase(removed_id)
		erase_cached_id(rec, removed_id)
	for item in retracts:
		rec._born_emitted.erase(int(item[0]))
	for item in adds:
		rec._born_emitted[int(item[0])] = true
	for item in contents:
		rec._container_content[int(item[0])] = item[2][2]
	rec.end_step(step_id)
	return rec.error.is_empty()


static func snapshot_binding(rec, object_id: int):
	if rec._number_source != null and rec._number_source.has_method("live_bindings"):
		return rec._number_source.live_bindings().get(object_id)
	for key in rec._object_ids:
		if int(rec._object_ids[key]) == object_id:
			var ref = rec._objects.get(key)
			return ref.get_ref() if ref is WeakRef else null
	return null


static func restore_rebound(rec, backup: Array) -> void:
	for i in range(backup.size() - 1, -1, -1):
		var pair: Array = backup[i]
		var object_id: int = int(pair[0])
		if pair[1] == null:
			erase_cached_id(rec, object_id)
		else:
			rebind_object(rec, object_id, pair[1])


static func erase_cached_id(rec, object_id: int) -> void:
	for key in rec._object_ids.keys():
		if int(rec._object_ids[key]) == object_id:
			rec._object_ids.erase(key)
			rec._objects.erase(key)


static func rebind_object(rec, object_id: int, value) -> void:
	if value == null:
		return
	erase_cached_id(rec, object_id)
	if value is Object:
		var iid: int = value.get_instance_id()
		rec._object_ids[iid] = object_id
		rec._objects[iid] = weakref(value)
	elif value is Array or value is Dictionary:
		if rec._number_source == null:
			rec._object_ids[rec._fallback_identity(value)] = object_id
	if rec._number_source != null and rec._number_source.has_method("rebind"):
		rec._number_source.rebind(object_id, value)


static func seed_container_baselines(rec, containers: Array, exclude: Array = [], deleted_slots: Dictionary = {}) -> bool:
	if not rec.enabled or not rec.error.is_empty():
		return false
	# 仅在恢复旧内容时识别仍被历史容器持有的已删对象，不写入续录号源。
	var retired := {}
	for id in deleted_slots:
		var original = deleted_slots[id].original()
		if original != null: retired[original] = id
	var staged: Dictionary = {}
	for container in containers:
		if not (container is Array or container is Dictionary):
			rec.error = "容器基线收到非容器值"
			return false
		if _is_excluded(container, exclude):
			continue
		var container_id: int = rec._known_id(container)
		if container_id <= 0:
			continue
		var content: Array = rec.Encoder.content_code(rec, container, false, retired)
		if not rec.error.is_empty() or content.is_empty():
			if rec.error.is_empty():
				rec.error = "容器基线内容含未编号的引用: 容器 %d" % container_id
			return false
		staged[container_id] = content
	for id in staged:
		rec._container_content[id] = staged[id]
	return true


static func _is_excluded(container, exclude: Array) -> bool:
	for item in exclude:
		if is_same(item, container):
			return true
	return false
