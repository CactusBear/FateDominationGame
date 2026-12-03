extends RefCounted

## 联机选人后的从者召唤与 3D 掷骰决序权威状态机（仅主机持有）。
## 严格保证：协议视图只使用字符串键，从者归属仅向对应控制者下发。

var _summon_ready: Dictionary = {}
var _dice_round := 0
var _dice_targets: Dictionary = {}
var _dice_started: Dictionary = {}
var _dice_order: Array = []

func reset(controllers: Dictionary) -> void:
	_summon_ready.clear()
	_dice_round = 0
	_dice_targets.clear()
	_dice_started.clear()
	_dice_order.clear()
	for seat in controllers:
		if int(controllers[seat]) == 0:
			_summon_ready[int(seat)] = true

func on_selection_updated(rules, controllers: Dictionary) -> void:
	if rules == null or not rules.is_complete():
		return
	for seat in controllers:
		if int(controllers[seat]) == 0:
			_summon_ready[int(seat)] = true
	_try_enter_dice(rules, controllers)

func mark_summon_ready(sender: int, rules, controllers: Dictionary) -> bool:
	if rules == null or not rules.is_complete() or sender <= 0:
		return false
	var owned := false
	for seat in controllers:
		if int(controllers[seat]) == sender:
			_summon_ready[int(seat)] = true
			owned = true
	if not owned:
		return false
	_try_enter_dice(rules, controllers)
	return true

func request_dice_roll(sender: int, seat: int, rules, controllers: Dictionary) -> bool:
	if rules == null or not rules.is_complete() or sender <= 0:
		return false
	if _dice_round <= 0:
		return false
	if int(controllers.get(seat, -1)) != sender or _dice_started.has(seat):
		return false
	_dice_started[seat] = true
	_finalize_order_if_ready(rules, controllers)
	return true

func build_view(sender: int, rules, controllers: Dictionary) -> Dictionary:
	var stage := "master"
	if rules != null and rules.is_complete():
		stage = "dice" if _dice_round > 0 else "summon"
	var ready_list: Array = []
	for seat in controllers:
		if _summon_ready.has(int(seat)):
			ready_list.append(int(seat))
	ready_list.sort()
	var my_servant: Dictionary = {}
	if rules != null and rules.is_complete() and sender > 0:
		for seat in controllers:
			if int(controllers[seat]) == sender and rules.assignments.has(seat):
				var sv = rules.assignments[seat].get("servant", null)
				if sv != null:
					my_servant = {
						"seat": int(seat),
						"name": str(sv._name),
						"shown_name": str(sv.get_shown_name()),
						"servant_class": str(sv._servant_class),
					}
					break
	var started_list: Array = []
	for seat in _dice_started:
		started_list.append(int(seat))
	started_list.sort()
	var targets_str: Dictionary = {}
	if _dice_round > 0:
		for seat in _dice_targets:
			targets_str[str(seat)] = int(_dice_targets[seat])
	return {
		"stage": stage,
		"summon_ready": ready_list,
		"my_servant": my_servant,
		"dice": {
			"round_id": _dice_round,
			"started": started_list,
			"targets": targets_str,
			"order": _dice_order.duplicate(),
		},
	}

func _try_enter_dice(rules, controllers: Dictionary) -> void:
	if _dice_round > 0 or controllers.is_empty():
		return
	if _summon_ready.size() < controllers.size():
		return
	_dice_round = 1
	_dice_targets.clear()
	_dice_started.clear()
	_dice_order.clear()
	var pool: Array = []
	for face_val in range(10):
		pool.append(face_val)
	var shuffler := ShuffleArray.new()
	if shuffler.can_shuffle():
		shuffler.exec(pool)
	else:
		pool.shuffle()
	var seat_ids: Array = controllers.keys()
	seat_ids.sort()
	var overflow := 10
	for seat_var in seat_ids:
		var seat := int(seat_var)
		if not pool.is_empty():
			_dice_targets[seat] = int(pool.pop_front())
		else:
			_dice_targets[seat] = overflow
			overflow += 1
		if int(controllers[seat]) == 0:
			_dice_started[seat] = true
	_finalize_order_if_ready(rules, controllers)

func _finalize_order_if_ready(rules, controllers: Dictionary) -> void:
	if _dice_started.size() < controllers.size():
		return
	var ordered: Array = controllers.keys()
	ordered.sort_custom(func(a, b):
		var va := int(_dice_targets.get(int(a), 0))
		var vb := int(_dice_targets.get(int(b), 0))
		return va > vb if va != vb else int(a) < int(b)
	)
	_dice_order = ordered
	if rules != null and rules.has_method("override_initial_order"):
		rules.override_initial_order(_dice_order)
