extends RefCounted

const MAX_EXACT := 9007199254740991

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
	if absf(count.number) >= MapData.areas.size(): return reject("没有足够的可用连线")
	if not edges.is_empty() and edges.size() != absf(count.number): return reject("连线数与移动步数不符")
	return _walk(data, int(count.number), null, edges)


static func to_target(data: Dictionary, target: BaseMapArea, edges: Array = []) -> Dictionary:
	if target == null or not MapData.areas.has(target): return reject("移动目标不存在")
	return _walk(data, 0, target, edges)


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
	while area != target:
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
		if visited.has(next): return reject("单次移动不能重复经过同一战区")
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
