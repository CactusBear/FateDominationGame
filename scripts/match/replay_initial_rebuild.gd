extends RefCounted

const Schema = preload("res://scripts/match/replay_state_schema.gd")
const Lifetime = preload("res://scripts/match/replay_restore_lifetime.gd")
const Types = preload("res://scripts/match/replay_restore_types.gd")
const Result = preload("res://scripts/match/replay_rebuild_result.gd")
const DictionaryOrder = preload("res://scripts/match/replay_dictionary_order.gd")
var _objects:Dictionary = {}
var _globals:Dictionary = {}
var _rows:Dictionary = {}
var _values:Array = []
var _current = null
var error:String = ""

# PREDELETE内self已不可用，只能做静态清理与字段失效，不调用实例方法。
func _notification(what:int) -> void:
	if what == NOTIFICATION_PREDELETE:
		Types.release_graph(_objects,_globals)
		if _current != null and not _current.handed_over:
			Types.release_graph(_current.objects,_current.globals)
			_current.ok = false
			_current.error = "准备结果已失效"
		_current = null

func prepare(table, rules_version:String, data_version:String):
	discard()
	error = ""
	var checked:Dictionary = Lifetime.check_table(table)
	if not checked.ok:
		var rejected:Dictionary = _failed(checked.error)
		rejected.merge(checked)
		return rejected
	if rules_version.is_empty() or table.header.rules_version != rules_version:
		return _failed("恢复规则或数据版本不一致","header.rules_version")
	if data_version.is_empty() or table.header.data_version != data_version:
		return _failed("恢复规则或数据版本不一致","header.data_version")
	for value in table.dictionaries.values: _values.append(_scalar(value))
	for row in table.objects:
		var id:int = int(row[0])
		var kind:String = table.dictionaries.types[int(row[1]) - 1]
		var fields:Dictionary = {}
		for field in row[2]: fields[table.dictionaries.fields[int(field[0]) - 1][1]] = field[1]
		_rows[id] = {"type":kind,"fields":fields,"wire":row[2]}
		if Schema.GLOBAL_FIELDS.has(kind): _globals[id] = {"type":kind,"fields":{}}
	# 单例不能被偷偷连接到当前局；保留待安装字段，不伪造一个Node替身。
	for id in _rows:
		var row:Dictionary = _rows[id]
		for field in row.wire:
			var definition:Array = table.dictionaries.fields[int(field[0]) - 1]
			var references:Array = []
			match definition[2]:
				"value": references.append(field[1])
				"list": references = field[1]
				"pairs":
					for pair in field[1]: references.append_array(pair)
			for code in references:
				if code[0] == "r" and _globals.has(int(code[1])):
					return _failed("尚未支持待安装单例的入引用: objects[" + str(id) + "]." + definition[1],"objects[" + str(id) + "]." + definition[0] + "." + definition[1],[id])
		if row.type == "BaseFunc" and (_decode(row.fields._self_var_index) != -1 or _decode(row.fields._method_name) != ""):
			return _failed("操作缺少可恢复注册定义: objects[" + str(id) + "]","objects[" + str(id) + "].BaseFunc",[id])
	var ordered:Dictionary = _dictionary_order()
	if not ordered.ok:
		var rejected:Dictionary = _failed(ordered.error)
		rejected.merge(ordered)
		return rejected
	for id in _rows:
		if _globals.has(id): continue
		var row:Dictionary = _rows[id]
		var fields:Dictionary = row.fields
		var value
		match row.type:
			"Array":
				var declaration:Array = fields.element_type
				value = Array([],int(declaration[0]),StringName(declaration[1]),_script(declaration[2]))
			"Dictionary","PlayerData":
				var key:Array = fields.key_type
				var item:Array = fields.value_type
				value = Dictionary({},int(key[0]),StringName(key[1]),_script(key[2]),int(item[0]),StringName(item[1]),_script(item[2]))
			_:
				var operation:String = table.dictionaries.operations[int(fields.operation) - 1] if row.type == "BaseFunc" else ""
				value = Types.create(row.type,operation)
		if value == null: return _failed("对象构造失败: objects[" + str(id) + "]","objects[" + str(id) + "]",[id])
		_objects[id] = value
	# 先分配全部身份，后连接引用；不按内容合并，不复制引用目标。
	for id in _objects:
		var row:Dictionary = _rows[id]
		var value = _objects[id]
		if value is Array:
			for code in row.fields.items: value.append(_decode(code))
		elif value is Object:
			for field in row.wire:
				var definition:Array = table.dictionaries.fields[int(field[0]) - 1]
				if definition[2] == "operation": continue
				if not Types.write(value,definition[0],definition[1],_decode(field[1])):
					return _failed("字段回填失败: objects[" + str(id) + "]." + definition[1],"objects[" + str(id) + "]." + definition[0] + "." + definition[1],[id])
	for id in ordered.order:
		var value:Dictionary = _objects[id]
		var pairs:Array = _pairs(_rows[id])
		for pair in pairs: value[_decode(pair[0])] = _decode(pair[1])
		if value.size() != pairs.size(): return _failed("字典键恢复后重复: objects[" + str(id) + "]","objects[" + str(id) + "]." + _rows[id].type,[id])
	for id in _globals:
		for field in _rows[id].wire:
			var definition:Array = table.dictionaries.fields[int(field[0]) - 1]
			_globals[id].fields[definition[1]] = _decode(field[1])
	# 全部写入成功后才恢复容器只读标志，失败准备阶段仍可断环清理。
	for id in _objects:
		var value = _objects[id]
		if (value is Array or value is Dictionary) and _decode(_rows[id].fields.read_only): value.make_read_only()
	# 图随结果一起交出；重建器此后不再持有这两份映射。
	var result = Result.new(_objects,_globals,table.header.duplicate(true),table.roots.duplicate(true),table.position,table.allocation.duplicate(true),table.execution.duplicate(true),_values)
	_current = result
	_objects = {}
	_globals = {}
	_rows.clear()
	_values = []
	return result

# 容器作为键时，hash依赖其内容；先填完键可达的字典，再插入使用它的字典。排序本体见 replay_dictionary_order.gd。
func _dictionary_order() -> Dictionary:
	var nodes:Dictionary = {}
	for id in _rows: nodes[id] = _rows[id].type in ["Dictionary","PlayerData"]
	return DictionaryOrder.order(nodes,_container_edges)

# 路径指向原表字段；PlayerData的固定字段与动态键不混作entries位置。
func _container_edges(id:int, keys_only:bool = false) -> Array:
	var row:Dictionary = _rows[id]
	var edges:Array = []
	var path:String = "objects[" + str(id) + "]." + row.type + "."
	if row.type == "Array":
		for i in row.fields.items.size():
			var code:Array = row.fields.items[i]
			if code[0] == "r": edges.append([int(code[1]),path + "items[" + str(i) + "]"])
	elif row.type in ["Dictionary","PlayerData"]:
		for i in row.fields.entries.size():
			for j in ([0] if keys_only else [0,1]):
				var code:Array = row.fields.entries[i][j]
				if code[0] == "r": edges.append([int(code[1]),path + "entries[" + str(i) + "][" + str(j) + "]"])
		if row.type == "PlayerData" and not keys_only:
			for name in Schema.PLAYER_FIELDS:
				if row.fields.has(name) and row.fields[name][0] == "r": edges.append([int(row.fields[name][1]),path + name])
	return edges

func _pairs(row:Dictionary) -> Array:
	if row.type != "PlayerData": return row.fields.entries
	var fields:Dictionary = row.fields
	var dynamic:Dictionary = {}
	for pair in fields.entries: dynamic[pair[0]] = pair[1]
	var pairs:Array = []
	for code in fields.key_order:
		var key = _values[int(code[1]) - 1] if code[0] == "v" else null
		var content:Array = fields[key] if key is String and key in Schema.PLAYER_FIELDS else dynamic[code]
		pairs.append([code,content])
	return pairs

func _failed(message:String, path:String = "", object_ids:Array = []) -> Dictionary:
	discard()
	error = message
	var result:Dictionary = {"ok":false,"error":error,"objects":{},"globals":{}}
	if not path.is_empty(): result.path = path
	# 出错对象编号显式交出，调用方据此翻译归属；不让调用方去解析 path 字符串。
	if not object_ids.is_empty(): result.object_ids = object_ids
	return result

func discard() -> void:
	_release_current()
	Types.release_graph(_objects,_globals)
	# 旧回执只保留已清空的旧映射，不能在下次prepare被重新填入。
	_objects = {}
	_globals = {}
	_rows.clear()
	_values.clear()

# 未交出的当前结果失效并释放；已交出的归调用方，重建器只丢掉引用。
func _release_current() -> void:
	if _current == null: return
	_current.invalidate()
	_current = null

func _decode(code:Array):
	return _objects[int(code[1])] if code[0] == "r" else _values[int(code[1]) - 1]

static func _script(name:String):
	return null if name.is_empty() else Schema.TYPES[name][0]

static func _scalar(value:Array):
	match value[0]:
		"int": return value[1].to_int()
		"float64": return value[1].hex_decode().to_float64_array()[0]
		"StringName": return StringName(value[1])
		"NodePath": return NodePath(value[1])
	return value[1]
