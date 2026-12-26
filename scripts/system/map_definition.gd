extends RefCounted

const Images = preload("res://scripts/system/map_images.gd")

## 只接受 JSON 值。解析、编辑器校验和内容准入都不构造本局对象。
const ROOT := {"id":"text", "version":"integer", "name":"text", "areas":"array", "edges":"array"}
const AREA := {
	"id":"text", "name":"text", "aliases":"array", "score":"integer", "move_cost":"cost",
	"score_need_win":"bool", "can_deploy":"bool", "can_move_to":"bool", "magic_source":"string",
	"locations":"array"
}
const LOCATION := {
	"id":"text", "magic":"integer", "benefit":"integer", "capacity":"capacity",
	"can_deploy":"bool", "will_move_to":"bool"
}
const EDGE := {"id":"text", "from":"text", "to":"text"}

static func parse(bytes: PackedByteArray, path: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(bytes.get_string_from_utf8()) != OK:
		return _error(path, "请修正第 %d 行 JSON：%s" % [json.get_error_line(), json.get_error_message()])
	return validate(json.data, path)


static func validate(data: Variant, path: String) -> Dictionary:
	var result := _fields(data, ROOT, path)
	if not result.ok: return result
	if data.version != 1: return _error(path + ".version", "请使用版本 1")
	for key in Images.FIELDS:
		var raw: Variant = data.get(key, "")
		if not raw is String or (not raw.is_empty() and not Images.valid_path(raw)):
			return _error(path + "." + key, "请填写 maps 目录内的相对图片路径（PNG、JPG、JPEG、WebP），或留空")
	if not data.id.is_valid_identifier(): return _error(path + ".id", "请使用合法地图标识，不能以数字开头")
	if data.areas.is_empty(): return _error(path + ".areas", "请添加战区")
	var areas := {}
	var locations := {}
	var aliases := {}
	var references := {}
	var edges := {}
	var step_choices := {"step_forward":{}, "step_reverse":{}}
	for i in data.areas.size():
		var area = data.areas[i]
		var at := path + ".areas[%d]" % i
		result = _fields(area, AREA, at, areas)
		if not result.ok: return result
		if references.has(area.id): return _duplicate(at + ".id", area.id, aliases[area.id])
		references[area.id] = area.id
		for j in area.aliases.size():
			var alias = area.aliases[j]
			var key := at + ".aliases[%d]" % j
			if not _valid(alias, "text"): return _error(key, "请填写非空兼容名")
			if aliases.has(alias): return _duplicate(key, alias, aliases[alias])
			if areas.has(alias) and alias != area.id: return _duplicate(key, alias, areas[alias])
			aliases[alias] = key
			references[alias] = area.id
		for j in area.locations.size():
			result = _fields(area.locations[j], LOCATION, at + ".locations[%d]" % j, locations)
			if not result.ok: return result
	for i in data.edges.size():
		var edge = data.edges[i]
		var at := path + ".edges[%d]" % i
		result = _fields(edge, EDGE, at, edges)
		if not result.ok: return result
		for key in ["from", "to"]:
			if not areas.has(edge[key]):
				return _error(at + "." + key, "找不到 '%s'，请引用已有战区 id" % edge[key].left(100))
		for key in step_choices:
			if not edge.has(key): continue
			if not edge[key] is bool: return _error(at + "." + key, "请使用布尔值")
			if not edge[key]: continue
			var node: String = edge.from if key == "step_forward" else edge.to
			if step_choices[key].has(node): return _duplicate(at + "." + key, node, step_choices[key][node])
			step_choices[key][node] = at + "." + key
		# 未指定费用时沿用离开战区的当前费用，显式零费有独立语义。
		if edge.has("cost") and not _valid(edge.cost, "cost"):
			return _error(at + ".cost", "请填写非负整数或移除费用覆盖")
	return {"ok":true, "data":data.duplicate(true), "references":references}


static func _fields(item: Variant, schema: Dictionary, path: String, seen = null) -> Dictionary:
	if not item is Dictionary: return _error(path, "请填写对象")
	for key in schema:
		if not _valid(item.get(key), schema[key]):
			return _error(path + "." + key, "请检查必填字段，预期 " + schema[key])
	if seen != null:
		if seen.has(item.id): return _duplicate(path + ".id", item.id, seen[item.id])
		seen[item.id] = path + ".id"
	return {"ok":true}


static func _valid(value: Variant, kind: String) -> bool:
	match kind:
		"text": return value is String and not value.is_empty() and value.strip_edges() == value
		"string": return value is String
		"array": return value is Array
		"bool": return value is bool
		"integer", "cost", "capacity":
			if not (value is int or value is float): return false
			if not is_finite(value) or absf(value) > 9007199254740991.0 or floor(value) != value: return false
			if kind == "capacity": return value >= -1
			return kind != "cost" or value >= 0
	return false


static func _duplicate(path: String, value: String, first: String) -> Dictionary:
	return _error(path, "'%s' 与 %s 重复，请改为唯一值" % [value.left(100), first])


static func _error(path: String, message: String) -> Dictionary:
	return {"ok":false, "path":path, "error":path + "：" + message}
