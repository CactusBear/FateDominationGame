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
	_ritual.reset(controllers)
	var bot := DummyBot.new()
	for id in controllers:
		if controllers[id] == 0:
			var master = bot.pick_master(rules, id)
			if master == null or not rules.choose_master(id, master):
				return _reject("AI 无法选择御主")
	_ritual.on_selection_updated(rules, controllers)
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
	return true

func choose(sender: int, seat: int, master_name: String) -> bool:
	if rules == null or sender <= 0 or controllers.get(seat, -1) != sender:
		return _reject("不能操作该座位")
	if not _masters.has(master_name) or not rules.choose_master(seat, _masters[master_name]):
		return _reject("御主不可选择")
	_ritual.on_selection_updated(rules, controllers)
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
	var view := {"seats": [], "choices": [], "selected": [], "complete": false, "ritual": {}}
	if rules == null:
		return view
	view.complete = rules.is_complete()
	for seat in controllers:
		if rules.assignments.has(seat):
			view.selected.append({"seat": seat, "master": str(rules.assignments[seat].master._name)})
		if sender > 0 and controllers[seat] == sender:
			view.seats.append(seat)
			for master in rules.available_masters(seat):
				view.choices.append({"seat": seat, "name": str(master._name), "label": str(master.get_shown_name())})
	view.ritual = _ritual.build_view(sender, rules, controllers)
	return view

func _reject(reason: String) -> bool:
	error = reason
	return false
