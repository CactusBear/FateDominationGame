extends RefCounted

## 变化值编码解码器：把 ["r",号]、["w",号]、["v",值号]、["l",[…]]、["x"] 还原成运行值。
## 只做"编码 → 值"这一件事：不绑定对象、不认识计划、不写任何运行对象。
## 引用号怎么变成对象由调用方在 resolve 时传入的 bindings（{编号: 对象或容器}）决定，
## 因此写回器（已有对象表）与出生条目工厂（同一笔里先建后填）共用同一份规则。

const Recorder = preload("res://scripts/match/change_recorder.gd")
const DeletedSlot = preload("res://scripts/match/replay_deleted_slot.gd")

## 本档值表（计划 dictionaries.values）。空表时任何 ["v",号] 都按"未登记"报错。
var values: Array = []
## 最近一次失败原因；空串表示没有失败。调用方在 resolve 之后检查。
var error: String = ""


func _init(value_table: Array = []) -> void:
	values = value_table


## 返回解码值；失败时返回 null 并设置 error（调用方需用 error 区分真 null 与失败）。
func resolve(code, bindings: Dictionary):
	if not code is Array or code.is_empty():
		return null
	match str(code[0]):
		"x":
			return Recorder.MISSING
		"v":
			var entry: Array = _value_entry(int(code[1]))
			if entry.is_empty():
				error = "写回值号未登记: " + str(code[1])
				return null
			return _decode_scalar(entry)
		"r":
			if not bindings.has(int(code[1])):
				error = "写回对象引用未绑定: " + str(code[1])
				return null
			if bindings[int(code[1])] is DeletedSlot:
				error = "写回引用已删除对象: " + str(code[1])
				return null
			return bindings[int(code[1])]
		"w":
			# 0 表示录制时所指对象已释放：还原成一个取不到对象的弱引用。
			if int(code[1]) == 0:
				return WeakRef.new()
			if not bindings.has(int(code[1])):
				error = "写回弱引用未绑定: " + str(code[1])
				return null
			if bindings[int(code[1])] is DeletedSlot:
				error = "写回引用已删除对象: " + str(code[1])
				return null
			return weakref(bindings[int(code[1])])
		"l":
			return _decode_content(code[1], bindings)
	error = "写回值编码未知: " + str(code[0])
	return null


func _value_entry(value_id: int) -> Array:
	if values.is_empty():
		return []
	return values[value_id - 1] if value_id >= 1 and value_id <= values.size() else []


func _decode_content(items, bindings: Dictionary):
	if not items is Array:
		error = "写回容器内容编码无效"
		return null
	var array: Array = []
	var pairs: Array = []
	var dictionary: bool = false
	for element in items:
		if element is Array and element.size() == 2 and element[0] is Array and element[1] is Array:
			dictionary = true
			pairs.append([resolve(element[0], bindings), resolve(element[1], bindings)])
		else:
			array.append(resolve(element, bindings))
		if not error.is_empty():
			return null
	if dictionary:
		var result: Dictionary = {}
		for pair in pairs:
			result[pair[0]] = pair[1]
		return result
	return array


func _decode_scalar(entry: Array):
	match str(entry[0]):
		"null":
			return null
		"bool":
			return bool(entry[1])
		"int":
			return int(str(entry[1]).to_int())
		"float64":
			return PackedByteArray(str(entry[1]).hex_decode()).to_float64_array()[0]
		"String":
			return str(entry[1])
		"StringName":
			return StringName(str(entry[1]))
		"NodePath":
			return NodePath(str(entry[1]))
	return entry[1]
