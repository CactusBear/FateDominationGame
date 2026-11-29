extends RefCounted

## 效果管理器执行现场的统一上报（D59.1 统一入口、D90.19-73/75/78）：只做「与上次比、变了就记」这一件事。
## 字段名单是数据（FIELDS），宿主由调用方传入；本模块不认识任何规则。
## 值里带本局凭据的 _waiting_origins、_paused_runs、_queued_time_point_batches、_pending_location_choice、
## _pending_player_choice 不在名单里（D58.3 凭据不入档）。
const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const Schema = preload("res://scripts/match/replay_state_schema.gd")

const FIELDS:Array = ["activating_eff", "decision_queue", "activation_pool", "waiting_effect",
	"waiting_selection", "_waiting_selection_option", "_pending_selection_choice", "waiting_location", "waiting_players",
	"matched_time_points", "resolved_effects", "closed_time_points", "countered_funcs", "is_running",
	"_pending_choices", "pending_actions", "settled_phase_windows"]
## 嵌套容器向下检查的层数上限：调用方可改，不在逻辑里写死。
static var nest_limit:int = 8
## 上次核对时各字段指向的值（只存引用）；容器内容的上次值由记录器自己的基线持有。
static var _last:Dictionary = {}
static var _recorder = null

## 录制器装上的那一刻调用：记下各字段当前指向，作为比对起点，不写任何记录。
static func begin_from(host:Object) -> void:
	_recorder = ReplayChanges.active()
	_last = {}
	var state:Dictionary = host.publication_backing()
	for name in FIELDS:
		_last[name] = state[name]

## 步结束前调用：字段改指向记一条字段变化；容器（含嵌套容器）原地改动交给记录器按内容比对。
static func report(host:Object) -> void:
	var recorder = ReplayChanges.active()
	if recorder == null or not recorder.enabled: return
	if not is_same(recorder, _recorder): begin_from(host)
	var state:Dictionary = host.publication_backing()
	var owner:String = Schema.object_type(host)
	for name in FIELDS:
		var value = state[name]
		var last = _last.get(name)
		var container:bool = value is Array or value is Dictionary
		# 从未编过号的容器（运行期字段的初值）第一次出现时整份作为出生记下。
		if not is_same(last, value) or (container and not recorder.value_known(value)):
			ReplayChanges.track(host, owner + "." + name, last, value)
		if container: _report_nested(value, 0)
		_last[name] = value

## 撤回用：上次核对时各字段的指向（只读副本）。
static func last_values() -> Dictionary:
	return _last.duplicate()

static func _report_nested(container, depth:int) -> void:
	if depth > nest_limit: return
	ReplayChanges.track_container(container)
	var items:Array = container if container is Array else (container as Dictionary).values()
	for item in items:
		if item is Array or item is Dictionary: _report_nested(item, depth + 1)
