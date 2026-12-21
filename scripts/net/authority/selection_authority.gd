class_name MatchSelectionAuthority
extends RefCounted

const RitualAuthority = preload("res://scripts/net/authority/selection_ritual_authority.gd")

## 仅主机持有规则对象和隐藏分配。连接为 0 的座位才是 AI。
var rules
var controllers: Dictionary = {}
var error: String = ""
var _masters: Dictionary = {}
var _ritual = RitualAuthority.new()

func setup(mode, seats: Dictionary, masters: Array, servants: Array, config: Dictionary) -> bool:
	if not is_instance_of(mode, preload("res://scripts/selection/selection_mode.gd")) or seats.is_empty():
		return _reject("选人规则或座位无效")
	for id in seats:
		if not id is int or id < 0 or not seats[id] is int or seats[id] < 0:
			return _reject("座位控制声明无效")
	var named: Dictionary = {}
	for master in masters:
		if named.has(master._name):
			return _reject("御主模板标识重复")
		named[master._name] = master
	if not mode.setup(seats.keys(), masters, servants, config):
		return _reject(mode.error)
	rules = mode
	controllers = seats.duplicate()
	_masters = named
	if not _ritual.reset(rules, controllers):
		return _reject("初始化掷骰或 AI 选人失败")
	return true

## 接收一份已经选完的结果（本机单机局：选人界面已用同一套规则选完）。
## 只收规则对象与座位归属两样数据，不重复选人；座位必须与规则里的玩家编号一一对应。
func adopt(mode, seats: Dictionary) -> bool:
	if not is_instance_of(mode, preload("res://scripts/selection/selection_mode.gd")) or seats.is_empty():
		return _reject("选人规则或座位无效")
	if not mode.is_complete():
		return _reject("选人尚未完成")
	for id in seats:
		if not id is int or id < 0 or not seats[id] is int or seats[id] < 0:
			return _reject("座位控制声明无效")
	var seat_ids: Array = seats.keys()
	var player_ids: Array = mode.player_ids.duplicate()
	seat_ids.sort()
	player_ids.sort()
	if seat_ids != player_ids:
		return _reject("座位与选人结果的玩家不一致")
	rules = mode
	controllers = seats.duplicate()
	_ritual.mark_adopted(rules, controllers)
	return true

func is_ready_to_start() -> bool:
	return rules != null and rules.is_complete() and _ritual.is_ready(rules, controllers)

func choose(sender: int, seat: int, master_name: String) -> bool:
	var reason := _ritual.can_choose_master(sender, seat, rules, controllers)
	if not reason.is_empty():
		return _reject(reason)
	if not _masters.has(master_name):
		return _reject("御主不可选择")
	var picked = _masters[master_name]
	for other_seat in rules.assignments:
		if int(other_seat) != seat and rules.assignments[other_seat].get("master") == picked:
			return _reject("该御主已被其他玩家选择")
	if not rules.choose_master(seat, picked):
		return _reject("御主不可选择")
	if not _ritual.on_master_picked(rules, controllers):
		return _reject("AI 顺延选择御主失败")
	return true

func mark_summon_ready(sender: int) -> bool:
	if not _ritual.mark_summon_ready(sender, rules, controllers):
		return _reject("当前不能提交召唤完成")
	return true

func roll_dice(sender: int, seat: int) -> bool:
	if not _ritual.request_dice_roll(sender, seat, rules, controllers):
		return _reject("当前不能掷骰")
	return true

func view_for(sender: int) -> Dictionary:
	var view := {"seats": [], "choices": [], "selected": [], "complete": false, "ready": false, "ritual": {}}
	if rules == null:
		return view
	view.complete = rules.is_complete()
	view.ready = is_ready_to_start()
	var ritual := _ritual.build_view(sender, rules, controllers)
	var stage := str(ritual.get("stage", "dice"))
	var current_picker := int(ritual.get("current_picker", -1))
	for seat in controllers:
		if rules.assignments.has(seat):
			view.selected.append({"seat": seat, "master": str(rules.assignments[seat].master._name)})
		if sender > 0 and controllers[seat] == sender:
			view.seats.append(seat)
			if stage == "master" and int(seat) == current_picker:
				for master in rules.available_masters(seat):
					view.choices.append({"seat": seat, "name": str(master._name), "label": str(master.get_shown_name())})
	view.ritual = ritual
	return view

func _reject(reason: String) -> bool:
	error = reason
	return false
