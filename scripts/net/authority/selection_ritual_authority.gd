extends RefCounted

## 联机选人仪式权威状态机（仅主机持有）：
## 严格四阶段：dice（全员掷骰决序）-> master（按骰子顺位轮流选主，不可同选）-> summon（从者召唤）-> ready（可开局）。
## 严格保证：协议视图只使用字符串键，从者归属仅向对应控制者下发；全 AI 局自动完成并进入 ready。

var _dice_round := 0
var _dice_targets: Dictionary = {}
var _dice_started: Dictionary = {}
var _turn_order: Array = []
var _pick_order: Array = []
var _summon_ready: Dictionary = {}
var _adopted := false

func reset(rules, controllers: Dictionary) -> bool:
	_adopted = false
	_summon_ready.clear()
	_dice_round = 0
	_dice_targets.clear()
	_dice_started.clear()
	_turn_order.clear()
	_pick_order.clear()
	for seat in controllers:
		if int(controllers[seat]) == 0:
			_summon_ready[int(seat)] = true
	return _start_dice(rules, controllers)

## 单机选人界面已走完仪式，导入结果直接标记为 ready。
func mark_adopted(rules, controllers: Dictionary) -> void:
	_adopted = true
	_dice_round = 1
	_dice_targets.clear()
	_dice_started.clear()
	_summon_ready.clear()
	_turn_order = rules.get_initial_order().duplicate() if rules != null else []
	_pick_order = _build_pick_order(_turn_order, controllers)
	for seat in controllers:
		var s := int(seat)
		_dice_started[s] = true
		_summon_ready[s] = true

func stage_of(rules, controllers: Dictionary) -> String:
	if _adopted:
		return "ready"
	if rules == null or controllers.is_empty():
		return "dice"
	if _pick_order.is_empty():
		return "dice"
	if not rules.is_complete():
		return "master"
	if _summon_ready.size() < controllers.size():
		return "summon"
	return "ready"

func is_ready(rules, controllers: Dictionary) -> bool:
	return stage_of(rules, controllers) == "ready"

func current_picker_seat(rules) -> int:
	if rules == null or _pick_order.is_empty() or rules.is_complete():
		return -1
	for seat_var in _pick_order:
		var seat := int(seat_var)
		if not rules.assignments.has(seat):
			return seat
	return -1

func can_choose_master(sender: int, seat: int, rules, controllers: Dictionary) -> String:
	if rules == null or sender <= 0 or int(controllers.get(seat, -1)) != sender:
		return "不能操作该座位"
	if _pick_order.is_empty():
		return "请先完成掷骰决序"
	if rules.is_complete():
		return "御主选择已完成"
	if rules.assignments.has(seat):
		return "该座位已完成御主选择，不可重复更改"
	var picker := current_picker_seat(rules)
	if picker != seat:
		return "尚未轮到你的顺位，请等待前一位玩家选择"
	return ""

func request_dice_roll(sender: int, seat: int, rules, controllers: Dictionary) -> bool:
	if rules == null or sender <= 0 or _dice_round <= 0 or not _pick_order.is_empty():
		return false
	if int(controllers.get(seat, -1)) != sender or _dice_started.has(seat):
		return false
	_dice_started[seat] = true
	return _finalize_order_if_ready(rules, controllers)

func advance_ai_picks(rules, controllers: Dictionary) -> bool:
	if rules == null or _pick_order.is_empty() or rules.is_complete():
		return true
	var bot := DummyBot.new()
	while not rules.is_complete():
		var seat := current_picker_seat(rules)
		if seat < 0 or int(controllers.get(seat, -1)) != 0:
			break
		var master = bot.pick_master(rules, seat)
		if master == null or not rules.choose_master(seat, master):
			return false
	if rules.is_complete():
		for seat in controllers:
			if int(controllers[seat]) == 0:
				_summon_ready[int(seat)] = true
	return true

func on_master_picked(rules, controllers: Dictionary) -> bool:
	return advance_ai_picks(rules, controllers)

func mark_summon_ready(sender: int, rules, controllers: Dictionary) -> bool:
	if rules == null or _pick_order.is_empty() or not rules.is_complete() or sender <= 0:
		return false
	var owned := false
	for seat in controllers:
		if int(controllers[seat]) == sender:
			_summon_ready[int(seat)] = true
			owned = true
	return owned

func build_view(sender: int, rules, controllers: Dictionary) -> Dictionary:
	var stage := stage_of(rules, controllers)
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
		"pick_order": _pick_order.duplicate(),
		"current_picker": current_picker_seat(rules),
		"summon_ready": ready_list,
		"my_servant": my_servant,
		"dice": {
			"round_id": _dice_round,
			"started": started_list,
			"targets": targets_str,
			"order": _turn_order.duplicate(),
		},
	}

func _start_dice(rules, controllers: Dictionary) -> bool:
	if controllers.is_empty():
		return false
	_dice_round = 1
	_dice_targets.clear()
	_dice_started.clear()
	_turn_order.clear()
	_pick_order.clear()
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
	return _finalize_order_if_ready(rules, controllers)

func _build_pick_order(order: Array, controllers: Dictionary) -> Array:
	var humans: Array = []
	var bots: Array = []
	for seat_var in order:
		var seat := int(seat_var)
		if int(controllers.get(seat, 0)) != 0:
			humans.append(seat)
		else:
			bots.append(seat)
	humans.append_array(bots)
	return humans

func _finalize_order_if_ready(rules, controllers: Dictionary) -> bool:
	if _dice_started.size() < controllers.size():
		return true
	var ordered: Array = controllers.keys()
	ordered.sort_custom(func(a, b):
		var va := int(_dice_targets.get(int(a), 0))
		var vb := int(_dice_targets.get(int(b), 0))
		return va > vb if va != vb else int(a) < int(b)
	)
	_turn_order = ordered
	_pick_order = _build_pick_order(_turn_order, controllers)
	if rules != null and rules.has_method("override_initial_order"):
		rules.override_initial_order(_turn_order)
	return advance_ai_picks(rules, controllers)
