extends RefCounted

const Definition = preload("res://scripts/system/map_definition.gd")
const Defaults = preload("res://scripts/system/global/default_match_rules.gd")
const FILTERS := ["allowed_origin_areas", "forbidden_target_areas"]

static func bind_filters(raw: Dictionary) -> Dictionary:
	var spec := raw.duplicate()
	for key in FILTERS:
		if spec.get(key) is Array: spec[key] = spec[key].map(area_key)
	return spec


static func area_key(value: Variant) -> Variant:
	if not value is String: return value
	var area = GetMapAreaByName.new().exec(value)
	return area._area_name if area != null else value


static func original_path() -> String:
	return "maps/" + Defaults.IDENTITY.map + ".json"


static func check_original(documents: Dictionary) -> String:
	var path := original_path()
	if not documents.has(path): return "缺少原版地图，请补齐 " + path
	var parsed := Definition.validate(documents[path], path)
	if not parsed.ok: return parsed.error
	if parsed.data.id != Defaults.IDENTITY.map: return path + ".id 应为 " + Defaults.IDENTITY.map
	return check_cards(documents, parsed.references)


static func check_snapshot(jsons: Dictionary) -> String:
	var documents := {}
	for file in jsons:
		if is_card(file) or file == original_path(): documents[file] = JSON.parse_string(jsons[file].get_string_from_utf8())
	return check_original(documents)


static func is_card(path: String) -> bool:
	return path.get_slice("/", 0) in ["masters", "servants", "attacks", "events", "situations", "command_spells"]


static func check_cards(documents: Dictionary, references: Dictionary) -> String:
	for file in documents:
		if not is_card(file): continue
		for ref in collect(documents[file]):
			if not references.has(ref.value):
				return "%s%s 引用战区 '%s'，请补齐地图兼容名或调整卡池" % [file, ref.path, ref.value.left(100)]
	return ""


# 仅检查操作中明确指定的区域。普通文案和其它 if_func 的字面值不是地图依赖。
static func collect(card: Variant) -> Array:
	var refs := []
	_walk(card, "", refs)
	return refs


static func _walk(value: Variant, path: String, refs: Array) -> void:
	if value is Array:
		var slots := {}
		for i in value.size():
			var item = value[i]
			var at := path + "[%d]" % i
			if item is Dictionary and item.has("func_name"):
				var index := comparison(item, slots)
				if index >= 0: refs.append({"path":at + ".parameters[%d]" % index, "value":item.parameters[index]})
			_walk(item, at, refs)
	elif value is Dictionary:
		var args = value.get("parameters")
		if value.get("func_name") == "get_map_area_by_name" and args is Array and not args.is_empty() and args[0] is String:
			refs.append({"path":path + ".parameters[0]", "value":args[0]})
		var spec = value.get("select_location")
		if spec is Dictionary:
			for key in FILTERS:
				if not spec.get(key) is Array: continue
				for i in spec[key].size():
					if spec[key][i] is String:
						refs.append({"path":path + ".select_location.%s[%d]" % [key,i], "value":spec[key][i]})
		for key in value:
			if value[key] is Array or value[key] is Dictionary: _walk(value[key], path + "." + str(key), refs)


# 每组 funcs 独立跟踪最后一次写入，先读取比较两端，再覆盖输出槽。
static func comparison(op: Dictionary, slots: Dictionary) -> int:
	var args = op.get("parameters")
	var pair: bool = args is Array and args.size() == 2
	var index := -1
	if pair and op.get("func_name") == "if_func":
		for i in 2:
			if args[i] is String and args[1-i] is Dictionary and slots.has(args[1-i].get("self_var")):
				index = i
	if op.has("var_index"):
		slots.erase(op.var_index)
		if pair and op.get("func_name") == "get_property" and args[1] == "_area_name": slots[op.var_index] = true
	return index
