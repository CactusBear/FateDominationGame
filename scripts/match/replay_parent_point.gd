extends RefCounted

const Waiting = preload("res://scripts/match/replay_waiting_state.gd")

class Encoder:
	var number:Callable
	var locals:Array = []
	var values:Array = []
	var active_slots:Dictionary = {}
	var failed := false

	func encode_value(value, _field:String = "") -> Array:
		var container := value is Array or value is Dictionary
		if container or value is Object:
			var id:int = number.call(value)
			if id > 0: return ["r",id]
			if not container:
				failed = true
				return []
			for index in locals.size():
				if is_same(locals[index][0], value):
					var existing:int = locals[index][1]
					if active_slots.has(existing): failed = true
					return ["v",existing]
			var slot := values.size()+1
			locals.append([value,slot])
			var entries:Array = []
			values.append(["array" if value is Array else "dict",entries])
			active_slots[slot] = true
			for item in value:
				if value is Array: entries.append(encode_value(item))
				elif item is Array or item is Dictionary: failed = true
				else: entries.append([encode_value(item),encode_value(value[item])])
			active_slots.erase(slot)
			return ["v",slot]
		if not _literal(value): failed = true
		values.append(["literal",value])
		return ["v",values.size()]

	static func _literal(value) -> bool:
		return value == null or value is bool or value is int or value is float or value is String or value is StringName

static func encode(state:Dictionary, mode:String, number:Callable) -> Dictionary:
	if not Waiting.validate_single_parent(state, mode).ok: return {}
	var encoder := Encoder.new()
	encoder.number = number
	var wire := Waiting.encode(state, encoder.encode_value)
	return {"mode":mode,"state":wire,"values":encoder.values} if not encoder.failed else {}

static func _encode_value(code, count:int, bindings:Dictionary) -> bool:
	if not code is Array or code.size() != 2 or not code[1] is int or code[1] < 1: return false
	return (code[0] == "r" and bindings.has(code[1])) or (code[0] == "v" and code[1] <= count)

static func _acyclic(rows:Array, bindings:Dictionary) -> bool:
	var outgoing:Array = []
	var indegree:Array[int] = []
	indegree.resize(rows.size())
	indegree.fill(0)
	for row in rows:
		var edges:Array[int] = []
		outgoing.append(edges)
		if row[0] == "literal": continue
		for entry in row[1]:
			if row[0] == "dict" and (not entry is Array or entry.size() != 2): return false
			var codes:Array = entry if row[0] == "dict" else [entry]
			for code in codes:
				if not _encode_value(code, rows.size(), bindings): return false
				if code[0] != "v": continue
				var target:int = code[1] - 1
				edges.append(target)
				indegree[target] += 1
	var ready:Array[int] = []
	for i in rows.size():
		if indegree[i] == 0: ready.append(i)
	var visited := 0
	while not ready.is_empty():
		var current:int = ready.pop_back()
		visited += 1
		for target in outgoing[current]:
			indegree[target] -= 1
			if indegree[target] == 0: ready.append(target)
	return visited == rows.size()

static func decode(point, bindings:Dictionary) -> Dictionary:
	if not point is Dictionary or point.size() != 3 or not point.has_all(["mode","state","values"]): return {}
	if point.mode not in ["after_function","in_function"] or not point.values is Array: return {}
	var values:Array = []
	for row in point.values:
		if not row is Array or row.size() != 2: return {}
		match row[0]:
			"literal":
				if not Encoder._literal(row[1]): return {}
				values.append(row[1])
			"array", "dict":
				if not row[1] is Array: return {}
				values.append([] if row[0] == "array" else {})
			_: return {}
	if not _acyclic(point.values, bindings): return {}
	var resolve := func(code):
		return bindings.get(int(code[1])) if code[0] == "r" else values[int(code[1])-1]
	for i in values.size():
		var row:Array = point.values[i]
		if row[0] == "literal": continue
		for entry in row[1]:
			if row[0] == "array":
				if not _encode_value(entry, values.size(), bindings): return {}
				values[i].append(resolve.call(entry))
			else:
				if not entry is Array or entry.size() != 2: return {}
				for code in entry:
					if not _encode_value(code, values.size(), bindings): return {}
				var key = resolve.call(entry[0])
				if key is Array or key is Dictionary or values[i].has(key): return {}
				values[i][key] = resolve.call(entry[1])
	var result := Waiting.decode(point.state, resolve, values.size(), point.mode)
	return result.state if result.ok else {}
