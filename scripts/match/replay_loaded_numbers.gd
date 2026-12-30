extends RefCounted

## 读档后的号源：把「编号→活对象」的表倒过来，供续录的记录器认人。
## 记录器只问号源三件事（number_for / next_id / allocate_number），录制时号源是 InitialCapture；
## 读档时没有它，本类提供同口径替身：对象按实例身份、数组/字典按集合身份（FateCollectionIdentity，与录制号源同一套）。
## 只认读档时已有的对象；之后新分配的对象/容器按调用方要求（allocate=true）顺着 next_id 往后编，不撞旧号。
## 不写日志、不读文件、不知道读档结果的类型：调用方把三个普通值传进来。

var error: String = ""
var _next_id: int = 1
var context_ids:Dictionary = {}
var _identity: Object
var _objects: Dictionary = {}  # instance_id -> [WeakRef, 编号]
var _groups: Dictionary = {}   # 集合身份键 -> [[容器, 编号], ...]


## bindings：编号→活对象/容器/宿主单例（ChangeApply.binding_table 的产出，写回与续录用同一张表）；
## next_id：读档结果记下的下一个可用号，必须大于所有已登记的号。
func _init(bindings: Dictionary, next_id: int) -> void:
	if not ClassDB.class_exists("FateCollectionIdentity"):
		error = "读档号源缺少集合身份扩展"
		return
	_identity = ClassDB.instantiate("FateCollectionIdentity")
	if _identity == null or not _identity.has_method("candidate_key"):
		error = "读档号源集合身份 ABI 不完整"
		return
	_next_id = next_id
	for id in bindings:
		if not _adopt(int(id), bindings[id]):
			return
	if not error.is_empty():
		return
	for id in _all_ids():
		if id >= _next_id:
			error = "读档号源的下一个号 %d 不大于已登记的号 %d" % [_next_id, id]
			return


func number_for(value, allocate: bool = false) -> int:
	if _identity == null or not error.is_empty():
		return 0
	if value is Object:
		var key: int = value.get_instance_id()
		if _objects.has(key) and is_same(_objects[key][0].get_ref(), value):
			return int(_objects[key][1])
		if not allocate:
			return 0
		var id: int = _next_id
		_next_id += 1
		_objects[key] = [weakref(value), id]
		return id
	if not (value is Array or value is Dictionary):
		return 0
	var group_key: int = int(_identity.call("candidate_key", value))
	if group_key == 0:
		error = "读档号源集合身份返回无效句柄"
		return 0
	var bucket: Array = _groups.get(group_key, [])
	for item in bucket:
		if is_same(item[0], value):
			return int(item[1])
	if not allocate:
		return 0
	var new_id: int = _next_id
	_next_id += 1
	bucket.append([value, new_id])
	_groups[group_key] = bucket
	return new_id


## 编号→还活着的对象/容器（含已删但对象仍活着的）；撤回用它建写回器的编号表。
func live_bindings() -> Dictionary:
	var result: Dictionary = {}
	if _identity == null or not error.is_empty():
		return result
	for key in _objects:
		var target = _objects[key][0].get_ref()
		if target != null:
			result[int(_objects[key][1])] = target
	for group_key in _groups:
		for item in _groups[group_key]:
			result[int(item[1])] = item[0]
	return result


## 撤回重造出新实例后，将原有编号 id 重���绑定到新对象/容器上，保证后续继续使用与录制不裂号。
func rebind(id: int, value) -> bool:
	if _identity == null or not error.is_empty() or id <= 0 or id >= _next_id or value == null:
		return false
	if value is Object:
		for key in _objects.keys():
			if int(_objects[key][1]) == id:
				_objects.erase(key)
		_objects[value.get_instance_id()] = [weakref(value), id]
		return true
	if value is Array or value is Dictionary:
		for group_key in _groups.keys():
			var old_bucket: Array = _groups[group_key]
			for index in range(old_bucket.size() - 1, -1, -1):
				if int(old_bucket[index][1]) == id:
					old_bucket.remove_at(index)
			if old_bucket.is_empty():
				_groups.erase(group_key)
		var group_key: int = int(_identity.call("candidate_key", value))
		if group_key == 0:
			return false
		var bucket: Array = _groups.get(group_key, [])
		bucket.append([value, id])
		_groups[group_key] = bucket
		return true
	return false


func next_id() -> int:
	return _next_id


## 给「不是对象」的条目（事实）申请新号：只推进、不登记身份。
func allocate_number() -> int:
	if _identity == null or not error.is_empty():
		return 0
	var id: int = _next_id
	_next_id += 1
	return id


func _adopt(id: int, value) -> bool:
	if id <= 0:
		error = "读档号源收到非正编号 %d" % id
		return false
	if value is Object:
		var key: int = value.get_instance_id()
		if _objects.has(key) and is_same(_objects[key][0].get_ref(), value):
			if int(_objects[key][1]) != id:
				error = "读档号源：同一对象有两个编号 %d/%d" % [int(_objects[key][1]), id]
				return false
			return true
		_objects[key] = [weakref(value), id]
		return true
	if value is Array or value is Dictionary:
		var group_key: int = int(_identity.call("candidate_key", value))
		if group_key == 0:
			error = "读档号源集合身份返回无效句柄（编号 %d）" % id
			return false
		var bucket: Array = _groups.get(group_key, [])
		for item in bucket:
			if is_same(item[0], value):
				if int(item[1]) != id:
					error = "读档号源：同一容器有两个编号 %d/%d" % [int(item[1]), id]
					return false
				return true
		bucket.append([value, id])
		_groups[group_key] = bucket
		return true
	return true  # 标量不编号，忽略


func _all_ids() -> Array:
	var ids: Array = []
	for key in _objects:
		ids.append(int(_objects[key][1]))
	for group_key in _groups:
		for item in _groups[group_key]:
			ids.append(int(item[1]))
	return ids
