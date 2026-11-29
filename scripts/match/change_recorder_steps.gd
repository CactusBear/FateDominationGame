extends RefCounted

const Validator = preload("res://scripts/match/change_recorder_validator.gd")
const FACT_TYPE := "GameLog.fact"
const FACT_FIELDS := ["round", "phase", "type", "actor", "target", "place", "object", "tags", "data"]


static func record_change(rec, object: Object, field_name: String, before, after) -> bool:
	if not rec.enabled or not rec.error.is_empty() or object == null:
		return false
	if object == null or field_name.is_empty():
		rec.error = "变化字段未声明: " + field_name
		return false
	var split: int = field_name.rfind(".")
	if split <= 0:
		rec.error = "变化字段名缺少归属: " + field_name
		return false
	var owner: String = field_name.substr(0, split)
	var name: String = field_name.substr(split + 1)
	var object_id: int = rec._known_id(object)
	if object_id <= 0:
		return true
	var field_id: int = rec._codec.field_id(owner, name, true)
	if field_id <= 0:
		rec.error = "变化字段未声明: %s @ %s" % [field_name, rec._context_label(object)]
		return false
	rec._begin_write()
	var old_code: Array = rec._value_code(before, false, false)
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	var new_code: Array = rec._value_code(after, true)
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	if old_code == new_code and rec._container_entries.is_empty():
		rec._abandon_write()
		return true
	var field_entries: Array = []
	if old_code != new_code:
		field_entries.append([object_id, 1, [field_id, old_code, new_code]])
	return commit_write(rec, field_entries)


static func record_container_change(rec, container) -> bool:
	if not rec.enabled or not rec.error.is_empty():
		return false
	if not (container is Array or container is Dictionary):
		rec.error = "容器变化上报收到非容器值"
		return false
	if int(rec._known_id(container)) <= 0:
		return true
	rec._begin_write()
	rec._value_code(container, true)
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	return commit_write(rec, [])


static func commit_write(rec, tail_entries: Array) -> bool:
	var entries: Array = rec._close_closure()
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	entries.append_array(rec._container_entries)
	rec._container_entries = []
	entries.append_array(tail_entries)
	if entries.is_empty():
		rec._abandon_write()
		return true
	if not emit(rec, "change", {"step": rec._current_step_id(), "entries": entries}):
		rec._abandon_write()
		return false
	append_step_entries(rec, rec._current_step(), entries)
	return true


static func record_fact(rec, fact: Dictionary) -> bool:
	if not rec.enabled or not rec.error.is_empty() or fact.is_empty():
		return false
	var step: Dictionary = rec._current_step()
	rec._begin_write()
	var object_id: int = rec._allocate_number()
	if object_id <= 0:
		rec.error = "事实条目无法取得编号"
		rec._abandon_write()
		return false
	var items: Array = []
	for name in FACT_FIELDS:
		var field_id: int = rec._codec.field_id(FACT_TYPE, name, true)
		if field_id <= 0:
			rec.error = "事实字段未声明: " + name
			rec._abandon_write()
			return false
		var code: Array = rec._value_code(fact.get(name), true)
		if not rec.error.is_empty():
			rec._abandon_write()
			return false
		items.append([field_id, code])
	var entries: Array = rec._close_closure()
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	var entry: Array = [object_id, 2, rec._codec.type_id(FACT_TYPE, true)]
	entry.append_array(items)
	entries.append(entry)
	if not emit(rec, "change", {"step": rec._current_step_id(), "entries": entries}):
		rec._abandon_write()
		return false
	append_step_entries(rec, step, entries)
	return true


static func record_delete(rec, object: Object, positions: Array) -> bool:
	if not rec.enabled or not rec.error.is_empty() or object == null:
		return false
	var step: Dictionary = rec._current_step()
	rec._begin_write()
	var object_id: int = rec._known_id(object)
	if object_id <= 0:
		object_id = rec._ensure_reference(object)
		if object_id <= 0 or not rec.error.is_empty():
			rec._abandon_write()
			return false
	var type_name: String = rec._type_name(object)
	if type_name.is_empty():
		rec.error = "删除对象类型未声明 @ " + rec._context_label(object)
		rec._abandon_write()
		return false
	var items: Array = rec._field_items(object, type_name, true)
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	var entries: Array = rec._close_closure()
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	var slots: Array = [-1, -1, -1]
	for index in range(mini(3, positions.size())):
		slots[index] = int(positions[index])
	var entry: Array = [object_id, 0, rec._codec.type_id(type_name, true), slots]
	entry.append_array(items)
	entries.append(entry)
	if not emit(rec, "change", {"step": rec._current_step_id(), "entries": entries}):
		rec._abandon_write()
		return false
	append_step_entries(rec, step, entries)
	rec._born_emitted.erase(object_id)
	if not rec._marks.is_empty():
		rec._held_deleted.append(object)
	return true


static func register_birth_object(rec, object: Object) -> bool:
	if not rec.enabled or not rec.error.is_empty() or object == null:
		return false
	if rec._known_id(object) > 0:
		return true
	var step: Dictionary = rec._current_step()
	rec._begin_write()
	var object_id: int = rec._ensure_reference(object)
	if object_id <= 0 or not rec.error.is_empty():
		rec._abandon_write()
		return false
	var entries: Array = rec._close_closure()
	if not rec.error.is_empty():
		rec._abandon_write()
		return false
	if entries.is_empty():
		rec._abandon_write()
		return true
	if not emit(rec, "change", {"step": rec._current_step_id(), "entries": entries}):
		rec._abandon_write()
		return false
	append_step_entries(rec, step, entries)
	return true


static func emit(rec, kind: String, payload: Dictionary) -> bool:
	if not rec.enabled or not rec.error.is_empty():
		return false
	var record: Dictionary = payload.duplicate(true)
	record["kind"] = kind
	var journal: Array = []
	if kind == "change":
		sync_declarations(rec)
		var born: Array = []
		var removed: Array = []
		var types: int = (rec._codec.dicts.types as Array).size()
		var fields: int = (rec._codec.dicts.fields as Array).size()
		var frame_born: Dictionary = {}
		for entry in record.get("entries", []):
			if entry is Array and entry.size() >= 2 and int(entry[1]) == 2 and int(entry[0]) > 0:
				frame_born[int(entry[0])] = true
		for entry in record.get("entries", []):
			var checked: Dictionary = Validator.validate_entry(entry, rec._known_ids, born, removed, types, fields, rec._declaration_ids, frame_born, journal)
			if not checked.ok:
				revert_known(rec, journal)
				rec.error = "变化账本校验失败: " + str(checked.error)
				return false
	if not rec._writer.is_valid():
		commit_emit(rec)
		return true
	var appends: Dictionary = rec._codec.peek_appends()
	if not appends.is_empty():
		record["dicts"] = appends
	if not bool(rec._writer.call(record)):
		revert_known(rec, journal)
		if rec.error.is_empty():
			rec.error = "变化流写入失败"
		return false
	rec._codec.commit_appends()
	if kind == "change":
		rec._written_entries += record.entries.size()
	commit_emit(rec)
	return true


static func commit_emit(rec) -> void:
	for object_id in rec._pending_born:
		rec._born_emitted[int(object_id)] = true
	rec._pending_born.clear()
	rec._new_mappings.clear()


static func revert_known(rec, journal: Array) -> void:
	for index in range(journal.size() - 1, -1, -1):
		var item: Array = journal[index]
		if bool(item[1]):
			rec._known_ids.erase(int(item[0]))
		else:
			rec._known_ids[int(item[0])] = true


static func sync_declarations(rec) -> void:
	var fields: Array = rec._codec.dicts.fields
	while rec._declaration_scan < fields.size():
		var declaration = fields[rec._declaration_scan]
		if declaration is Array and declaration.size() == 3 and str(declaration[2]) == "declaration":
			rec._declaration_ids[rec._declaration_scan + 1] = true
		rec._declaration_scan += 1


static func append_step_entries(rec, step: Dictionary, entries: Array) -> void:
	if not rec._marks.is_empty():
		for entry in entries:
			if entry is Array and entry.size() >= 2:
				rec._retained.append(entry.duplicate(true))
	var merge: bool = not rec._writer.is_valid()
	for entry in entries:
		if not entry is Array or entry.size() < 2:
			continue
		if merge and int(entry[1]) == 1:
			var key: String = str(int(entry[0])) + ":" + str(int(entry[2][0]))
			if step.segment.has(key):
				var index: int = int(step.segment[key])
				var merged: Array = step.entries[index]
				merged[2][merged[2].size() - 1] = entry[2][2]
				continue
			step.segment[key] = step.entries.size()
		step.entries.append(entry.duplicate(true))


static func ensure_system_step(rec) -> int:
	if rec._system_step > 0 and rec._open.has(rec._system_step):
		return rec._system_step
	var step_id: int = rec._next_step_id
	rec._next_step_id += 1
	rec._open[step_id] = {"id":step_id, "kind":"system", "parent":-1, "effect":0, "entries":[], "segment":{}}
	rec._system_step = step_id
	if not emit(rec, "step_begin", {"step": step_id, "parent": -1, "effect": 0, "step_kind": "system"}):
		return 0
	return step_id


static func close_system_step(rec) -> void:
	if rec._system_step <= 0 or not rec._open.has(rec._system_step):
		rec._system_step = 0
		return
	var closing: int = rec._system_step
	var step: Dictionary = rec._open[rec._system_step]
	rec._system_step = 0
	if not emit(rec, "step_end", {"step": closing}):
		return
	rec._open.erase(closing)
	if not step.entries.is_empty():
		var result: Array = [int(step.effect), int(step.parent)]
		result.append_array(step.entries)
		if not rec._writer.is_valid():
			rec._steps.append(result)
