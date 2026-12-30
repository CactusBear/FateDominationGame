extends RefCounted

const Schema = preload("res://scripts/match/replay_state_schema.gd")
const ContainerCodec = preload("res://scripts/match/replay_container_codec.gd")
const Patch = preload("res://scripts/match/replay_container_patch.gd")
const MISSING := ["x"]


static func object_id(rec, object: Object) -> int:
	var id: int = known_id(rec, object)
	if id > 0:
		return id
	if not rec.enabled:
		return 0
	rec._begin_write()
	id = ensure_reference(rec, object)
	if id <= 0 or not rec.error.is_empty():
		rec._abandon_write()
		return id
	var entries: Array = close_closure(rec)
	if not rec.error.is_empty():
		rec._abandon_write()
		return 0
	if entries.is_empty():
		rec._abandon_write()
		return id
	if not rec._emit("change", {"step": rec._current_step_id(), "entries": entries}):
		rec._abandon_write()
		return 0
	rec._append_step_entries(rec._current_step(), entries)
	return id


static func known_id(rec, value) -> int:
	if value == null:
		return 0
	if value is Object:
		var instance_id: int = value.get_instance_id()
		if rec._object_ids.has(instance_id):
			var saved: WeakRef = rec._objects.get(instance_id)
			if saved != null and saved.get_ref() == value:
				return int(rec._object_ids[instance_id])
			rec._object_ids.erase(instance_id)
			rec._objects.erase(instance_id)
		if rec._number_source != null:
			var existing: int = int(rec._number_source.number_for(value, false))
			if existing > 0:
				rec._object_ids[instance_id] = existing
				rec._objects[instance_id] = weakref(value)
				return existing
		return 0
	if value is Array or value is Dictionary:
		if rec._number_source != null:
			return int(rec._number_source.number_for(value, false))
		var identity: int = fallback_identity(rec, value)
		return int(rec._object_ids.get(identity, 0))
	return 0


static func ensure_reference(rec, value) -> int:
	var id: int = known_id(rec, value)
	if id > 0:
		return id
	id = rec._allocate_number(value if value is Object or value is Array or value is Dictionary else null)
	if id <= 0:
		return 0
	if value is Object:
		var instance_id: int = value.get_instance_id()
		rec._object_ids[instance_id] = id
		rec._objects[instance_id] = weakref(value)
		rec._new_mappings.append([true, instance_id])
	else:
		var identity: int = fallback_identity(rec, value)
		rec._object_ids[identity] = id
		rec._new_mappings.append([false, identity])
	rec._closure.append([value, id])
	rec._closure_new_ids[id] = true
	return id


static func close_closure(rec) -> Array:
	var entries: Array = []
	var index: int = 0
	while index < rec._closure.size():
		var item: Array = rec._closure[index]
		index += 1
		var value = item[0]
		var oid: int = int(item[1])
		if rec._born_emitted.has(oid) or rec._pending_born.has(oid):
			continue
		var type_str: String = type_name(value) if value is Object else ContainerCodec.type_name(value)
		if type_str.is_empty():
			rec.error = "出生对象类型未声明 @ " + context_label(value if value is Object else null)
			rec._closure.clear()
			rec._closure_new_ids.clear()
			rec._pending_born.clear()
			return []
		var fields: Array = []
		if value is Object:
			fields = field_items(rec, value, type_str, true)
		else:
			fields = container_birth_fields(rec, value, type_str)
		if not rec.error.is_empty():
			rec._closure.clear()
			rec._closure_new_ids.clear()
			rec._pending_born.clear()
			return []
		var entry: Array = [oid, 2, rec._codec.type_id(type_str, true)]
		entry.append_array(fields)
		entries.append(entry)
		rec._pending_born[oid] = true
	rec._closure.clear()
	rec._closure_new_ids.clear()
	return entries


static func append_unless_default(rec, fields: Array, type_str: String, name: String, kind: String, raw, code: Array) -> void:
	var default = Schema.container_default(type_str, name)
	if default != null and typeof(default) == typeof(raw) and default == raw:
		return
	fields.append([rec._codec.field_id(type_str, name, true, kind), code])


static func container_birth_fields(rec, container, type_str: String) -> Array:
	var fields: Array = []
	var read_only: Array = value_code(rec, container.is_read_only(), true)
	if container is Array:
		var declaration: Array = ContainerCodec.declaration(container)
		if declaration.is_empty():
			rec.error = "容器脚本类型未声明"
			return []
		append_unless_default(rec, fields, type_str, "element_type", "declaration", declaration, declaration)
		append_unless_default(rec, fields, type_str, "read_only", "value", container.is_read_only(), read_only)
		var content: Array = content_code(rec, container)
		if not rec.error.is_empty():
			return []
		fields.append([rec._codec.field_id(type_str, "items", true, "list"), content])
		rec._container_content[int(known_id(rec, container))] = content
		return fields
	var key_declaration: Array = ContainerCodec.declaration_for(container.get_typed_key_builtin(), container.get_typed_key_class_name(), container.get_typed_key_script())
	var value_declaration: Array = ContainerCodec.declaration_for(container.get_typed_value_builtin(), container.get_typed_value_class_name(), container.get_typed_value_script())
	append_unless_default(rec, fields, type_str, "key_type", "declaration", key_declaration, key_declaration)
	append_unless_default(rec, fields, type_str, "value_type", "declaration", value_declaration, value_declaration)
	append_unless_default(rec, fields, type_str, "read_only", "value", container.is_read_only(), read_only)
	var pairs: Array = []
	var order: Array = []
	for key in container:
		var key_code: Array = value_code(rec, key, false)
		var val_code: Array = value_code(rec, container[key], false)
		if not rec.error.is_empty():
			return []
		if type_str == "PlayerData":
			order.append(key_code)
			if key is String and key in Schema.PLAYER_FIELDS:
				continue
		pairs.append([key_code, val_code])
	fields.append([rec._codec.field_id(type_str, "entries", true, "pairs"), ["l", pairs]])
	if type_str == "PlayerData":
		fields.append([rec._codec.field_id(type_str, "key_order", true, "list"), ["l", order]])
	rec._container_content[int(known_id(rec, container))] = ["l", pairs]
	return fields


static func field_items(rec, object: Object, type_str: String, skip_runtime: bool) -> Array:
	var items: Array = []
	var declarations: Array = Schema.declared_fields(type_str)
	if declarations.is_empty():
		rec.error = "对象类型无可保存字段: " + type_str + " @ " + context_label(object)
		return []
	for declaration in declarations:
		var owner: String = str(declaration[0])
		var name: String = str(declaration[1])
		var kind: String = str(declaration[2])
		if skip_runtime and Schema.runtime_field(owner, name):
			continue
		var field_id: int = rec._codec.field_id(owner, name, true, kind)
		if field_id <= 0:
			rec.error = "对象字段未声明: %s.%s @ %s" % [owner, name, context_label(object)]
			return []
		if kind == "operation":
			items.append([field_id, rec._codec.operation_id(str(object.get("_name")), true)])
			continue
		var code: Array = value_code(rec, object.get(name), true)
		if not rec.error.is_empty():
			rec.error += " @ " + type_str + "." + name
			return []
		items.append([field_id, code])
	if object is BaseEffect or object is BaseFunc:
		var handle:SessionContext = object.runtime_context()
		if handle != null and not object.runtime_source_status().ok:
			rec.error = "运行上下文无效 @ " + context_label(object)
			return []
		# 构造函数可能先登记出生再领来源，此时记录独立组。
		if handle != null and not rec.context_ids.has(handle): rec.context_ids[handle] = known_id(rec,object)
		var group_field:int = rec._codec.field_id(type_str,"context_group",true)
		items.append([group_field,value_code(rec,rec.context_ids.get(handle,known_id(rec,object)),false)])
	return items


static func value_code(rec, value, record_content: bool, allow_allocate: bool = true, retired: Dictionary = {}) -> Array:
	if value is Array or value is Dictionary:
		var cid: int = ensure_reference(rec, value) if allow_allocate else known_id(rec, value)
		if cid <= 0:
			return MISSING.duplicate() if not allow_allocate else []
		if record_content and not rec._closure_new_ids.has(cid):
			var content: Array = content_code(rec, value)
			if not rec.error.is_empty():
				return []
			var previous = rec._container_content.get(cid)
			if previous == null or previous != content:
				var old_code: Array = previous if previous != null else MISSING.duplicate()
				var new_code: Array = content
				var patch: Array = patch_codes(rec, previous, content, value)
				if not patch.is_empty():
					old_code = patch[0]
					new_code = patch[1]
				var owner: String = "Array" if value is Array else "Dictionary"
				var name: String = "items" if value is Array else "entries"
				var kind: String = "list" if value is Array else "pairs"
				var field_id: int = rec._codec.field_id(owner, name, true, kind)
				if field_id <= 0:
					rec.error = "容器内容字段未声明: " + owner + "." + name
					return []
				var entry: Array = [cid, 1, [field_id, old_code, new_code]]
				rec._container_entries.append(entry)
				rec._container_content[cid] = content
		return ["r", cid]
	if value is WeakRef:
		var target = value.get_ref()
		if target == null:
			return ["w", 0]
		var target_code: Array = value_code(rec, target, false, allow_allocate, retired)
		if not rec.error.is_empty() or target_code.is_empty() or target_code == MISSING:
			return target_code
		return ["w", int(target_code[1])]
	if value is Object:
		var oid: int = ensure_reference(rec, value) if allow_allocate else known_id(rec, value)
		if oid <= 0 and not allow_allocate: oid = retired.get(value, 0)
		if oid <= 0:
			return MISSING.duplicate() if not allow_allocate else []
		return ["r", oid]
	if value == null:
		return ["v", rec._codec.value_id(["null", null])]
	match typeof(value):
		TYPE_BOOL:
			return ["v", rec._codec.value_id(["bool", value])]
		TYPE_INT:
			return ["v", rec._codec.value_id(["int", str(value)])]
		TYPE_FLOAT:
			return ["v", rec._codec.value_id(["float64", PackedFloat64Array([value]).to_byte_array().hex_encode()])]
		TYPE_STRING:
			return ["v", rec._codec.value_id(["String", value])]
		TYPE_STRING_NAME:
			return ["v", rec._codec.value_id(["StringName", str(value)])]
		TYPE_NODE_PATH:
			return ["v", rec._codec.value_id(["NodePath", str(value)])]
	rec.error = "未声明的标量类型: " + type_string(typeof(value))
	return []


static func content_code(rec, container, allow_allocate: bool = true, retired: Dictionary = {}) -> Array:
	var items: Array = []
	if container is Array:
		for item in container:
			var code: Array = value_code(rec, item, false, allow_allocate, retired)
			if not rec.error.is_empty() or code.is_empty() or (not allow_allocate and code == MISSING):
				return []
			items.append(code)
		return ["l", items]
	var pairs: Array = []
	for key in container:
		var key_code: Array = value_code(rec, key, false, allow_allocate, retired)
		var val_code: Array = value_code(rec, container[key], false, allow_allocate, retired)
		if not rec.error.is_empty() or key_code.is_empty() or val_code.is_empty() or (not allow_allocate and (key_code == MISSING or val_code == MISSING)):
			return []
		pairs.append([key_code, val_code])
	return ["l", pairs]


static func patch_codes(rec, previous, content: Array, container) -> Array:
	if rec.patch_min_items <= 0 or previous == null or not container is Array or not rec._writer.is_valid():
		return []
	var old_items: Array = previous[1]
	if old_items.size() < rec.patch_min_items:
		return []
	var segments: Array = Patch.diff(old_items, content[1])
	if segments.is_empty():
		return []
	var carried: int = 0
	for segment in segments:
		carried += (segment[1] as Array).size() + (segment[2] as Array).size()
	if carried + 2 * segments.size() >= (content[1] as Array).size():
		return []
	return [["h", Patch.digest(old_items)], ["d", segments]]


static func container_id(rec, container) -> int:
	if rec._number_source != null:
		return int(rec._number_source.number_for(container, true))
	var identity: int = fallback_identity(rec, container)
	if rec._object_ids.has(identity):
		return int(rec._object_ids[identity])
	var id: int = rec._next_object_id
	rec._next_object_id += 1
	rec._object_ids[identity] = id
	return id


static func fallback_identity(rec, container) -> int:
	if not ClassDB.class_exists("FateCollectionIdentity"):
		rec.error = "集合身份扩展缺失，无法给容器编号"
		return 0
	var identity = ClassDB.instantiate("FateCollectionIdentity")
	if identity == null or not identity.has_method("candidate_key"):
		rec.error = "集合身份扩展 ABI 不完整，无法给容器编号"
		return 0
	var key: int = int(identity.call("candidate_key", container))
	if key == 0:
		rec.error = "集合身份扩展返回无效句柄，无法给容器编号"
		return 0
	return key ^ 0x40000000


static func type_name(object: Object) -> String:
	if object == null:
		return ""
	return Schema.object_type(object)


static func context_label(object: Object) -> String:
	var parts: Array = []
	if object != null and object.has_method("get_shown_name"):
		parts.append("卡/效果=" + str(object.get_shown_name()))
	if object != null and object.has_method("get_name"):
		parts.append("名称=" + str(object.get_name()))
	if parts.is_empty() and object != null:
		var script = object.get_script()
		parts.append("类型=" + object.get_class() + " 脚本=" + (script.resource_path if script != null else "无"))
	return " ".join(parts) if not parts.is_empty() else "对象未命名"
