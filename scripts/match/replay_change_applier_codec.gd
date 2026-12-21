extends RefCounted

const Recorder = preload("res://scripts/match/change_recorder.gd")
const Patch = preload("res://scripts/match/replay_container_patch.gd")


static func capture_points(plan: Dictionary, bindings: Dictionary, deleted: Dictionary, handlers: Dictionary) -> Array:
	var points: Array = []
	for entry in plan.get("entries", []):
		var kind: String = str(entry.get("kind_of_entry", "field"))
		if kind != "field" and kind != "content":
			continue
		var object_id: int = int(entry.get("object", 0))
		if not bindings.has(object_id) or deleted.has(object_id):
			continue
		var target = bindings[object_id]
		if kind == "content":
			points.append({"kind": "content", "container": target, "copy": target.duplicate(false)})
			continue
		var handler = handlers.get(int(entry.get("field", 0)))
		if handler == null:
			continue
		var old = handler.reader.call(target)
		points.append({"kind": "field", "writer": handler.writer, "target": target, "old": old,
			"copy": old.duplicate(false) if old is Array or old is Dictionary else null})
	return points


static func restore_points(points: Array) -> void:
	for index in range(points.size() - 1, -1, -1):
		var point: Dictionary = points[index]
		if point.kind == "content":
			refill(point.container, point.copy)
			continue
		point.writer.call(point.target, point.old)
		if point.copy != null:
			refill(point.old, point.copy)


static func refill(container, saved) -> void:
	if container is Array:
		container.clear()
		container.append_array(saved)
	elif container is Dictionary:
		container.clear()
		for key in saved:
			container[key] = saved[key]


static func apply_content(applier, entry: Dictionary, container, codec, reverse: Dictionary) -> bool:
	if not (container is Array or container is Dictionary):
		applier.error = "内容条目目标不是容器: " + str(entry.get("object", 0))
		return false
	var patch_code = patch_side(applier, entry)
	if patch_code is bool:
		return false
	if patch_code is Array:
		return apply_patch(applier, entry, container, patch_code, codec, reverse)
	var current: Array = content_code(applier, container, reverse, codec)
	if not applier.error.is_empty():
		return false
	if entry.get("before") != Recorder.MISSING and current != entry.get("before"):
		applier.error = "写回前态不一致: 容器 " + str(entry.get("object", 0))
		return false
	var decoded = applier._resolve(entry.get("after"), applier._bindings)
	if not applier.error.is_empty():
		return false
	if container is Dictionary and decoded is Array and decoded.is_empty():
		decoded = {}
	if not is_same_type(decoded, container):
		applier.error = "内容条目形状与容器不符: " + str(entry.get("object", 0))
		return false
	if container is Array:
		container.clear()
		container.append_array(decoded)
	else:
		container.clear()
		for key in decoded:
			container[key] = decoded[key]
	return true


static func patch_side(applier, entry: Dictionary):
	var before = entry.get("before")
	var after = entry.get("after")
	var before_kind: String = str(before[0]) if before is Array and not before.is_empty() else ""
	var after_kind: String = str(after[0]) if after is Array and not after.is_empty() else ""
	if before_kind != "h" and before_kind != "d" and after_kind != "h" and after_kind != "d":
		return null
	if before_kind == "h" and after_kind == "d":
		return [str(before[1]), after[1], false]
	if before_kind == "d" and after_kind == "h":
		return [str(after[1]), before[1], true]
	applier.error = "容器补丁的前后两侧不成对: 容器 " + str(entry.get("object", 0))
	return false


static func apply_patch(applier, entry: Dictionary, container, patch: Array, codec, reverse: Dictionary) -> bool:
	var label: String = "容器 " + str(entry.get("object", 0))
	if not container is Array:
		applier.error = "容器补丁目标不是数组: " + label
		return false
	var items: Array = []
	for item in container:
		var code: Array = encode(applier, item, reverse, codec, 1)
		if not applier.error.is_empty():
			return false
		items.append(code)
	var segments: Array = patch[1]
	var rebuilt = Patch.apply(items, Patch.inverse(segments) if patch[2] else segments)
	if rebuilt == null:
		applier.error = "容器补丁与当前内容对不上: " + label
		return false
	var before_items: Array = rebuilt if patch[2] else items
	if Patch.digest(before_items) != str(patch[0]):
		applier.error = "写回前态不一致: " + label + "（指纹不符）"
		return false
	var decoded: Array = []
	for code in rebuilt:
		var value = applier._resolve(code, applier._bindings)
		if not applier.error.is_empty():
			return false
		decoded.append(value)
	container.clear()
	container.append_array(decoded)
	return true


static func is_same_type(decoded, container) -> bool:
	if container is Array: return decoded is Array
	if container is Dictionary: return decoded is Dictionary
	return false


static func encode(applier, value, reverse: Dictionary, codec, depth: int = 0) -> Array:
	if depth > 64:
		applier.error = "写回值嵌套过深"
		return []
	if value is Array or value is Dictionary:
		var cid: int = identity(value)
		if cid != 0 and reverse.containers.has(cid):
			return ["r", int(reverse.containers[cid])]
		applier.error = "写回读到未绑定容器"
		return []
	if value is WeakRef:
		var target = value.get_ref()
		if target == null: return ["w", 0]
		var target_code: Array = encode(applier, target, reverse, codec, depth + 1)
		if not applier.error.is_empty(): return []
		return ["w", int(target_code[1])]
	if value is Object:
		if not reverse.objects.has(value.get_instance_id()):
			applier.error = "写回读到未绑定对象: " + str(value.get_script())
			return []
		return ["r", int(reverse.objects[value.get_instance_id()])]
	if value == null:
		return ["v", codec.value_id(["null", null], false)]
	match typeof(value):
		TYPE_BOOL: return ["v", codec.value_id(["bool", value], false)]
		TYPE_INT: return ["v", codec.value_id(["int", str(value)], false)]
		TYPE_FLOAT: return ["v", codec.value_id(["float64", PackedFloat64Array([value]).to_byte_array().hex_encode()], false)]
		TYPE_STRING: return ["v", codec.value_id(["String", value], false)]
		TYPE_STRING_NAME: return ["v", codec.value_id(["StringName", str(value)], false)]
		TYPE_NODE_PATH: return ["v", codec.value_id(["NodePath", str(value)], false)]
	applier.error = "写回读到未登记值: " + type_string(typeof(value))
	return []


static func content_code(applier, container, reverse: Dictionary, codec, depth: int = 0) -> Array:
	if depth > 64:
		applier.error = "写回值嵌套过深"
		return []
	var items: Array = []
	if container is Array:
		for item in container:
			var code: Array = encode(applier, item, reverse, codec, depth + 1)
			if not applier.error.is_empty(): return []
			items.append(code)
		return ["l", items]
	var pairs: Array = []
	for key in container:
		var key_code: Array = encode(applier, key, reverse, codec, depth + 1)
		var value_code: Array = encode(applier, container[key], reverse, codec, depth + 1)
		if not applier.error.is_empty(): return []
		pairs.append([key_code, value_code])
	return ["l", pairs]


static func identity(value) -> int:
	if ClassDB.class_exists("FateCollectionIdentity"):
		var id_ext = ClassDB.instantiate("FateCollectionIdentity")
		if id_ext != null and id_ext.has_method("candidate_key"):
			return int(id_ext.call("candidate_key", value))
	return 0
