extends RefCounted

# 客机只提交会话编号、边 ID 及确认时的报价。真实对象只在本机权威内解析。
static func project(ids: NetIds, quote: Dictionary) -> Dictionary:
	return {"area":ids.id_for(quote.target), "origin":ids.id_for(quote.origin),
		"landing":ids.id_for(quote.seat), "edges":quote.edges.duplicate(), "cost":quote.cost}


static func resolve(ids: NetIds, seat: int, args: Dictionary, context: SessionContext) -> Dictionary:
	const Route = preload("res://scripts/system/move_route.gd")
	if args.size() != 5 or not args.get("area") is int or not args.get("origin") is int \
			or not args.get("landing") is int or not args.get("cost") is int or not args.get("edges") is Array:
		return Route.reject("需要确认移动起点、目标、落点、路线和费用")
	if args.edges.is_empty() or args.edges.size() >= MapData.areas.size(): return Route.reject("移动路线长度无效")
	for edge in args.edges:
		if not edge is String or edge.is_empty(): return Route.reject("移动连线标识无效")
	var target := ids.object_for(args.area) as BaseMapArea
	if target == null: return Route.reject("移动目标不存在")
	var quote := AreaActionRules.move_quote(seat, target, context, args.edges)
	if not quote.ok: return quote
	if project(ids, quote) != args: return Route.reject("移动报价已过期，请重新选择路线")
	# 录制器将对象编码为档内引用，不把本次连接的数字当作持久身份。
	return {"ok":true, "intent":{"origin":quote.origin, "target":target, "landing":quote.seat,
		"edges":quote.edges, "cost":quote.cost}}
