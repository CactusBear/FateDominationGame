extends RefCounted

const Definition = preload("res://scripts/system/map_definition.gd")
const Defaults = preload("res://scripts/system/global/default_match_rules.gd")

# 旧回放根按这些字段持有原版对象。只在原版适配器里校验此约定。
const LEGACY_SLOTS := {
	"magic_workshop":["magic_workshop0", "magic_workshop1", "magic_workshop2", "magic_workshop3", "magic_workshop4"],
	"miyama":["miyama0", "miyama1", "miyama2"],
	"shinto":["shinto0", "shinto1", "shinto2"],
	"scout":["scout0", "scout1"]
}

static func original(root: String) -> Dictionary:
	var path := root.path_join("maps").path_join(Defaults.IDENTITY.map + ".json")
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return {"ok":false, "error":path + " 无法读取，请检查原版地图文件"}
	var parsed := Definition.parse(file.get_buffer(file.get_length()), path)
	if not parsed.ok: return parsed
	var data: Dictionary = parsed.data
	if data.id != Defaults.IDENTITY.map:
		return {"ok":false, "error":path + ".id 应为 " + Defaults.IDENTITY.map}
	var ids := LEGACY_SLOTS.keys()
	if data.areas.size() != ids.size() or data.edges.size() != ids.size() - 1:
		return {"ok":false, "error":path + " 请恢复原版区域与单向连线"}
	for i in ids.size():
		var area: Dictionary = data.areas[i]
		if area.id != ids[i] or area.locations.map(func(loc): return loc.id) != LEGACY_SLOTS[ids[i]]:
			return {"ok":false, "error":path + ".areas[%d] 请恢复原版区域和席位顺序 %s" % [i, ids[i]]}
	# 原版入口保持单向链，费用可按边覆盖。
	var outgoing := {}
	for edge in data.edges:
		var i := ids.find(edge.from)
		if outgoing.has(edge.from) or i + 1 >= ids.size() or edge.to != ids[i + 1]:
			return {"ok":false, "error":path + ".edges 请恢复原版单向连接：" + edge.id}
		outgoing[edge.from] = edge
	var graph := _assemble(data)
	var board := {"areas":graph.areas}
	for area in data.areas:
		var obj: BaseMapArea = graph.by_id[area.id]
		board[area.id] = obj
		for i in area.locations.size():
			board[area.locations[i].id] = obj._locations[i]
	return {"ok":true, "board":board, "definition":data}


# 不把用户 ID 写作回放根键，构造任意有向图时始终隔离于当前局。
static func build(data: Dictionary, path: String) -> Dictionary:
	var parsed := Definition.validate(data, path)
	if not parsed.ok: return parsed
	return _assemble(parsed.data)


static func for_session(data: Dictionary) -> Dictionary:
	var graph := build(data, "maps/" + data.id + ".json")
	if not graph.ok: return graph
	var board := {"areas":graph.areas}
	for id in LEGACY_SLOTS:
		board[id] = graph.by_id.get(id)
		for slot in LEGACY_SLOTS[id]: board[slot] = null
	for area in data.areas:
		if not LEGACY_SLOTS.has(area.id): continue
		for index in area.locations.size():
			var slot: String = area.locations[index].id
			if LEGACY_SLOTS[area.id].has(slot): board[slot] = graph.by_id[area.id]._locations[index]
	return {"ok":true,"board":board}


static func _assemble(data: Dictionary) -> Dictionary:
	var by_id := {}
	var areas := []
	for item in data.areas:
		var area := _area(item)
		areas.append(area)
		by_id[item.id] = area
	for edge in data.edges:
		var route := {"id":edge.id, "to":edge.to}
		if edge.has("cost"): route.cost = int(edge.cost)
		for key in ["step_forward", "step_reverse"]:
			if edge.get(key, false): route[key] = true
		by_id[edge.from]._edges.append(route)
	for area in areas:
		var next := preload("res://scripts/system/move_route.gd").step_edge(area._edges, false)
		if not next.is_empty(): area._linked_map_area = by_id[next.to]
	return {"ok":true, "areas":areas, "by_id":by_id}


static func _area(data: Dictionary) -> BaseMapArea:
	var key: String = data.aliases[0] if not data.aliases.is_empty() else data.id
	var area := BaseMapArea.new(key, BaseNumber.new(int(data.score)), BaseNumber.new(int(data.move_cost)))
	area._area_id = data.id
	area._area_aliases = data.aliases.duplicate()
	area._display_name = data.name
	area._score_need_win = data.score_need_win
	area._can_deploy = data.can_deploy
	area._can_move_to = data.can_move_to
	area._magic_source = data.magic_source
	for item in data.locations:
		var seat := BaseLocation.new(BaseNumber.new(int(item.magic)), BaseNumber.new(int(item.benefit)),
			int(item.capacity), item.will_move_to, item.can_deploy)
		seat.from = area
		area._locations.append(seat)
	return area
