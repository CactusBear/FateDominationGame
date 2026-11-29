extends RefCounted

# 仅供权威调用方：actor 与真人名单必须来自认证后的房间，排除 AI/观战。
# 每次投票、取消及消费 ready 之前，调用方须用当前权威绑定调用 check_bindings；
# 身份/席位一发生变化也须立即调用它。status() 本身不会读取房间。
# generation 须为当前对局的不复用标识；模块不鉴权、不保存、不执行退出。
var _state:String = "idle"
var _agreed:Array = []
var _bindings:Dictionary = {}
var _generation:String = ""
var _vote_id:String = ""

func start(generation:String, initiator:int, bindings:Dictionary) -> Dictionary:
	if _state in ["pending", "ready"] or generation.is_empty() or bindings.is_empty() or not bindings.has(initiator): return {"ok":false}
	var seats:Dictionary = {}
	for member in bindings:
		var row = bindings[member]
		if not member is int or member <= 0 or not row is Dictionary or row.size() != 2 or not row.get("identity") is String or not row.get("seats") is Array or row.seats.is_empty(): return {"ok":false}
		for seat in row.seats:
			if not seat is int or seat < 0 or seats.has(seat): return {"ok":false}
			seats[seat] = true
	var random:PackedByteArray = Crypto.new().generate_random_bytes(32)
	if random.size() != 32: return {"ok":false}
	_generation = generation
	_vote_id = random.hex_encode()
	_bindings = bindings.duplicate(true)
	_agreed = [initiator]
	_state = "ready" if bindings.size() == 1 else "pending"
	return {"ok":true}

func respond(generation:String, vote_id:String, actor:int, agree:bool) -> bool:
	if _state != "pending" or generation != _generation or vote_id != _vote_id or not _bindings.has(actor) or _agreed.has(actor): return false
	if not agree:
		_state = "cancelled"
		return true
	_agreed.append(actor)
	if _agreed.size() == _bindings.size(): _state = "ready"
	return true

func cancel(generation:String, vote_id:String, actor:int) -> bool:
	if _state not in ["pending", "ready"] or generation != _generation or vote_id != _vote_id or not _bindings.has(actor): return false
	_state = "cancelled"
	return true

func check_bindings(generation:String, bindings:Dictionary) -> bool:
	if _state not in ["pending", "ready"]: return false
	if generation != _generation or bindings != _bindings:
		_state = "cancelled"
		return false
	return true

func status() -> Dictionary:
	return {"state":_state,"vote_id":_vote_id,"agreed":_agreed.duplicate()}
