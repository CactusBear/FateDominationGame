extends RefCounted

## 单机组合根：同一录制器贯穿选人后的开局、战板驱动和读档续录。
const Replay = preload("res://scripts/match/match_replay.gd")
const RuleRandom = preload("res://scripts/match/rule_random.gd")
const Seats = preload("res://scripts/match/seat_controller.gd")

var replay = Replay.new()
var error:String = ""
## 本会话正在写的存档文件路径（.fatesave）。
var path:String = ""
var _active:bool = false

## selection 是完成了真实随机选人的原对象；不重新抽取、不从消费口签发来源。
func begin_selected(target:String, selection, runtime_guard:Dictionary = {}, maintenance:Callable = Callable()) -> bool:
	error = ""
	if _active:
		error = "单机会话已启动"
		return false
	if selection == null or not selection.has_method("is_complete") or not selection.is_complete():
		error = "选人尚未完成"
		return false
	var players:Array = selection.player_ids.duplicate()
	var selected:Dictionary = selection.get_assignments()
	var order:Array = selection.get_initial_order()
	if not players.has(GameData.player_id) or not GameStart.validate_assignments(players, selected):
		error = "选人阵容或本地座位无效"
		return false
	var random:Dictionary = RuleRandom.snapshot()
	if not RuleRandom._valid_record(random):
		error = "选人后的随机流无效"
		return false
	var names:Dictionary = {}
	var kinds:Dictionary = {}
	for id in players:
		names[id] = {"master":str(selected[id].master._name), "servant":str(selected[id].servant._name)}
		kinds[id] = Seats.LOCAL if id == GameData.player_id else Seats.AI
	if not replay.begin(target, players, int(random.seed), names, order, runtime_guard, kinds, maintenance, random):
		error = replay.error
		return false
	path = target
	_active = true
	return true

## 保留原档；续写进入新文件，恢复状态与停点来自同一个 MatchReplay。
func load_and_resume(source:String, target:String, maintenance:Callable = Callable()) -> bool:
	error = ""
	if _active:
		error = "单机会话已启动"
		return false
	if not replay.load_initial_and_resume(source, target, maintenance):
		error = replay.error
		return false
	path = target
	_active = true
	return true

## 仍由录制器决定能否安全结束；失败不伪装成保存成功。
func close() -> bool:
	if not _active:
		error = "单机会话未启动"
		return false
	if not replay.close():
		error = replay.error
		return false
	replay.release()
	_active = false
	return true
