extends RefCounted

## 出生条目工厂：把一个根步里所有「增」条目造成活对象（容器与规则对象），先造壳、再填字段、最后交回调收尾。
## 只做「条目 → 对象」这一件事：不碰已有编号表（只读）、不碰全局单例、不发来源、不登记任何池——
## 发来源、登记总表/效果池这些「放哪、怎么放」全由调用方在 finish 回调里决定（不写死规则）。
## 失败时释放本批已造的壳并返回空 born，调用方整局丢弃（D74.1）；工厂自己不撤回外部任何东西。
##
## 输入的 entries 是 ReplayChangePlan 展开的 add 条目：{kind_of_entry:"add", object, type, type_name, fields:[[字段号,值编码],…]}。
## 字段声明、标量值表都来自本档字典 dictionaries（types/fields/operations/values），与写回器同源。

const Types = preload("res://scripts/match/replay_restore_types.gd")
const Schema = preload("res://scripts/match/replay_state_schema.gd")
const Decoder = preload("res://scripts/match/replay_value_decoder.gd")
const DictionaryOrder = preload("res://scripts/match/replay_dictionary_order.gd")


## existing：已有编号表（只读，用于解码「引用旧对象」的 ["r",号]）。
## finish：Callable(born:Dictionary, groups:Dictionary)->String，整批造完、填完后只调一次；返回空串＝成功，非空串＝失败原因。
##         调用方在这里发来源、登记总表/效果池等。传空 Callable 表示不需要收尾。
## 返回 {ok, error, born, order}：born={编号:对象或容器}，order=出生顺序（编号数组）。
static func build(entries: Array, dictionaries: Dictionary, existing: Dictionary, finish: Callable = Callable()) -> Dictionary:
	var rows: Dictionary = {}
	var order: Array = []
	for entry in entries:
		if not entry is Dictionary or str(entry.get("kind_of_entry", "")) != "add":
			return _failed("出生条目形状无效", {})
		var id: int = int(entry.get("object", 0))
		if id <= 0 or rows.has(id) or existing.has(id):
			return _failed("出生编号无效或重复: " + str(id), {})
		rows[id] = entry
		order.append(id)
	var born: Dictionary = {}
	# 第一遍：只造壳，不填任何字段；同一步里更晚出生的东西因此都查得到。
	for id in order:
		var made: Dictionary = _make(rows[id], dictionaries)
		if not made.ok:
			return _failed("%s: objects[%d] %s" % [made.error, id, str(rows[id].get("type_name", ""))], born)
		born[id] = made.value
	var decoder = Decoder.new((dictionaries.get("values", []) as Array))
	var bindings: Dictionary = existing.duplicate()
	bindings.merge(born, true)
	# 容器键依赖：容器当字典键时 hash 依赖内容，先填键可达的字典。
	var parsed: Dictionary = {}
	var groups:Dictionary = {}
	for id in order:
		var fields: Dictionary = _fields(rows[id], dictionaries)
		if not fields.ok:
			return _failed("%s: objects[%d]" % [fields.error, id], born)
		parsed[id] = fields.fields
		var group:int = _context_group(born[id],rows[id].type_name,fields.fields,decoder)
		if group < 0: return _failed("出生上下文组无效: objects[%d]" % id, born)
		if group > 0: groups[id] = group
	var nodes: Dictionary = {}
	for id in order:
		nodes[id] = rows[id].get("type_name", "") in ["Dictionary", "PlayerData"]
	var sorted: Dictionary = DictionaryOrder.order(nodes, func(node: int, keys_only: bool) -> Array: return _edges(node, keys_only, rows, parsed, existing))
	if not sorted.ok:
		return _failed(str(sorted.error), born)
	# 第二遍：填字段。数组与规则对象先填，字典按键依赖序后填。
	for id in order:
		var made = born[id]
		var type_name: String = str(rows[id].get("type_name", ""))
		if made is Dictionary:
			continue
		var filled: String = _fill(made, type_name, parsed[id], decoder, bindings)
		if not filled.is_empty():
			return _failed("%s: objects[%d]" % [filled, id], born)
	for id in sorted.order:
		var filled: String = _fill(born[id], str(rows[id].get("type_name", "")), parsed[id], decoder, bindings)
		if not filled.is_empty():
			return _failed("%s: objects[%d]" % [filled, id], born)
	# 全部写入成功后才恢复容器只读标志（与初始表重建同口径：失败时仍可断环清理）。
	# 记录侧等于默认值就不写 read_only，所以缺这个字段取 Schema 的默认；有就必须解出布尔。
	for id in order:
		var made = born[id]
		if not (made is Array or made is Dictionary):
			continue
		var locked = Schema.container_default(str(rows[id].get("type_name", "")), "read_only")
		if parsed[id].has("read_only"):
			locked = decoder.resolve(parsed[id].read_only, bindings)
			if not decoder.error.is_empty() or not locked is bool:
				return _failed("容器只读标志不是布尔: objects[%d]" % id, born)
		if locked == true:
			made.make_read_only()
	if finish.is_valid():
		var reason:String = str(finish.call(born,groups))
		if not reason.is_empty():
			return _failed("出生收尾失败: " + reason, born)
	return {"ok": true, "error": "", "born": born, "order": order}


# 分组是不可写的出生元数据。只解标量号，禁止沿对象引用取来源。
static func _context_group(value, type_name:String, fields:Dictionary, decoder) -> int:
	if not (value is BaseEffect or value is BaseFunc):
		return -1 if fields.has("context_group") else 0
	if fields.get("__owner__context_group") != type_name or fields.get("__kind__context_group") != "value": return -1
	var code = fields.get("context_group")
	if not code is Array or code.size() != 2 or code[0] != "v" or not code[1] is int or code[1] <= 0: return -1
	var group = decoder.resolve(code,{})
	if not decoder.error.is_empty() or not group is int or group < 1 or group > 2147483647: return -1
	return group


## 造壳：容器按声明造带类型空容器；规则对象走 Types.create（只分配，不执行规则）。
## 返回 {ok, value, error}：失败原因原样带出，不用 null 吞掉（字段错、声明缺、类型未登记各有各的文案）。
static func _make(entry: Dictionary, dictionaries: Dictionary) -> Dictionary:
	var type_name: String = str(entry.get("type_name", ""))
	var fields: Dictionary = _fields(entry, dictionaries)
	if not fields.ok:
		return {"ok": false, "value": null, "error": fields.error}
	var f: Dictionary = fields.fields
	if type_name == "Array":
		var declaration = _declared(f, "element_type", type_name)
		if not declaration is Array or declaration.size() != 3:
			return {"ok": false, "value": null, "error": "数组缺少类型声明"}
		return {"ok": true, "value": Array([], int(declaration[0]), StringName(declaration[1]), _script(str(declaration[2]))), "error": ""}
	if type_name == "Dictionary" or type_name == "PlayerData":
		var key = _declared(f, "key_type", type_name)
		var item = _declared(f, "value_type", type_name)
		if not key is Array or not item is Array or key.size() != 3 or item.size() != 3:
			return {"ok": false, "value": null, "error": "字典缺少键值类型声明"}
		return {"ok": true, "value": Dictionary({}, int(key[0]), StringName(key[1]), _script(str(key[2])), int(item[0]), StringName(item[1]), _script(str(item[2]))), "error": ""}
	if not Schema.TYPES.has(type_name):
		return {"ok": false, "value": null, "error": "出生类型未登记"}
	var operation: String = ""
	if type_name == "BaseFunc":
		var operations: Array = dictionaries.get("operations", [])
		var code = f.get("operation")
		var index: int = int(code) - 1 if code is int else -1
		if index < 0 or index >= operations.size():
			return {"ok": false, "value": null, "error": "操作名编号无效"}
		operation = str(operations[index])
	var made = Types.create(type_name, operation)
	if made == null:
		return {"ok": false, "value": null, "error": "出生对象构造失败" + (("（操作未注册: " + operation + "）") if not operation.is_empty() else "")}
	return {"ok": true, "value": made, "error": ""}


## 把条目的 [字段号, 值编码] 列表按字段声明翻成 {字段名: 值编码}；operation 字段的「值」是操作名编号（原样保留）。
## 声明不存在、重复字段、字段不属于该类型，都拒绝，不静默跳过。
static func _fields(entry: Dictionary, dictionaries: Dictionary) -> Dictionary:
	var declared: Array = dictionaries.get("fields", [])
	var result: Dictionary = {}
	for item in entry.get("fields", []):
		if not item is Array or item.size() != 2 or not item[0] is int:
			return {"ok": false, "error": "出生字段项形状无效", "fields": {}}
		var index: int = int(item[0]) - 1
		if index < 0 or index >= declared.size():
			return {"ok": false, "error": "出生字段号未声明: " + str(item[0]), "fields": {}}
		var declaration: Array = declared[index]
		var name: String = str(declaration[1])
		if result.has(name):
			return {"ok": false, "error": "出生字段重复: " + name, "fields": {}}
		result[name] = item[1]
		# 保留字段所属类型与种类，填写时按类型写、按种类取舍。
		result["__owner__" + name] = str(declaration[0])
		result["__kind__" + name] = str(declaration[2])
	return {"ok": true, "error": "", "fields": result}


## 填字段。容器按 items/entries 填；规则对象逐字段走 Types.write（operation 字段在造壳时已用掉，不再写）。
static func _fill(made, type_name: String, fields: Dictionary, decoder, bindings: Dictionary) -> String:
	decoder.error = ""
	if made is Array:
		if not fields.has("items"):
			return "数组缺少 items"
		var content = decoder.resolve(fields.items, bindings)
		if not decoder.error.is_empty() or not content is Array:
			return "数组内容解码失败 " + decoder.error
		made.append_array(content)
		return ""
	if made is Dictionary:
		if not fields.has("entries"):
			return "字典缺少 entries"
		var pairs = decoder.resolve(fields.entries, bindings)
		if not decoder.error.is_empty() or not (pairs is Dictionary or (pairs is Array and pairs.is_empty())):
			return "字典内容解码失败 " + decoder.error
		var keys: Array = []
		if pairs is Dictionary:
			for key in pairs:
				made[key] = pairs[key]
				keys.append(key)
		return ""
	for name in fields:
		if name.begins_with("__owner__") or name.begins_with("__kind__"):
			continue
		var kind: String = str(fields.get("__kind__" + name, "value"))
		if name == "context_group" or kind == "operation" or kind == "declaration" and not made is Object:
			continue
		var value = decoder.resolve(fields[name], bindings)
		if not decoder.error.is_empty():
			return "字段解码失败 %s: %s" % [name, decoder.error]
		if not Types.write(made, str(fields.get("__owner__" + name, type_name)), name, value):
			return "字段回填失败: " + name
	return ""


## 字典键依赖的边：只看容器里出现的 ["r",号]；号指向本批出生的容器才有意义，指向旧对象的边不参与排序。
static func _edges(node: int, keys_only: bool, rows: Dictionary, parsed: Dictionary, existing: Dictionary) -> Array:
	var edges: Array = []
	var type_name: String = str(rows[node].get("type_name", ""))
	var fields: Dictionary = parsed[node]
	var path: String = "objects[%d].%s." % [node, type_name]
	if type_name == "Array" and fields.has("items") and fields.items is Array and fields.items.size() == 2 and fields.items[0] == "l":
		var items: Array = fields.items[1]
		for i in items.size():
			var code = items[i]
			if code is Array and code.size() == 2 and code[0] == "r" and rows.has(int(code[1])):
				edges.append([int(code[1]), path + "items[" + str(i) + "]"])
	elif type_name in ["Dictionary", "PlayerData"] and fields.has("entries") and fields.entries is Array and fields.entries.size() == 2 and fields.entries[0] == "l":
		var pairs: Array = fields.entries[1]
		for i in pairs.size():
			for j in ([0] if keys_only else [0, 1]):
				var code = pairs[i][j]
				if code is Array and code.size() == 2 and code[0] == "r" and rows.has(int(code[1])):
					edges.append([int(code[1]), path + "entries[" + str(i) + "][" + str(j) + "]"])
	return edges


## 取容器的声明字段：条目里写了就用写的（形状由调用方校验），没写就取 Schema 的默认值。
static func _declared(fields: Dictionary, name: String, type_name: String):
	return fields[name] if fields.has(name) else Schema.container_default(type_name, name)


static func _script(name: String):
	return null if name.is_empty() or not Schema.TYPES.has(name) else Schema.TYPES[name][0]


## 失败：释放已造的壳（断开容器/对象互引），不留半成品；born 返回空。
static func _failed(message: String, built: Dictionary) -> Dictionary:
	if not built.is_empty():
		Types.release_graph(built, {})
	return {"ok": false, "error": message, "born": {}, "order": []}
