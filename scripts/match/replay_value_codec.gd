extends RefCounted

## 变化值编码（D7/D8/D9）。只给单个值编号：null、真假、整数、小数、文字、对象号。
## 列表写成元素码的数组，字典写成 {键码: 值码}；列表与字典本身不进值表，改一次不会让值表变长。
## 值表条目：标量原样存；对象号写成 [对象号]（单元素数组），与标量按类型区分。
## 不认识任何规则类；对象怎么编号由调用方传入的回调决定。
const MAX_DEPTH := 64

var table: Array = []
var error: String = ""
var _codes: Dictionary = {}
var _fresh_from: int = 0

## add=false 时只查不加：表里没有的单个值返回 -1（与任何真实值码都不相等，用于写回前后态比对）。
func encode(value, object_id: Callable, add: bool = true, depth: int = 0):
	if depth > MAX_DEPTH:
		error = "变化值嵌套过深"
		return null
	if value is Array:
		var list: Array = []
		for item in value:
			list.append(encode(item, object_id, add, depth + 1))
		return list
	if value is Dictionary:
		var map: Dictionary = {}
		for key in value:
			map[encode(key, object_id, add, depth + 1)] = encode(value[key], object_id, add, depth + 1)
		return map
	if typeof(value) == TYPE_OBJECT:
		if not is_instance_valid(value):
			error = "变化值引用已释放对象"
			return null
		var id: int = int(object_id.call(value))
		if id <= 0:
			if add:
				error = "变化值对象无编号"
			return -1
		return _code(["o", id], [id], add)
	if typeof(value) in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING]:
		return _code([typeof(value), value], value, add)
	error = "变化值类型不支持: " + type_string(typeof(value))
	return null

func decode(code, resolve: Callable, depth: int = 0):
	if depth > MAX_DEPTH:
		error = "值码嵌套过深"
		return null
	if code is int:
		if int(code) < 1 or int(code) > table.size():
			error = "值码越界: " + str(code)
			return null
		var entry = table[int(code) - 1]
		if entry is Array:
			var object = resolve.call(int(entry[0]))
			if object == null:
				error = "值引用未绑定对象: " + str(entry[0])
			return object
		return entry
	if code is Array:
		var list: Array = []
		for item in code:
			list.append(decode(item, resolve, depth + 1))
		return list
	if code is Dictionary:
		var map: Dictionary = {}
		for key in code:
			map[decode(key, resolve, depth + 1)] = decode(code[key], resolve, depth + 1)
		return map
	error = "值码格式无效"
	return null

## 取上次之后新增的值表条目（每条存档记录只带自己新增的那部分）。
func take_fresh() -> Array:
	var fresh: Array = table.slice(_fresh_from)
	_fresh_from = table.size()
	return fresh

## 读档：按顺序追加存档里的值表条目；有一条格式不对整批拒绝。
func load_entries(entries: Array) -> bool:
	for entry in entries:
		if not valid_entry(entry):
			error = "值表条目无效"
			return false
	for entry in entries:
		table.append(entry)
		_codes[["o", int(entry[0])] if entry is Array else [typeof(entry), entry]] = table.size()
	_fresh_from = table.size()
	return true

static func valid_entry(entry) -> bool:
	if entry is Array:
		return entry.size() == 1 and entry[0] is int and int(entry[0]) > 0
	return typeof(entry) in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING]

## 校验值码结构，并把其中引用的对象号收进 refs。table 是当前已知的值表。
static func check(code, table: Array, refs: Dictionary, depth: int = 0) -> bool:
	if depth > MAX_DEPTH:
		return false
	if code is int:
		if int(code) < 1 or int(code) > table.size():
			return false
		var entry = table[int(code) - 1]
		if entry is Array:
			refs[int(entry[0])] = true
		return true
	if code is Array:
		for item in code:
			if not check(item, table, refs, depth + 1):
				return false
		return true
	if code is Dictionary:
		for key in code:
			if not check(key, table, refs, depth + 1) or not check(code[key], table, refs, depth + 1):
				return false
		return true
	return false

func _code(key: Array, entry, add: bool) -> int:
	if _codes.has(key):
		return int(_codes[key])
	if not add:
		return -1
	table.append(entry)
	_codes[key] = table.size()
	return table.size()
