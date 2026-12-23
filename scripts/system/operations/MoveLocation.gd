class_name MoveLocation
extends RefCounted

const Route = preload("res://scripts/system/move_route.gd")

# 效果可免费移动。付费入口在落位前另行核对交战状态和余额。
func exec(move_num:BaseNumber, player_id:int = -1, ignore_limit:bool = false, context:Variant = null, edges:Array = []):
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context): return null
	var resolved:Dictionary = RegisterObjectEffects.resolved_player_id(player_id, context)
	if not resolved.ok: return null
	var origin := SetLocation.capture_location_origin(resolved.id, context)
	if origin.is_empty(): return null
	var route := Route.by_steps(origin.player, move_num, edges)
	return place(origin, route, ignore_limit)


# 报价和落位消费同一个原图与目标。SetLocation 仍在写入前独立核验两端。
static func place(origin: Dictionary, route: Dictionary, ignore_limit: bool):
	var location: BaseLocation = origin.player.get("location")
	if not SetLocation.location_origin_is_current(origin, location): return null
	var quote := Route.landing(origin.id, route, ignore_limit)
	if not quote.ok:
		EffectManager.push_message(quote.error, origin.id)
		return null
	if location == null or location.get_from() != quote.start: return null
	var placed := SetLocation.new().exec(quote.seat, origin.id, true, ignore_limit, true, origin.context)
	if not SetLocation.location_origin_is_current(origin, quote.seat if placed else location): return null
	if not placed:
		EffectManager.push_message("无法在【%s】落位" % quote.target._display_name, origin.id)
		return null
	return BaseNumber.new(quote.cost)


static func compute_route_cost(player_data:Dictionary, move_num:BaseNumber) -> Variant:
	return Route.by_steps(player_data, move_num).get("cost")
