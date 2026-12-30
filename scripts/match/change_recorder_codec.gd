extends RefCounted

const Schema = preload("res://scripts/match/replay_state_schema.gd")

var dicts: Dictionary = {"types":[], "fields":[], "operations":[], "values":[]}
var type_ids: Dictionary = {}
var field_ids: Dictionary = {}
var operation_ids: Dictionary = {}
var value_ids: Dictionary = {}
var _taken: Dictionary = {"types":0, "fields":0, "operations":0, "values":0}


func _init(dictionaries: Dictionary = {}) -> void:
	for key in dicts:
		if dictionaries.get(key) is Array:
			dicts[key] = dictionaries[key].duplicate(true)
	_reindex()
	for key in _taken:
		_taken[key] = (dicts[key] as Array).size()


func take_appends() -> Dictionary:
	var result: Dictionary = peek_appends()
	commit_appends()
	return result


func peek_appends() -> Dictionary:
	var result: Dictionary = {}
	for key in _taken:
		var from: int = int(_taken[key])
		var items: Array = dicts[key]
		if items.size() <= from:
			continue
		result[key] = items.slice(from).duplicate(true)
	return result


func commit_appends() -> void:
	for key in _taken:
		_taken[key] = (dicts[key] as Array).size()


func type_name(type_id: int) -> String:
	return str(dicts.types[type_id - 1]) if type_id >= 1 and type_id <= dicts.types.size() else ""


func field_declaration(field_id: int) -> Array:
	return dicts.fields[field_id - 1] if field_id >= 1 and field_id <= dicts.fields.size() else []


func type_id(name: String, append: bool = true) -> int:
	if type_ids.has(name):
		return int(type_ids[name])
	if not append:
		return 0
	dicts.types.append(name)
	type_ids[name] = dicts.types.size()
	return int(type_ids[name])


func field_id(owner: String, name: String, append: bool = true, kind: String = "value") -> int:
	var key: String = owner + "." + name
	if field_ids.has(key):
		return int(field_ids[key])
	var group:bool = owner in ["BaseEffect","BaseFunc"] and name == "context_group" and kind == "value"
	if not append or not (group or Schema.known_field(owner, name) or ([owner, name, kind] in Schema.declared_fields(owner))):
		return 0
	dicts.fields.append([owner, name, kind])
	field_ids[key] = dicts.fields.size()
	return int(field_ids[key])


func operation_id(name: String, append: bool = true) -> int:
	if operation_ids.has(name):
		return int(operation_ids[name])
	if not append:
		return 0
	dicts.operations.append(name)
	operation_ids[name] = dicts.operations.size()
	return int(operation_ids[name])


func value_id(entry: Array, append: bool = true) -> int:
	var key: String = str(entry[0]) + "|" + str(entry[1])
	if value_ids.has(key):
		return int(value_ids[key])
	if not append:
		return 0
	dicts.values.append(entry)
	value_ids[key] = dicts.values.size()
	return int(value_ids[key])


func value_entry(value_id: int) -> Array:
	return dicts.values[value_id - 1] if value_id >= 1 and value_id <= dicts.values.size() else []


func _reindex() -> void:
	type_ids.clear()
	field_ids.clear()
	operation_ids.clear()
	value_ids.clear()
	for i in dicts.types.size():
		type_ids[str(dicts.types[i])] = i + 1
	for i in dicts.fields.size():
		var declaration = dicts.fields[i]
		field_ids[str(declaration[0]) + "." + str(declaration[1])] = i + 1
	for i in dicts.operations.size():
		operation_ids[str(dicts.operations[i])] = i + 1
	for i in dicts.values.size():
		value_ids[str(dicts.values[i][0]) + "|" + str(dicts.values[i][1])] = i + 1
