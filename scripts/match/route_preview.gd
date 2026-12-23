extends RefCounted

## 权威只投影本座位的边价和可落点。前端逐段试走不需要读取本机规则对象。
const Route = preload("res://scripts/system/move_route.gd")
const Request = preload("res://scripts/match/move_request.gd")

static func populate(result: Dictionary, ids: NetIds, seat: int, data: Dictionary, context: SessionContext) -> void:
	var start := AreaActionRules.current_area(data)
	if start == null or not SetLocation.current_map_location(data.location): return
	var graph := {"start":start._area_id, "origin":ids.id_for(data.location), "nodes":{},
		"discount":Route.start_discount(data, start), "budget":Route.MAX_EXACT if data.is_magic_immune else data.magic.number}
	for area in MapData.areas:
		var node := {"area":ids.id_for(area), "edges":[]}
		for edge in Route.outgoing(area):
			var cost := Route.step_cost(data, area, edge)
			if cost >= 0: node.edges.append({"id":edge.id, "to":edge.to, "cost":cost})
		graph.nodes[area._area_id] = node
	var best := distances(graph, graph.start, {}, false)
	for area in MapData.areas:
		if area == start or not best.has(area._area_id): continue
		var route := AreaActionRules.move_quote(seat, area, context, best[area._area_id].edges)
		if not route.ok: continue
		var offer := Request.project(ids, route)
		result.move_areas.append(offer.area)
		result.move_costs[str(offer.area)] = offer.cost
		result.move_routes[str(offer.area)] = offer
	if not result.move_areas.is_empty(): result.move_graph = graph


# 非负权最短路。每个区域只结算一次，反向搜索可一次筛掉所有无法完成的下一站。
static func distances(graph: Dictionary, start: String, excluded: Dictionary, reverse: bool) -> Dictionary:
	var adjacency := {}
	for key in graph.nodes: adjacency[key] = []
	for key in graph.nodes:
		for edge in graph.nodes[key].edges:
			if not adjacency.has(edge.to): continue
			if reverse: adjacency[edge.to].append({"id":edge.id, "to":key, "cost":edge.cost})
			else: adjacency[key].append(edge)
	var done := {}
	var pending := {start:{"cost":0, "edges":[]}}
	while not pending.is_empty():
		var current: String = pending.keys()[0]
		for key in pending:
			if pending[key].cost < pending[current].cost: current = key
		var record: Dictionary = pending[current]
		pending.erase(current)
		done[current] = record
		for edge in adjacency[current]:
			if excluded.has(edge.to) or done.has(edge.to): continue
			var cost: int = record.cost + edge.cost
			if cost > Route.MAX_EXACT or (pending.has(edge.to) and pending[edge.to].cost <= cost): continue
			pending[edge.to] = {"cost":cost, "edges":[] if reverse else record.edges + [edge.id]}
	return done


static func choices(graph: Dictionary, path: Array, target: String) -> Array:
	var current: String = graph.start
	var visited := {current:true}
	var subtotal := 0
	for edge in path:
		current = edge.to
		visited[current] = true
		subtotal += edge.cost
	if current == target: return []
	var remaining := distances(graph, target, visited, true)
	var result := []
	for edge in graph.nodes[current].edges:
		if visited.has(edge.to) or not remaining.has(edge.to): continue
		var total := Route.adjusted_cost(subtotal + edge.cost + remaining[edge.to].cost, graph.discount)
		if total < 0 or total > graph.budget: continue
		result.append({"edge":edge, "minimum":total})
	return result
