extends RefCounted

## 权威只投影本座位的边价和可落点。前端逐段试走不需要读取本机规则对象。
const Route = preload("res://scripts/system/move_route.gd")
const Request = preload("res://scripts/match/move_request.gd")

static func populate(result: Dictionary, ids: NetIds, seat: int, data: Dictionary, context: SessionContext) -> void:
	var start := AreaActionRules.current_area(data)
	if start == null or not SetLocation.current_map_location(data.location): return
	var graph := Route.build_graph(data, start, ids)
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


# 复用到目标的稳定最短路（总费用含起点折扣 → 步数 → 稳定边 ID 序列）。
static func distances(graph: Dictionary, start: String, excluded: Dictionary, reverse: bool) -> Dictionary:
	return Route.shortest_paths(graph, start, excluded, reverse)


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
