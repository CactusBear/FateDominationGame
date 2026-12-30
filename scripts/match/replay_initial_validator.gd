extends RefCounted

const Schema = preload("res://scripts/match/replay_state_schema.gd")
const Waiting = preload("res://scripts/match/replay_waiting_state.gd")
const FORMAT := "fate-initial/12"
const POSITION_BEFORE_GAME_START := "before_game_start"
const POSITION_WAITING_CHOICE := "waiting_choice"
const POSITIONS := [POSITION_BEFORE_GAME_START, POSITION_WAITING_CHOICE]


static func valid_header(header) -> bool:
	if not header is Dictionary or header.size() != 4: return false
	for name in ["format","rules_version","data_version","match_id"]:
		if not header.get(name) is String or header[name].is_empty(): return false
	return header.format == FORMAT


static func _index(value, count:int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 1 and value <= count and value == int(value)


static func _value_valid(entry) -> bool:
	if not entry is Array or entry.size() != 2 or not entry[0] is String: return false
	match entry[0]:
		"null": return entry[1] == null
		"bool": return entry[1] is bool
		"String","StringName","NodePath": return entry[1] is String
		"int": return entry[1] is String and entry[1].is_valid_int() and str(entry[1].to_int()) == entry[1]
		"float64": return entry[1] is String and entry[1].length() == 16 and entry[1].hex_decode().size() == 8 and entry[1].hex_decode().hex_encode() == entry[1]
	return false


static func _ref_valid(code, values:int, objects:Dictionary) -> bool:
	if not code is Array or code.size() != 2 or not code[0] is String: return false
	if code[0] == "v": return _index(code[1],values)
	return code[0] == "r" and _index(code[1],2147483647) and objects.has(int(code[1]))


static func _code_kind(code:Array, values:Array, ids:Dictionary) -> int:
	if code[0] == "r":
		var name:String = ids[int(code[1])]
		if name == "Array": return TYPE_ARRAY
		if name in ["Dictionary","PlayerData"]: return TYPE_DICTIONARY
		return TYPE_OBJECT
	return {"null":TYPE_NIL,"bool":TYPE_BOOL,"int":TYPE_INT,"float64":TYPE_FLOAT,"String":TYPE_STRING,"StringName":TYPE_STRING_NAME,"NodePath":TYPE_NODE_PATH}[values[int(code[1]) - 1][0]]


static func _matches_type(code:Array, builtin:int, name:String, values:Array, ids:Dictionary) -> bool:
	var actual:int = _code_kind(code,values,ids)
	if builtin == TYPE_NIL: return true
	if actual == TYPE_NIL and builtin == TYPE_OBJECT: return true
	if actual != builtin: return false
	if actual != TYPE_OBJECT or name.is_empty(): return true
	var logical:String = ids[int(code[1])]
	if Schema.TYPES.has(name): return Schema.inherits_type(logical,name)
	return ClassDB.class_exists(name) and ClassDB.is_parent_class(Schema.native_type(logical),name)


static func _count(value) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 and value == int(value)


static func _ref_kind(code, values:int, ids:Dictionary, expected:String) -> bool:
	return _ref_valid(code,values,ids) and code[0] == "r" and ids[int(code[1])] == expected


static func _waiting_valid(waiting, values:int, ids:Dictionary, runtime:Dictionary) -> bool:
	if not waiting is Dictionary or waiting.size() != 2: return false
	if not _ref_kind(waiting.get("choice"),values,ids,"BaseEffect") or not runtime.has(int(waiting.choice[1])): return false
	var run = waiting.get("run")
	if not run is Dictionary or run.size() != 5: return false
	if not _ref_kind(run.get("effect"),values,ids,"BaseEffect") or not runtime.has(int(run.effect[1])): return false
	if not run.get("funcs") is Array or not _count(run.get("index")) or not run.get("applied") is bool: return false
	if run.index >= run.funcs.size(): return false
	if not run.get("choice_frames") is Array or run.choice_frames.is_empty(): return false
	for code in run.funcs:
		if not _ref_kind(code,values,ids,"BaseFunc") or not runtime.has(int(code[1])): return false
	for frame in run.choice_frames:
		if not _frame_valid(frame,values,ids): return false
		if frame.effect != run.effect or not runtime.has(int(frame.function[1])): return false
	if run.choice_frames[0].function != run.funcs[int(run.index)]: return false
	return true


static func _frame_valid(frame, values:int, ids:Dictionary) -> bool:
	if not frame is Dictionary or frame.size() != 5: return false
	if not _ref_kind(frame.get("function"),values,ids,"BaseFunc") or not _ref_kind(frame.get("effect"),values,ids,"BaseEffect"): return false
	if not frame.get("stage") is String or frame.stage != "call" or not frame.get("parameters") is Array: return false
	for code in frame.parameters:
		if not _ref_valid(code,values,ids): return false
	return frame.has("loop") and _loop_valid(frame.loop,values,ids)


static func _loop_valid(loop, values:int, ids:Dictionary) -> bool:
	if not loop is Dictionary or not loop.has_all(["kind","iteration","body_index","limit","last_result","bodies"]): return false
	if not loop.get("kind") is String or not _count(loop.get("iteration")) or not _count(loop.get("body_index")): return false
	if not Waiting.LOOP_OPERATIONS.has(loop.kind) or not _count(loop.limit) or loop.iteration >= loop.limit: return false
	if not _ref_kind(loop.bodies,values,ids,"Array"): return false
	if loop.kind == "foreach" and (not loop.get("item_present") is bool or not loop.has("item")): return false
	if loop.kind == "while":
		if not loop.get("phase") is String or loop.phase not in ["condition","condition_ready","body"]: return false
		if loop.phase != "condition" and not loop.has("condition_result"): return false
	for name in loop:
		if name in ["kind","iteration","body_index"]: continue
		if name not in Waiting.LOOP_FIELDS: return false
		var value = loop[name]
		if value is Array and value.size() == 2 and value[0] is String and value[0] in ["v","r"]:
			if not _ref_valid(value,values,ids): return false
		elif not (value == null or value is bool or value is int or value is float or value is String): return false
	return true


static func _declaration_valid(value) -> bool:
	if not value is Array or value.size() != 3 or not (value[0] is int or value[0] is float) or not is_finite(float(value[0])) or value[0] != int(value[0]) or value[0] < TYPE_NIL or value[0] >= TYPE_MAX or not value[1] is String or not value[2] is String: return false
	if value[0] != TYPE_OBJECT: return value[1].is_empty() and value[2].is_empty()
	if not value[2].is_empty(): return Schema.TYPES.has(value[2]) and value[1] == Schema.native_type(value[2])
	return value[1].is_empty() or ClassDB.class_exists(value[1])


static func _collection_valid(type_name:String, content:Dictionary, values:Array, ids:Dictionary) -> bool:
	if not _matches_type(content.read_only,TYPE_BOOL,"",values,ids): return false
	if type_name == "Array":
		var declaration:Array = content.element_type
		for code in content.items:
			if not _matches_type(code,int(declaration[0]),declaration[2] if not declaration[2].is_empty() else declaration[1],values,ids): return false
		return true
	var keys:Dictionary = {}
	for pair in content.entries:
		var key:Array = [pair[0][0],int(pair[0][1])]
		if keys.has(key): return false
		keys[key] = true
		for i in [0,1]:
			var declaration:Array = content.key_type if i == 0 else content.value_type
			if not _matches_type(pair[i],int(declaration[0]),declaration[2] if not declaration[2].is_empty() else declaration[1],values,ids): return false
	if type_name == "PlayerData":
		var ordered:Dictionary = {}
		var fixed:Dictionary = {}
		for code in content.key_order:
			var key:Array = [code[0],int(code[1])]
			if ordered.has(key): return false
			ordered[key] = true
			var value:Array = values[int(code[1]) - 1] if code[0] == "v" else []
			if value.size() == 2 and value[0] == "String" and value[1] in Schema.PLAYER_FIELDS:
				if not content.has(value[1]) or keys.has(key): return false
				fixed[value[1]] = true
			else:
				if not keys.erase(key): return false
		if not keys.is_empty(): return false
		for name in Schema.PLAYER_FIELDS:
			if content.has(name) != fixed.has(name): return false
	return true


## 对象行已通过结构检查；只在拒绝时生成诊断路径，不改检查顺序。
static func _row_error(bad:Dictionary, row:Array, section:Variant) -> Dictionary:
	var suffix:String = section[0] + "." + section[1] if section is Array else section
	bad.path = "objects[" + str(int(row[0])) + "]." + suffix
	return bad


static func validate(table) -> Dictionary:
	var bad:Dictionary = {"ok":false,"error":"初始表结构、类型或引用无效","path":"$"}
	if not table is Dictionary or table.size() != 7: return bad
	bad.path = "header"
	if not valid_header(table.get("header")):
		var read := "非字典"
		if table.header is Dictionary: read = "format=" + str(table.header.get("format"))
		bad.error = "初始表版本说明缺失或无效（读到 %s，需要四项非空且 format=%s）" % [read, FORMAT]
		return bad
	bad.path = "position"
	if not table.get("position") is String or not POSITIONS.has(table.position): return bad
	for name in ["dictionaries","objects","roots","allocation"]:
		bad.path = name
		if name == "objects":
			if not table.get(name) is Array: return bad
		elif not table.get(name) is Dictionary: return bad
	var dicts:Dictionary = table.dictionaries
	bad.path = "dictionaries"
	if dicts.size() != 4: return bad
	for key in ["types","fields","operations","values"]:
		bad.path = "dictionaries." + key
		if not dicts.get(key) is Array: return bad
	var seen:Dictionary = {}
	for i in dicts.types.size():
		bad.path = "dictionaries.types[" + str(i) + "]"
		var name = dicts.types[i]
		if not name is String or seen.has(name) or not (Schema.TYPES.has(name) or Schema.GLOBAL_FIELDS.has(name) or Schema.is_fact_type(name) or name in ["Array","Dictionary","PlayerData"]): return bad
		seen[name] = true
	seen.clear()
	for i in dicts.operations.size():
		bad.path = "dictionaries.operations[" + str(i) + "]"
		var name = dicts.operations[i]
		if not name is String or seen.has(name) or LoadHelper.registered_script(name) == null: return bad
		seen[name] = true
	seen.clear()
	for i in dicts.values.size():
		bad.path = "dictionaries.values[" + str(i) + "]"
		var entry = dicts.values[i]
		if not _value_valid(entry) or seen.has(entry): return bad
		seen[entry] = true
	seen.clear()
	for i in dicts.fields.size():
		bad.path = "dictionaries.fields[" + str(i) + "]"
		var field = dicts.fields[i]
		if not field is Array or field.size() != 3 or not field[0] is String or not field[1] is String or not field[2] is String or seen.has(field): return bad
		seen[field] = true
		var valid:bool = Schema.known_field(field[0],field[1]) and field[2] == "value"
		if field[0] == "BaseFunc" and field[1] == "operation": valid = field[2] == "operation"
		if field[0] in ["Array","Dictionary","PlayerData"]:
			var kinds:Dictionary = {"read_only":"value"}
			if field[0] == "Array": kinds.merge({"element_type":"declaration","items":"list"})
			else: kinds.merge({"key_type":"declaration","value_type":"declaration","entries":"pairs"})
			if field[0] == "PlayerData":
				kinds["key_order"] = "list"
				for key in Schema.PLAYER_FIELDS: kinds[key] = "value"
			valid = kinds.has(field[1]) and kinds[field[1]] == field[2]
		if not valid: return bad
	var ids:Dictionary = {}
	var max_id:int = 0
	for i in table.objects.size():
		bad.path = "objects.row[" + str(i) + "]"
		var row = table.objects[i]
		if not row is Array or row.size() != 3 or not _index(row[0],2147483647) or ids.has(int(row[0])) or not _index(row[1],dicts.types.size()) or not row[2] is Array: return bad
		ids[int(row[0])] = dicts.types[int(row[1]) - 1]
		max_id = maxi(max_id,int(row[0]))
	bad.path = "execution.runtime_objects"
	var execution = table.get("execution")
	if not execution is Dictionary or execution.size() != 3 or not execution.get("runtime_objects") is Array or not execution.has("waiting") or not execution.get("context_groups") is Array: return bad
	seen.clear()
	var runtime:Dictionary = {}
	for code in execution.runtime_objects:
		if not _ref_valid(code,dicts.values.size(),ids) or code[0] != "r" or seen.has(int(code[1])): return bad
		var type_name:String = ids[int(code[1])]
		if type_name != "BaseFunc" and not Schema.inherits_type(type_name,"BaseObject"): return bad
		seen[int(code[1])] = true
		runtime[int(code[1])] = true
	bad.path = "execution.context_groups"
	var expected:Dictionary = {}
	for id in runtime:
		if ids[id] in ["BaseEffect","BaseFunc"]: expected[id] = true
	for pair in execution.context_groups:
		if not pair is Array or pair.size() != 2 or not _index(pair[0],max_id) or not _index(pair[1],max_id): return bad
		if not expected.erase(int(pair[0])): return bad
	if not expected.is_empty(): return bad
	bad.path = "execution.waiting"
	if table.position == POSITION_BEFORE_GAME_START:
		if execution.waiting != null: return bad
	elif not _waiting_valid(execution.waiting,dicts.values.size(),ids,runtime): return bad
	bad.path = "allocation.next_id"
	if table.allocation.size() != 1 or not _index(table.allocation.get("next_id"),2147483647) or table.allocation.next_id <= max_id: return bad
	var declarations:Dictionary = {}
	var field_types:Dictionary = {}
	for name in dicts.types:
		var kept:Array = []
		for declaration in Schema.declared_fields(name):
			if not Schema.runtime_field(declaration[0],declaration[1]): kept.append(declaration)
		declarations[name] = kept
	for field in dicts.fields:
		if Schema.known_field(field[0],field[1]): field_types[field] = Schema.field_type(field[0],field[1])
	for row in table.objects:
		seen.clear()

		var type_name:String = ids[int(row[0])]
		var required:Array = declarations[type_name]
		var present:Array = []
		var contents:Dictionary = {}
		for field in row[2]:
			if not field is Array or field.size() != 2 or not _index(field[0],dicts.fields.size()) or seen.has(int(field[0])): return _row_error(bad,row,"fields")
			seen[int(field[0])] = true
			var declaration:Array = dicts.fields[int(field[0]) - 1]
			if declaration not in required and not (type_name == "PlayerData" and declaration[0] == type_name and declaration[1] in Schema.PLAYER_FIELDS and declaration[2] == "value"): return _row_error(bad,row,declaration)
			present.append(declaration)
			var kind:String = declaration[2]
			var content = field[1]
			contents[declaration[1]] = content
			match kind:
				"value":
					if not _ref_valid(content,dicts.values.size(),ids): return _row_error(bad,row,declaration)
					if field_types.has(declaration):
						var property:Dictionary = field_types[declaration]
						if property.is_empty() or not _matches_type(content,int(property.type),str(property.get("class_name","")),dicts.values,ids): return _row_error(bad,row,declaration)
					if declaration[0] == "BaseNumber" and declaration[1] == "number" and _code_kind(content,dicts.values,ids) not in [TYPE_INT,TYPE_FLOAT]: return _row_error(bad,row,declaration)
				"operation":
					if not _index(content,dicts.operations.size()): return _row_error(bad,row,declaration)
				"list","pairs":
					if not content is Array: return _row_error(bad,row,declaration)
					for entry in content:
						if kind == "list":
							if not _ref_valid(entry,dicts.values.size(),ids): return _row_error(bad,row,declaration)
						else:
							if not entry is Array or entry.size() != 2 or not _ref_valid(entry[0],dicts.values.size(),ids) or not _ref_valid(entry[1],dicts.values.size(),ids): return _row_error(bad,row,declaration)
				"declaration":
					if not _declaration_valid(content): return _row_error(bad,row,declaration)
		for declaration in required:
			if declaration not in present: return _row_error(bad,row,declaration)
		if type_name in ["Array","Dictionary","PlayerData"] and not _collection_valid(type_name,contents,dicts.values,ids): return _row_error(bad,row,type_name)
	bad.path = "roots"
	if table.roots.size() != Schema.ROOT_TYPES.size(): return bad
	for name in Schema.ROOT_TYPES:
		bad.path = "roots." + name
		if not table.roots.has(name) or not _ref_valid(table.roots[name],dicts.values.size(),ids): return bad
		var reference:Array = table.roots[name]
		if reference[0] != "r" or ids[int(reference[1])] != Schema.ROOT_TYPES[name]: return bad
	return {"ok":true,"error":""}
