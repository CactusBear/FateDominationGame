extends RefCounted

const KEY := "ai_attempt_checkpoint"

static func valid(point) -> bool:
	if not point is Dictionary or (point.size() != 2 and point.size() != 3) or not point.get("scope") is String or not point.get("ids") is Array: return false
	if point.size() == 3:
		if not point.has("move_scope") or not point.move_scope is String: return false
		if not point.move_scope.is_empty() and not _valid_scope(point.move_scope): return false
	var scope:String = point.scope
	if scope.is_empty():
		if not point.ids.is_empty(): return false
	elif not _valid_scope(scope):
		return false
	var seen := {}
	for id in point.ids:
		if not id is int or id <= 0 or seen.has(id): return false
		seen[id] = true
	return true

static func _valid_scope(scope:String) -> bool:
	var a:int = scope.find(":")
	var b:int = scope.rfind(":")
	if a < 1 or b <= a: return false
	for n in [scope.left(a), scope.substr(b + 1)]:
		if not n.is_valid_int() or str(n.to_int()) != n: return false
	return true

static func capture(known:Callable) -> Dictionary:
	var state:Dictionary = DummyBot.replay_attempts()
	var point := {"scope":state.scope,"ids":[]}
	var move_scope:String = str(state.get("move_scope", ""))
	if not move_scope.is_empty(): point["move_scope"] = move_scope
	for effect in state.attempted:
		if not effect is BaseEffect: return {}
		point.ids.append(known.call(effect))
	return point if valid(point) else {}

static func install(point:Dictionary, bindings:Dictionary) -> bool:
	if not valid(point): return false
	var effects:Array = []
	for id in point.ids:
		var effect = bindings.get(id)
		if not effect is BaseEffect or effects.has(effect): return false
		effects.append(effect)
	return DummyBot.write_replay_attempts({"scope":point.scope,"attempted":effects,"move_scope":str(point.get("move_scope", ""))})
