extends RefCounted
class_name BaseMapArea

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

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
	ReplayChanges.track(self, "BaseMapArea.from", before, value)


func get_from():
	if _from_ref != null:
		return _from_ref.get_ref()
	return _from_value

var _locations:Array
# _area_name 保留旧卡和战报使用的兼容键，展示文本与稳定身份独立。
var _area_name:String
var _area_id:String = ""
var _display_name:String = ""
var _area_aliases:Array = []
# 定义中的出边只保存标识和费用，不用强引用把环形地图连成引用环。
var _edges:Array = []

func matches_reference(value:String) -> bool:
	return value != "" and (value == _area_id or value == _area_name or _area_aliases.has(value))

var _events:Array = []
# 以下数值字段对局中会被效果整个换掉：写入口自带上报（D90.19-97），写法与 MapData/GameProgress 的属性一致。
var _score:BaseNumber:
	set(value):
		var before = _score
		_score = value
		ReplayChanges.track(self, "BaseMapArea._score", before, value)
var _score_need_win:bool = true
var _printed_score:BaseNumber
var _buffs:Array = []
# 旧卡读取的单步目标。通过弱引用保留原接口，双向边不会互相保活。
var _linked_ref:WeakRef
var _linked_map_area:BaseMapArea:
	get: return _linked_ref.get_ref() if _linked_ref != null else null
	set(value):
		var before = _linked_ref.get_ref() if _linked_ref != null else null
		_linked_ref = weakref(value) if value != null else null
		ReplayChanges.track(self, "BaseMapArea._linked_map_area", before, value)
var _move_cost:BaseNumber:
	set(value):
		var before = _move_cost
		_move_cost = value
		ReplayChanges.track(self, "BaseMapArea._move_cost", before, value)
var _printed_move_cost:BaseNumber
var _can_move_to:bool = true:
	set(value):
		var before = _can_move_to
		_can_move_to = value
		ReplayChanges.track(self, "BaseMapArea._can_move_to", before, value)
#_can_move_to 的印刷基线：null 表示从未被效果改动过。
#局势牌(封区类)进场时由 SetMapAreaCanMoveTo 记下原值，弃置时按基线还原
var _printed_can_move_to:
	set(value):
		var before = _printed_can_move_to
		_printed_can_move_to = value
		ReplayChanges.track(self, "BaseMapArea._printed_can_move_to", before, value)
#该战区在前哨阶段是否接受常规部署。默认 false：缺声明就不给行为——
#所有战区一视同仁地"看起来能部署"会把侦察区这种只作先锋席的战区也算进去
var _can_deploy:bool = false
#在该战区部署获得魔力时的"来源名"，供 cannot_gain_magic_from_<来源> 这类限制查询。
#默认空串＝没有来源限制；数字与限制都由数据声明，规则代码不写死"工房"或"workshop"
var _magic_source:String = ""
#本回合对这个战场胜负的改写，由 set_battle_result 写入、战斗结算读取后清空：
#{"mode": "replace"/"add"/"losers_only", "winners": [玩家id]}。空字典表示按常规比威力
var _battle_override:Dictionary = {}:
	set(value):
		var before = _battle_override
		_battle_override = value
		ReplayChanges.track(self, "BaseMapArea._battle_override", before, value)

# 模板、回放占位和运行期实例共用，只有建区操作把完整实例发布到本局。
func _init(area_name:String, score:BaseNumber = null, move_cost:BaseNumber = null, linked_map_area:BaseMapArea = null):
	_area_name = area_name
	_display_name = area_name
	_score = score.clone_value(null) if score != null else BaseNumber.new(0)
	_printed_score = _score.clone_value(null)
	_linked_map_area = linked_map_area
	_move_cost = move_cost.clone_value(null) if move_cost != null else BaseNumber.new(0)
	_printed_move_cost = _move_cost.clone_value(null)


func set_map_area_score_need_win(T_or_F:bool):
	_score_need_win = T_or_F

func set_map_area_locations(locations:Array):
	_locations = locations
