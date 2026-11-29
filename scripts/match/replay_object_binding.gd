extends RefCounted

## 严格把回放对象目录绑定到当前运行时根域。
## 不按名称单独匹配，不按数组位置猜测，不创建或修改规则对象。

static func bind(directory: Array, roots: Dictionary) -> Dictionary:
	var bindings: Dictionary = {}
	var used_slots: Dictionary = {}
	for entry in directory:
		if not entry is Dictionary or not entry.get("id") is int or int(entry.id) <= 0:
			return {"ok":false, "error":"对象目录条目无效"}
		var locations: Array = entry.get("locations", [])
		if locations.is_empty():
			continue
		for location in locations:
			var checked: Dictionary = _resolve_location(location, roots)
			if not checked.ok:
				return checked
			var path:Array = location.get("path", [location.get("slot", -1)])
			var key:String = str(location.get("domain", "")) + ":" + JSON.stringify(path)
			if used_slots.has(key) and used_slots[key] != int(entry.id):
				return {"ok":false, "error":"对象目录位置重复: " + key}
			used_slots[key] = int(entry.id)
			var object = checked.object
			if bindings.has(int(entry.id)) and bindings[int(entry.id)] != object:
				return {"ok":false, "error":"对象编号指向多个运行时对象: " + str(entry.id)}
			if not _matches(entry, object):
				return {"ok":false, "error":"对象目录身份不一致: " + str(entry.id)}
			bindings[int(entry.id)] = object
	return {"ok":true, "bindings":bindings, "unbound":_unbound_ids(directory, bindings)}

static func _resolve_location(location: Dictionary, roots: Dictionary) -> Dictionary:
	if not location.get("domain") is String:
		return {"ok":false, "error":"对象目录位置无效"}
	var domain:String = str(location.domain)
	if not roots.has(domain) or not (roots[domain] is Array or roots[domain] is Dictionary or roots[domain] is Object):
		return {"ok":false, "error":"对象根域不存在: " + domain}
	var value = roots[domain]
	var path:Array = location.get("path", [location.get("slot", -1)])
	if not path is Array or (path.is_empty() and not value is Object):
		return {"ok":false, "error":"对象目录路径无效"}
	for segment in path:
		if value is Array:
			if not segment is int or int(segment) < 0 or int(segment) >= value.size():
				return {"ok":false, "error":"对象数组路径不存在: " + domain}
			value = value[int(segment)]
		elif value is Dictionary:
			if not value.has(segment):
				return {"ok":false, "error":"对象字典路径不存在: " + domain}
			value = value[segment]
		elif value is Object:
			var property:String = str(segment)
			if not _has_property(value, property):
				return {"ok":false, "error":"对象属性路径不存在: " + property}
			value = value.get(property)
		else:
			return {"ok":false, "error":"对象路径中途不是容器"}
	if not value is Object or (value is Node and not path.is_empty()):
		return {"ok":false, "error":"对象路径未解析到规则对象"}
	return {"ok":true, "object":value}

static func _has_property(object: Object, property: String) -> bool:
	for item in object.get_property_list():
		if str(item.name) == property:
			return true
	return false

static func _matches(entry: Dictionary, object: Object) -> bool:
	if str(entry.get("class", "")) != object.get_class():
		return false
	var expected_name:String = str(entry.get("name", ""))
	if object.has_method("get_shown_name"):
		return expected_name == str(object.get_shown_name())
	if object.has_method("get_name"):
		return expected_name == str(object.get_name())
	return expected_name.is_empty()

static func _unbound_ids(directory: Array, bindings: Dictionary) -> Array:
	var result:Array = []
	for entry in directory:
		var object_id:int = int(entry.get("id", 0))
		if object_id > 0 and not bindings.has(object_id):
			result.append(object_id)
	return result
