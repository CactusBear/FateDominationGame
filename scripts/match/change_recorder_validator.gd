extends RefCounted

const Patch = preload("res://scripts/match/replay_container_patch.gd")


static func holders_first(removes: Array) -> Array:
	var refs: Dictionary = {}
	for entry in removes:
		var found: Dictionary = {}
		for item in entry.slice(4):
			if item is Array and item.size() == 2 and item[1] is Array:
				collect_refs(item[1], found, 0)
		refs[int(entry[0])] = found
	var pending: Array = removes.duplicate()
	var ordered: Array = []
	while not pending.is_empty():
		var picked: int = -1
		for index in pending.size():
			var candidate: int = int(pending[index][0])
			var held: bool = false
			for other in pending:
				if int(other[0]) != candidate and (refs[int(other[0])] as Dictionary).has(candidate):
					held = true
					break
			if not held:
				picked = index
				break
		if picked < 0:
			ordered.append_array(pending)
			break
		ordered.append(pending[picked])
		pending.remove_at(picked)
	return ordered


static func collect_refs(code: Array, found: Dictionary, depth: int) -> void:
	if depth > 64 or code.is_empty():
		return
	match str(code[0]):
		"r":
			if code.size() == 2:
				found[int(code[1])] = true
		"l":
			if code.size() == 2 and code[1] is Array:
				for element in code[1]:
					if element is Array and element.size() == 2 and element[0] is Array and element[1] is Array:
						collect_refs(element[0], found, depth + 1)
						collect_refs(element[1], found, depth + 1)
					elif element is Array:
						collect_refs(element, found, depth + 1)


static func validate_step_records(records: Array, existing_objects: Array = [], dictionaries: Dictionary = {}, known_set = null) -> Dictionary:
	var shared: bool = known_set is Dictionary
	var known: Dictionary = known_set if shared else {}
	var existing_lookup: Dictionary = {}
	if not shared:
		for object_id in existing_objects:
			if object_id is int and int(object_id) > 0:
				known[int(object_id)] = true
				existing_lookup[int(object_id)] = true
	var types: int = 0
	var fields: int = 0
	var declarations: Dictionary = {}
	if dictionaries is Dictionary:
		types = (dictionaries.get("types", []) as Array).size()
		var field_items: Array = dictionaries.get("fields", [])
		fields = field_items.size()
		for index in field_items.size():
			var declaration = field_items[index]
			if declaration is Array and declaration.size() == 3 and str(declaration[2]) == "declaration":
				declarations[index + 1] = true
	var born: Array = []
	var removed: Array = []
	for record in records:
		var result: Dictionary = validate_step(record, known, types, fields, shared, declarations)
		if not result.ok:
			return result
		born.append_array(result.born)
		removed.append_array(result.removed)
	var fresh: Array = []
	var fresh_lookup: Dictionary = {}
	for object_id in born:
		if not existing_lookup.has(object_id) and not fresh_lookup.has(object_id):
			fresh_lookup[object_id] = true
			fresh.append(object_id)
	return {"ok":true, "objects":known.size(), "steps":records.size(), "new_objects":fresh, "removed_objects":removed}


static func validate_step(record, known: Dictionary, types: int, fields: int, shared: bool = false, declarations: Dictionary = {}, journal = null) -> Dictionary:
	if not record is Array or record.size() < 2:
		return {"ok":false, "error":"变化步骤不是数组"}
	if not record[0] is int or int(record[0]) < 0 or not record[1] is int:
		return {"ok":false, "error":"变化步骤步头无效"}
	var seen: Dictionary = known if shared else known.duplicate()
	var born: Array = []
	var removed: Array = []
	var frame_born: Dictionary = {}
	for index in range(2, record.size()):
		var entry = record[index]
		if entry is Array and entry.size() >= 2 and int(entry[1]) == 2 and int(entry[0]) > 0:
			frame_born[int(entry[0])] = true
	for index in range(2, record.size()):
		var result: Dictionary = validate_entry(record[index], seen, born, removed, types, fields, declarations, frame_born, journal)
		if not result.ok:
			return result
	if not shared:
		known.clear()
		known.merge(seen, true)
	return {"ok":true, "born":born, "removed":removed}


static func validate_entry(entry, seen: Dictionary, born: Array, removed: Array, types: int, fields: int, declarations: Dictionary = {}, frame_born: Dictionary = {}, journal = null) -> Dictionary:
	if not entry is Array or entry.size() < 2 or not entry[0] is int or not entry[1] is int:
		return {"ok":false, "error":"变化条目不是数组"}
	var object_id: int = int(entry[0])
	var op: int = int(entry[1])
	if op == 3:
		if entry.size() != 3 or not entry[2] is Array:
			return {"ok":false, "error":"子步条目形状无效"}
		var nested: Dictionary = validate_step(entry[2], seen, types, fields, true, declarations, journal)
		if not nested.ok:
			return nested
		born.append_array(nested.born)
		removed.append_array(nested.removed)
		return {"ok":true}
	if op not in [0, 1, 2]:
		return {"ok":false, "error":"变化操作码无效"}
	if object_id <= 0:
		return {"ok":false, "error":"变化对象编号无效"}
	if op == 1:
		if not seen.has(object_id):
			var declared: bool = false
			for item in entry.slice(2):
				if item is Array and item.size() == 3 and item[1] == ["x"]:
					declared = true
			if not declared:
				return {"ok":false, "error":"变化引用未知对象"}
			seen[object_id] = true
			born.append(object_id)
			if journal != null:
				journal.append([object_id, true])
		if entry.size() < 3:
			return {"ok":false, "error":"改条目缺少字段项"}
		for item in entry.slice(2):
			if not _change_item_valid(item, fields):
				return {"ok":false, "error":"改字段项格式无效"}
			if _is_patch_item(item):
				for segment in item[2][1]:
					for element in segment[1] + segment[2]:
						if not _code_refs_exist(element, seen, frame_born):
							return {"ok":false, "error":"补丁引用未知对象: " + JSON.stringify(item)}
				continue
			if not _code_refs_exist(item[1], seen, frame_born) or not _code_refs_exist(item[2], seen, frame_born):
				return {"ok":false, "error":"变化引用未知对象: " + JSON.stringify(item)}
		return {"ok":true}
	if not entry[2] is int or int(entry[2]) <= 0 or (types > 0 and int(entry[2]) > types):
		return {"ok":false, "error":"变化类型号无效: " + JSON.stringify(entry)}
	var first: int = 4 if op == 0 else 3
	if op == 0:
		if entry.size() < 4 or not entry[3] is Array or entry[3].size() != 3:
			return {"ok":false, "error":"删条目缺少原位置"}
		for slot in entry[3]:
			if not slot is int:
				return {"ok":false, "error":"删条目原位置非整数"}
	if entry.size() < first:
		return {"ok":false, "error":"增删条目缺少字段项"}
	for item in entry.slice(first):
		if not _field_item_valid(item, fields, declarations):
			return {"ok":false, "error":"增删字段项格式无效"}
		if item[1] is Array and not declarations.has(int(item[0])):
			if not _code_refs_exist(item[1], seen, frame_born):
				return {"ok":false, "error":"增删字段引用未知对象: " + JSON.stringify(item)}
	if op == 2:
		if seen.has(object_id):
			return {"ok":false, "error":"增条目编号重复: " + JSON.stringify(entry)}
		seen[object_id] = true
		born.append(object_id)
		if journal != null:
			journal.append([object_id, true])
	elif not seen.has(object_id):
		return {"ok":false, "error":"删条目引用未知对象"}
	else:
		seen.erase(object_id)
		frame_born.erase(object_id)
		removed.append(object_id)
		if journal != null:
			journal.append([object_id, false])
	return {"ok":true}


static func _code_refs_exist(code, seen: Dictionary, frame_born: Dictionary, depth: int = 0) -> bool:
	if depth > 64 or not code is Array or code.is_empty():
		return false
	match str(code[0]):
		"r":
			return code.size() == 2 and code[1] is int and (seen.has(int(code[1])) or frame_born.has(int(code[1])))
		"w":
			return code.size() == 2 and code[1] is int and (int(code[1]) == 0 or seen.has(int(code[1])) or frame_born.has(int(code[1])))
		"v", "x":
			return _code_valid(code)
		"l":
			if code.size() != 2 or not code[1] is Array:
				return false
			for element in code[1]:
				if element is Array and element.size() == 2 and element[0] is Array and element[1] is Array:
					if not _code_refs_exist(element[0], seen, frame_born, depth + 1) or not _code_refs_exist(element[1], seen, frame_born, depth + 1):
						return false
				elif not _code_refs_exist(element, seen, frame_born, depth + 1):
					return false
			return true
	return false


static func _is_patch_item(item: Array) -> bool:
	return item.size() == 3 and item[1] is Array and not item[1].is_empty() and str(item[1][0]) == "h"


static func _change_item_valid(item, fields: int) -> bool:
	if not item is Array or item.size() != 3 or not item[0] is int or int(item[0]) <= 0:
		return false
	if fields > 0 and int(item[0]) > fields:
		return false
	if item[1] is Array and item[2] is Array and (_is_patch_item(item) or (not item[2].is_empty() and str(item[2][0]) == "d")):
		return _is_patch_item(item) and item[1].size() == 2 and item[1][1] is String and not item[1][1].is_empty() and item[2].size() == 2 and str(item[2][0]) == "d" and Patch.valid(item[2][1]) and item[2][1].all(func(segment): return (segment[1] + segment[2]).all(func(element): return element is Array and _code_valid(element)))
	return item[1] is Array and _code_valid(item[1]) and item[2] is Array and _code_valid(item[2])


static func _field_item_valid(item, fields: int, declarations: Dictionary = {}) -> bool:
	if not item is Array or item.size() != 2 or not item[0] is int or int(item[0]) <= 0:
		return false
	if fields > 0 and int(item[0]) > fields:
		return false
	if item[1] is Array:
		if declarations.has(int(item[0])):
			return _declaration_shape_valid(item[1])
		return _code_valid(item[1])
	return item[1] is int and int(item[1]) > 0


static func _declaration_shape_valid(item) -> bool:
	return item is Array and item.size() == 3 and (item[0] is int or item[0] is float) and item[1] is String and item[2] is String


static func _code_valid(code: Array, depth: int = 0) -> bool:
	if depth > 64 or code.is_empty():
		return false
	match str(code[0]):
		"v", "r":
			return code.size() == 2 and code[1] is int and int(code[1]) > 0
		"w":
			return code.size() == 2 and code[1] is int and int(code[1]) >= 0
		"x":
			return code.size() == 1
		"l":
			if code.size() != 2 or not code[1] is Array:
				return false
			for element in code[1]:
				if element is Array and element.size() == 2 and element[0] is Array and element[1] is Array:
					if not _code_valid(element[0], depth + 1) or not _code_valid(element[1], depth + 1):
						return false
				elif not _code_valid(element, depth + 1):
					return false
			return true
	return false
