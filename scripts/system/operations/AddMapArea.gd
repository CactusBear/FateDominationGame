class_name AddMapArea
extends RefCounted

#按数据新增一个战区并接进地图（深空、阿里芒戈岛、宅邸……）。
#area_data 的格式与御主 JSON 里 specials.MAP_AREAS 的单项相同（area_name/score/move_cost/can_deploy/locations/
#linked_map_area_name），建区复用 LoadGame.load_map_areas，字段含义与读文件时一致。
#接线：link_to 为新战区往前指向的战区（空则按数据里的 linked_map_area_name 查找）；
#link_from 的单条出边改为指向新区。分支用 replace_edge_id 指定，或由唯一匹配的终点确定。
#其它连接关系（费用、能否进入）由调用方再用 edit_map_area_move_cost / set_map_area_can_move_to 组合。
#新战区追加到 MapData.areas 末尾。返回新战区，建不出时返回 null
func exec(area_data:Dictionary, link_from:BaseMapArea = null, link_to:BaseMapArea = null):

	if area_data == null or not area_data.get("area_name") is String or area_data.area_name.strip_edges().is_empty():
		return null
	if link_from != null and not MapData.areas.has(link_from): return null
	if link_to != null and not MapData.areas.has(link_to): return null
	if link_to == null:
		var target = area_data.get("linked_map_area_name", "")
		if not target is String: return null
		if not target.is_empty():
			link_to = GetMapAreaByName.new().exec(target)
			if link_to == null: return null
	var replace := _replacement(link_from, link_to, area_data.get("replace_edge_id", ""))
	if not replace.ok: return null
	var areas:Array = LoadGame.load_map_areas([area_data], _owner())
	if areas.is_empty():
		return null
	var area:BaseMapArea = areas[0]
	area._linked_map_area = link_to
	area._area_id = _instance_id(area._area_name)
	if link_to != null:
		var next := _new_edge(area, link_to)
		if replace.edge.get("step_reverse", false) and replace.edge.to == link_to._area_id:
			next.step_reverse = true
		area._edges.append(next)
	# 同名实例保留展示名，避免覆盖既有战报或抢占旧卡的兼容键。
	if GetMapAreaByName.new().exec(area._area_name) != null:
		area._area_name = area._area_id
	MapData.areas.append(area)
	BaseMapArea.ReplayChanges.track_container(MapData.areas)
	if link_from != null:
		var entry := _new_edge(link_from, area)
		if replace.edge.get("step_forward", false): entry.step_forward = true
		if replace.index < 0: link_from._edges.append(entry)
		else: link_from._edges[replace.index] = entry
		BaseMapArea.ReplayChanges.track_container(link_from._edges)
		if link_from._edges.size() == 1 or entry.get("step_forward", false):
			link_from._linked_map_area = area
	return area


static func _replacement(source: BaseMapArea, target: BaseMapArea, edge_id: Variant) -> Dictionary:
	if not edge_id is String: return {"ok":false}
	if source == null or source._edges.is_empty(): return {"ok":edge_id.is_empty(), "index":-1, "edge":{}}
	var index := -1
	for i in source._edges.size():
		var edge: Dictionary = source._edges[i]
		if not edge_id.is_empty():
			if edge.id != edge_id: continue
		elif source._edges.size() > 1 and (target == null or edge.to != target._area_id): continue
		if index >= 0: return {"ok":false}
		index = i
	if index < 0: return {"ok":false}
	return {"ok":true, "index":index, "edge":source._edges[index]}


static func _new_edge(source: BaseMapArea, target: BaseMapArea) -> Dictionary:
	var used := {}
	for area in MapData.areas:
		for edge in area._edges: used[edge.id] = true
	var key := "link/" + JSON.stringify([source._area_id, target._area_id])
	while used.has(key): key += "+"
	return {"id":key, "to":target._area_id}


# 本局区域只追加，序号由已保存的实例集合推导。避开静态 ID 与兼容名。
static func _instance_id(name: String) -> String:
	var index := MapData.areas.size()
	var candidate := "dynamic/%d" % index
	while candidate == name or GetMapAreaByName.new().exec(candidate) != null:
		index += 1
		candidate = "dynamic/%d" % index
	return candidate


#新战区归属：发动这条效果的对象
func _owner():
	var eff = EffectManager.activating_eff
	return eff.from if eff != null else null
