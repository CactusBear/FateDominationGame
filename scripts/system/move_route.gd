extends RefCounted

const MAX_EXACT := 9007199254740991
const ROUTE_MODE_PLAYER := "player"
const ROUTE_MODE_AUTO := "auto"

## 只读路线。单出边沿用旧效果的断链语义，多出边不隐选一条。
static func outgoing(area: BaseMapArea) -> Array:
	if area._edges.size() > 1: return area._edges
	var target := area._linked_map_area
	if target == null or not MapData.areas.has(target): return []
	if not area._edges.is_empty() and area._edges[0].to == target._area_id: return area._edges
	return [{"id":"link/" + JSON.stringify([area._area_id,target._area_id]), "to":target._area_id}]


static func step_cost(data: Dictionary, area: BaseMapArea, edge: Dictionary) -> int:
	var discount = data.get("move_cost_discount_per_step")
	return _discounted(edge.get("cost", area._move_cost.number), discount)


# 支付会按浮点余额核对。拒绝无法精确表示的报价，避免整数溢出变成免费移动。
static func _discounted(base: Variant, discount: Variant) -> int:
	var reduction = discount.number if discount is BaseNumber else 0
	if not is_finite(base) or not is_finite(reduction) or absf(base) > MAX_EXACT or absf(reduction) > MAX_EXACT: return -1
	var result := maxi(0, int(base) - int(reduction))
	return result if result <= MAX_EXACT else -1


static func total_cost(data: Dictionary, start: BaseMapArea, subtotal: int) -> int:
	return adjusted_cost(subtotal, start_discount(data, start))


static func start_discount(data: Dictionary, start: BaseMapArea) -> int:
	var discount = data.get("move_cost_discount_from_workshop")
	if start == MapData.magic_workshop and discount is BaseNumber:
		if not is_finite(discount.number) or absf(discount.number) > MAX_EXACT: return MAX_EXACT + 1
		return int(discount.number)
	return 0


static func adjusted_cost(subtotal: int, discount: int) -> int:
	if subtotal < 0 or subtotal > MAX_EXACT or absf(discount) > MAX_EXACT: return -1
	var cost := maxi(0, subtotal - discount)
	return cost if cost <= MAX_EXACT else -1


static func by_steps(data: Dictionary, count: BaseNumber, edges: Array = []) -> Dictionary:
	if count == null or not is_finite(count.number) or floor(count.number) != count.number or count.number == 0:
		return reject("移动步数无效")
	if absf(count.number) > step_limit(): return reject("没有足够的可用连线")
	if not edges.is_empty() and edges.size() != absf(count.number): return reject("连线数与移动步数不符")
	return _walk(data, int(count.number), null, edges)


static func to_target(data: Dictionary, target: BaseMapArea, edges: Array = []) -> Dictionary:
	if target == null or not MapData.areas.has(target): return reject("移动目标不存在")
	return _walk(data, 0, target, edges)


static func step_limit() -> int:
	var configured := GameProgress.route_max_steps
	return configured if configured > 0 else maxi(0, MapData.areas.size() - 1)


static func preceding_costs(adjacency: Dictionary, suffix: Dictionary, excluded: Dictionary = {}) -> Dictionary:
	var costs := {}
	for node in adjacency:
		for edge in adjacency[node]:
			if excluded.has(edge.to) or not suffix.has(edge.to): continue
			var cost: int = edge.cost + suffix[edge.to]
			if cost <= MAX_EXACT and cost < costs.get(node, MAX_EXACT + 1): costs[node] = cost
	return costs


static func _walk(data: Dictionary, steps: int, target: BaseMapArea, requested: Array) -> Dictionary:
	var location := data.get("location") as BaseLocation
	if not SetLocation.current_map_location(location): return reject("当前位置不在战区上，无法移动")
	var area := location.get_from() as BaseMapArea
	var start := area
	var by_id := {}
	for item in MapData.areas: by_id[item._area_id] = item
	var visited := {start:true}
	var path := []
	var subtotal := 0
	var allow_revisit := GameProgress.route_max_steps > 0
	var limit := step_limit()
	while area != target or (allow_revisit and path.size() < requested.size()):
		if path.size() >= limit: return reject("移动路线超过步数上限")
		var options := outgoing(area) if steps >= 0 else incoming(area)
		if steps != 0 and requested.is_empty() and options.size() > 1:
			var declared := step_edge(options, steps < 0)
			if declared.is_empty(): return reject("请指定按步移动的连线")
			options = [declared]
		var chosen := {}
		for edge in options:
			if not requested.is_empty() and (path.size() >= requested.size() or requested[path.size()] != edge.id): continue
			if not chosen.is_empty(): return reject("存在多条路线，请指定连线")
			chosen = edge
		if chosen.is_empty() or not by_id.has(chosen.to): return reject("没有可用的移动路线")
		var next: BaseMapArea = by_id[chosen.to]
		if not allow_revisit and visited.has(next): return reject("单次移动不能重复经过同一战区")
		visited[next] = true
		if steps >= 0:
			var cost := step_cost(data, area, chosen)
			if cost < 0 or cost > MAX_EXACT - subtotal: return reject("路线费用超出范围")
			subtotal += cost
		path.append(chosen.id)
		area = next
		if steps != 0 and path.size() == absi(steps): break
	if path.is_empty() or (not requested.is_empty() and path.size() != requested.size()): return reject("移动路线与目标不匹配")
	# 负步数是沿前驱退回的效果，沿用原版零价。地图反向边按其自身正向声明收费。
	var total := total_cost(data, start, subtotal) if steps >= 0 else 0
	if total < 0: return reject("路线费用超出范围")
	return {"ok":true, "error":"", "start":start, "target":area, "edges":path, "cost":total}


static func step_edge(options: Array, reverse: bool) -> Dictionary:
	if options.size() == 1: return options[0]
	var key := "step_reverse" if reverse else "step_forward"
	var selected := {}
	for edge in options:
		if not edge.get(key, false): continue
		if not selected.is_empty(): return {}
		selected = edge
	return selected


static func incoming(area: BaseMapArea) -> Array:
	var result := []
	for other in MapData.areas:
		for edge in outgoing(other):
			if edge.to == area._area_id:
				result.append({"id":edge.id, "to":other._area_id, "step_reverse":edge.get("step_reverse", false)})
	return result


# 仅对起终点检查禁入、封锁和常规落点。效果直接指定席位仍由 SetLocation 处理。
static func landing(player_id: int, route: Dictionary, ignore_limit := false) -> Dictionary:
	if not route.ok: return route
	var target: BaseMapArea = route.target
	var locked := SetLocation.locked_area_for_move(player_id, target)
	if locked != null:
		return reject(("无法离开【%s】" if locked == route.start else "无法移动至【%s】") % locked._display_name)
	if not target._can_move_to: return reject("无法移动至【%s】" % target._display_name)
	var seat: BaseLocation = GetMoveTargetLocation.new().exec(target, ignore_limit)
	if not SetLocation.current_map_location(seat) or seat.get_from() != target:
		return reject("【%s】的常规落点已满或无效" % target._display_name)
	var result := route.duplicate()
	result.seat = seat
	return result


static func reject(message: String) -> Dictionary:
	return {"ok":false, "error":message}


## 构造当前玩家的只读路由图快照（不含本机规则对象），供预览、自动决胜与 AI 共用。
static func build_graph(data: Dictionary, start: BaseMapArea, ids = null) -> Dictionary:
	var nodes := {}
	for area in MapData.areas:
		var edges := []
		for edge in outgoing(area):
			var cost := step_cost(data, area, edge)
			if cost >= 0: edges.append({"id":edge.id, "to":edge.to, "cost":cost})
		var node := {"edges":edges}
		if ids != null: node.area = ids.id_for(area)
		nodes[area._area_id] = node
	var graph := {
		"start": start._area_id,
		"nodes": nodes,
		"discount": start_discount(data, start),
		"budget": MAX_EXACT if bool(data.get("is_magic_immune", false)) else data.magic.number,
		"route_mode": GameProgress.route_mode,
		"route_max_steps": GameProgress.route_max_steps,
	}
	if ids != null: graph.origin = ids.id_for(data.location)
	return graph


## 候选路径全序比较：先按折后实际总费用（或未折小计），再按步数，最后按稳定边 ID 序列字典序决胜。
static func better_record(a: Dictionary, b: Dictionary, discount: int = 0) -> bool:
	var ca: int = adjusted_cost(a.cost, discount) if discount > 0 else int(a.cost)
	var cb: int = adjusted_cost(b.cost, discount) if discount > 0 else int(b.cost)
	if ca != cb: return ca < cb
	var sa: int = int(a.get("steps", a.edges.size()))
	var sb: int = int(b.get("steps", b.edges.size()))
	if sa != sb: return sa < sb
	var ea: Array = a.edges
	var eb: Array = b.edges
	for i in mini(ea.size(), eb.size()):
		if ea[i] != eb[i]: return str(ea[i]) < str(eb[i])
	return ea.size() < eb.size()


## 非负权最短路，严格遵循「总费用（含起点折扣）→ 步数 → 稳定边 ID 序列」全序决胜；
## 起点折扣大于 0 时，为避免折后截断为 0 的路径丢失更短步数解，先求小计最短路，
## 再对仍可能压在折扣线内的节点做有限步数（<= 节点数 - 1）BFS 补齐最优零费短步解，不枚举全部路径。
static func shortest_paths(graph: Dictionary, start: String, excluded: Dictionary = {}, reverse: bool = false) -> Dictionary:
	var adjacency := {}
	for key in graph.nodes: adjacency[key] = []
	for key in graph.nodes:
		for edge in graph.nodes[key].edges:
			if not adjacency.has(edge.to): continue
			if reverse: adjacency[edge.to].append({"id":edge.id, "to":key, "cost":edge.cost})
			else: adjacency[key].append(edge)
	var limit: int = graph.get("route_max_steps", 0)
	if not reverse and limit > 0 and limit < graph.nodes.size() - 1:
		return _limited_paths(adjacency, start, excluded, int(graph.get("discount", 0)), limit)
	var done := {}
	var pending := {start:{"cost":0, "steps":0, "edges":[]}}
	while not pending.is_empty():
		var current: String = pending.keys()[0]
		for key in pending:
			if better_record(pending[key], pending[current], 0): current = key
		var record: Dictionary = pending[current]
		pending.erase(current)
		done[current] = record
		for edge in adjacency[current]:
			if excluded.has(edge.to) or done.has(edge.to): continue
			var cost: int = record.cost + edge.cost
			if cost > MAX_EXACT: continue
			var candidate := {"cost":cost, "steps":record.steps + 1, "edges":[] if reverse else record.edges + [edge.id]}
			if pending.has(edge.to) and not better_record(candidate, pending[edge.to], 0): continue
			pending[edge.to] = candidate
	var discount: int = 0 if reverse else int(graph.get("discount", 0))
	if discount <= 0 or discount > MAX_EXACT:
		return done
	# 起点折扣 > 0 时，任何 subtotal <= discount 的简单路径折后实付总费用均为 0。
	# 在满足小计 <= discount 的子图中，按「步数最小 → 边 ID 字典序最小」求到每个节点的最优零费简单路径。
	var max_steps: int = maxi(0, graph.nodes.size() - 1)
	var zero_best := _best_within_budget(adjacency, start, excluded, discount, max_steps)
	for key in zero_best:
		if key == start: continue
		if not done.has(key) or better_record(zero_best[key], done[key], discount):
			done[key] = zero_best[key]
	return done


static func _limited_paths(adjacency: Dictionary, start: String, excluded: Dictionary, discount: int, limit: int) -> Dictionary:
	var result := {start:{"cost":0, "steps":0, "edges":[]}}
	for target in adjacency:
		if target == start or excluded.has(target): continue
		var layers: Array[Dictionary] = [{target:0}]
		for step in limit:
			layers.append(preceding_costs(adjacency, layers.back(), excluded))
		var best_cost := MAX_EXACT + 1
		var best_steps := 0
		for step in range(1, layers.size()):
			if not layers[step].has(start): continue
			var cost := adjusted_cost(layers[step][start], discount)
			if cost < 0 or cost >= best_cost: continue
			best_cost = cost
			best_steps = step
		if best_steps == 0: continue
		var budget: int = best_cost + discount
		var subtotal := 0
		var node := start
		var edges := []
		for step in range(best_steps, 0, -1):
			var suffix := layers[step - 1]
			var chosen := {}
			for edge in adjacency[node]:
				if excluded.has(edge.to) or not suffix.has(edge.to): continue
				if subtotal + edge.cost + suffix[edge.to] > budget: continue
				if chosen.is_empty() or str(edge.id) < str(chosen.id): chosen = edge
			edges.append(chosen.id)
			subtotal += chosen.cost
			node = chosen.to
		result[target] = {"cost":subtotal, "steps":best_steps, "edges":edges}
	return result


## 在不重复节点、总小计不超过 cap 的前提下，按步数层序 DP 求每点「折后免费（subtotal <= cap）」的
## 最小步数、最小边 ID 序列简单路径。最多迭代 max_steps 层，节点每层仅保留不劣的最小小计前沿，绝不无限枚举。
static func _best_within_budget(adjacency: Dictionary, start: String, excluded: Dictionary, cap: int, max_steps: int) -> Dictionary:
	var best := {}
	var frontier := {start:[{"cost":0, "steps":0, "edges":[], "visited":{start:true}}]}
	for step_num in range(1, max_steps + 1):
		if frontier.is_empty(): break
		var next_frontier := {}
		for node in frontier:
			for state in frontier[node]:
				for edge in adjacency[node]:
					var nxt: String = edge.to
					if excluded.has(nxt) or state.visited.has(nxt): continue
					var cost: int = state.cost + edge.cost
					if cost > cap or cost > MAX_EXACT: continue
					var vis: Dictionary = state.visited.duplicate()
					vis[nxt] = true
					var cand := {"cost":cost, "steps":step_num, "edges":state.edges + [edge.id], "visited":vis}
					if not best.has(nxt) or better_record(cand, best[nxt], cap):
						best[nxt] = {"cost":cost, "steps":step_num, "edges":cand.edges}
					if not next_frontier.has(nxt): next_frontier[nxt] = []
					_insert_pareto(next_frontier[nxt], cand)
		frontier = next_frontier
	return best


## 同层同节点只保留「小计更低或边序列字典序更小」的有限前沿，避免指数爆炸。
static func _insert_pareto(bucket: Array, cand: Dictionary) -> void:
	var kept := []
	for existing in bucket:
		var ex_better_lex: bool = better_record({"cost":0, "steps":existing.steps, "edges":existing.edges}, {"cost":0, "steps":cand.steps, "edges":cand.edges}, 0)
		var ca_better_lex: bool = better_record({"cost":0, "steps":cand.steps, "edges":cand.edges}, {"cost":0, "steps":existing.steps, "edges":existing.edges}, 0)
		if existing.cost <= cand.cost and not ca_better_lex:
			return
		if cand.cost <= existing.cost and not ex_better_lex:
			continue
		kept.append(existing)
	if kept.size() >= 16:
		# 极端稠密图上限保护：只保留小计最小和字典序最小的组合
		kept.sort_custom(func(a, b): return a.cost < b.cost or (a.cost == b.cost and better_record({"cost":0, "steps":a.steps, "edges":a.edges}, {"cost":0, "steps":b.steps, "edges":b.edges}, 0)))
		if cand.cost >= kept[kept.size() - 1].cost:
			bucket.assign(kept)
			return
		kept.pop_back()
	kept.append(cand)
	bucket.assign(kept)


## 规则自动选路入口：返回从当前位置到 target 的稳定最优边 ID 序列，不可达返回空数组。
static func auto_edges(data: Dictionary, target: BaseMapArea) -> Array:
	if target == null or not MapData.areas.has(target): return []
	var loc := data.get("location") as BaseLocation
	if not SetLocation.current_map_location(loc): return []
	var start := loc.get_from() as BaseMapArea
	if start == null or start == target: return []
	var best := shortest_paths(build_graph(data, start), start._area_id, {}, false)
	return best[target._area_id].edges.duplicate() if best.has(target._area_id) else []
