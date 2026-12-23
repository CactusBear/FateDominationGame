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
	var board := {"areas":[]}
	for area in data.areas:
		var obj := _area(area)
		board.areas.append(obj)
		board[area.id] = obj
		for i in area.locations.size():
			board[area.locations[i].id] = obj._locations[i]
	for id in outgoing:
		var edge: Dictionary = outgoing[id]
		board[id]._linked_map_area = board[edge.to]
		var route := {"id":edge.id, "to":edge.to}
		if edge.has("cost"): route.cost = int(edge.cost)
		board[id]._edges.append(route)
	return {"ok":true, "board":board}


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
