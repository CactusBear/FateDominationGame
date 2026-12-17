extends RefCounted
class_name BaseLocation

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

func clone_data(context):
	var cloned = BaseLocation.new(context.copy(_magic), context.copy(_benefit), _pl_num_limit, _will_move_to, _can_deploy)
	cloned.from = from
	cloned._printed_magic = context.copy(_printed_magic)
	cloned._printed_benefit = context.copy(_printed_benefit)
	cloned._printed_pl_num_limit = _printed_pl_num_limit
	cloned._players = []
	cloned._placed_cards = context.copy(_placed_cards)
	return cloned


#所属对象。所有者反过来也持有本对象，用强引用会形成循环引用，所以存弱引用
var from : set = set_from, get = get_from
var _from_ref:WeakRef
var _from_value


func set_from(value):
	var before = get_from()
	if value is Object:
		_from_ref = weakref(value)
		_from_value = null
	else:
		_from_ref = null
		_from_value = value
	ReplayChanges.track(self, "BaseLocation.from", before, value)


func get_from():
	if _from_ref != null:
		return _from_ref.get_ref()
	return _from_value

var _players:Array
# 以下数值字段对局中会被效果改写：写入口自带上报（D90.19-97）。
var _magic:BaseNumber:
	set(value):
		var before = _magic
		_magic = value
		ReplayChanges.track(self, "BaseLocation._magic", before, value)
var _printed_magic:BaseNumber
var _benefit:BaseNumber:
	set(value):
		var before = _benefit
		_benefit = value
		ReplayChanges.track(self, "BaseLocation._benefit", before, value)
var _printed_benefit:BaseNumber
var _pl_num_limit:int:
	set(value):
		var before = _pl_num_limit
		_pl_num_limit = value
		ReplayChanges.track(self, "BaseLocation._pl_num_limit", before, value)
#_pl_num_limit 的印刷基线：null 表示从未被效果改动过。
#限员类局势牌进场时由 SetLocationPlNumLimit 记下原值，弃置时按基线还原
var _printed_pl_num_limit:
	set(value):
		var before = _printed_pl_num_limit
		_printed_pl_num_limit = value
		ReplayChanges.track(self, "BaseLocation._printed_pl_num_limit", before, value)
var _will_move_to:bool
#这个点位能不能被"常规部署"选中。默认可以；额外席位声明 false 时，
#常规部署进不去（容量仍可为 -1 表示不限人数），只有效果直接落位才进得去。
#常规移动是否可达由 _will_move_to 单独决定，两者语义不同
var _can_deploy:bool
#放在这个位置上的物件（标记、锚、线索……）。放入/取出用 add_to_array / remove_from_array
var _placed_cards:Array = []

func _init(magic:BaseNumber = null, benefit:BaseNumber = null, pl_num_limit:int = 1, will_move_to:bool = false, can_deploy:bool = true):
	_magic = magic.clone_value(null) if magic != null else BaseNumber.new(0)
	_printed_magic = _magic.clone_value(null)
	_benefit = benefit.clone_value(null) if benefit != null else BaseNumber.new(0)
	_printed_benefit = _benefit.clone_value(null)
	_pl_num_limit = pl_num_limit
	_will_move_to = will_move_to
	_can_deploy = can_deploy
