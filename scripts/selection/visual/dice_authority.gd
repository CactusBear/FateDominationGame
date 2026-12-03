extends RefCounted

## 掷骰决序状态机：支持任意人数（常规 ≤10 人 D10 无重复点数；极端 >10 人时降级按索引不重复分配）。

signal roll_authorized(player_id: int)
signal order_ready(order: Array)

var round_id := 0
var players: Dictionary = {}
var target_values: Dictionary = {}
var started: Dictionary = {}
var completed: Dictionary = {}

func begin_round(entries: Array, preset_targets: Dictionary = {}) -> bool:
	var ids: Dictionary = {}
	for entry in entries:
		if not entry is Dictionary or not entry.has("player_id"):
			return false
		var pid := int(entry.player_id)
		if ids.has(pid):
			return false
		ids[pid] = entry.duplicate(true)
	if ids.is_empty():
		return false
	players = ids
	started.clear()
	completed.clear()
	target_values.clear()
	round_id += 1
	var used_vals: Dictionary = {}
	for pid in players:
		if preset_targets.has(pid):
			var v := int(preset_targets[pid])
			target_values[pid] = v
			used_vals[v] = true
	var pool: Array = []
	for face_val in range(10):
		if not used_vals.has(face_val):
			pool.append(face_val)
	var shuffler := ShuffleArray.new()
	if shuffler.can_shuffle():
		shuffler.exec(pool)
	else:
		pool.shuffle()
	var overflow := 10
	for pid in players:
		if target_values.has(pid):
			continue
		if not pool.is_empty():
			target_values[pid] = int(pool.pop_front())
		else:
			while used_vals.has(overflow):
				overflow += 1
			target_values[pid] = overflow
			used_vals[overflow] = true
	return true

func request_roll(player_id: int, expected_round: int = -1) -> bool:
	if expected_round >= 0 and expected_round != round_id:
		return false
	if not players.has(player_id) or started.has(player_id):
		return false
	started[player_id] = true
	roll_authorized.emit(player_id)
	return true

func finish_roll(player_id: int, measured_face: int) -> bool:
	if not started.has(player_id) or completed.has(player_id):
		return false
	completed[player_id] = measured_face
	if completed.size() == players.size():
		order_ready.emit(get_order())
	return true

func get_target_value(player_id: int) -> int:
	return int(target_values.get(player_id, 0))

func get_order() -> Array:
	var result: Array = completed.keys()
	result.sort_custom(func(a, b):
		var va := int(completed[a])
		var vb := int(completed[b])
		return va > vb if va != vb else int(a) < int(b)
	)
	return result

func public_snapshot() -> Dictionary:
	return {
		"round_id": round_id,
		"started": started.keys(),
		"completed": completed.duplicate(),
		"targets": target_values.duplicate(),
		"order": get_order() if completed.size() == players.size() else [],
	}
