extends RefCounted
class_name BaseObject

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

#公共复制规则归字段所属类型维护，派生类复用。
func copy_clone_fields(cloned, context) -> void:
	cloned.from = from
	cloned._name = _name
	cloned._shown_name = _shown_name
	cloned.tags = context.copy_value(tags)
	cloned._zoom_kind = _zoom_kind
	cloned._zoom_kinds = context.copy_value(_zoom_kinds)
	cloned._values = context.copy_value(_values)
	cloned._alias_names = _alias_names.duplicate()


#游戏对象是纯数据，不进场景树，所以用RefCounted而不是Node，
#否则每个对象都会成为无人释放的孤立节点

#所属对象(卡牌的御主、效果的卡牌等)。所有者反过来也持有本对象(_effects等)，
#两边都用强引用就会形成循环引用，RefCounted永远不释放，所以这里存弱引用。
#外部照常用 obj.from 读写，弱引用由下面的setter/getter透明处理
var from : set = set_from, get = get_from
var _from_ref:WeakRef
#非Object的from(如id、字符串)没法做弱引用，直接存
var _from_value
#这个对象的展示图属于哪一类：card/avatar/token（取值见 LoadHelper.ZOOM_KINDS）。
#由 JSON 里紧跟图片路径的 zoom_kind 声明，空串表示未声明——UI 据此不给放大。
#放在最基类：卡、御主、从者、buff 都要被展示，各子类无需重复定义
var _zoom_kind:String = ""
#多图对象(御主同时有头像/御主卡/令咒卡)按图片字段各记一档：{图片字段名:分类}。
#UI 展示某张图时用 get_zoom_kind(该图片字段) 取，取不到再回退到 _zoom_kind
var _zoom_kinds:Dictionary = {}


#取某张展示图的放大分类。img_field 传该图在 JSON/运行时的字段名（如 "_header_img"）；
#不传则取对象默认分类。返回空串表示未声明，UI 不应给它放大
func get_zoom_kind(img_field:String = "") -> String:
	if img_field != "" and _zoom_kinds.has(img_field):
		return str(_zoom_kinds[img_field])
	return _zoom_kind


func set_from(value):
	var before = get_from()
	if value is Object:
		_from_ref = weakref(value)
		_from_value = null
	else:
		_from_ref = null
		_from_value = value
	ReplayChanges.track(self, "BaseObject.from", before, value)


func get_from():
	if _from_ref != null:
		return _from_ref.get_ref()
	return _from_value


# 对局中会被改名（edit_card_name / edit_effect_name）：写入口自带上报（D90.19-102），写法与 A/B 批属性一致。
var _name:String:
	set(value):
		var before = _name
		_name = value
		ReplayChanges.track(self, "BaseObject._name", before, value)
#用于界面显示的名称，为空时回退到_name
var _shown_name:String
var tags:Array
var tag:Dictionary = {
	"tag_name" : "",
	"from" : -1
}

var numbers:Array#[BaseNumber]
#对象上的命名数据：计数（灵力、经验、羽、宝具使用次数……存 BaseNumber）与声明值（御主性别等）。
#名字由卡牌数据自己起（JSON 的 values），引擎不认识任何一个名字；
#读写用 get_property(对象, "_values") + get_dictionary_value / set_dictionary_value 组合
var _values:Dictionary = {}
#"同时名为/视为"的别名。按名字查找的查询在比对 _name 之外也比对这里，
#别名由数据或效果写入，不从显示名推断
var _alias_names:Array = []
#本对象上各效果自带的数字，{效果名 : [BaseNumber]}。
#下标只在单个效果内部有意义，所以增删效果不会让已有的引用错位
var effect_numbers:Dictionary#{String : Array}

#RefCounted在没人引用时自动释放，所以del()只需把对象从各登记表里摘掉
func del():
	_detach_from_tables(true, true)

# 摘「未发布对象」：构造出来又被拒绝/回滚的对象。只摘两张总表，不碰登记（效果池、玩家自带效果）。
# 对象若还没有出生条目（记录器不认识它），录像里本来就没有它，只摘表、不记删除（D83）。
func discard_unpublished():
	_detach_from_tables(false, false)

# 先摘后删（2026-11-01 订正 D83）：先注销登记、摘两张总表并各自上报，最后才写删除条目。
# 删除条目让编号退出已知集合；之后再上报的容器若还引用它，记录器判「引用未知对象」并停录。
# 原位置 = 摘表前在 对象总表/效果总表/效果登记表 的下标（只作记载，读档靠前面的补丁还原成员）。
# always_record=true：不论记录器认不认识都记（del 的既有行为）；false：只记录器已认识的对象才记。
# unregister=true：同时注销效果登记（del）；false：不碰登记（discard_unpublished）。
func _detach_from_tables(always_record:bool, unregister:bool) -> void:
	var recorder = ReplayChanges.active()
	var record:bool = recorder != null and (always_record or recorder.object_id_known(self))
	var positions:Array = [GameData.objects.find(self), -1, -1]
	if self is BaseEffect:
		positions[1] = GameData.effects.find(self)
		positions[2] = EffectManager.effect_pool.find(self)
		if unregister:
			EffectManager.unregister_effect(self)
	if positions[0] >= 0:
		GameData.objects.erase(self)
		ReplayChanges.track_container(GameData.objects)
	if positions[1] >= 0:
		GameData.effects.erase(self)
		ReplayChanges.track_container(GameData.effects)
	if record:
		# 执行现场（待决队列等）只在边界统一核对（D90.19-73）；注销已从里面摘掉了本对象，
		# 趁编号还有效先核对一次，否则步末核对时旧值引用已删编号。
		EffectManager.report_execution_scene()
		ReplayChanges.record_deleted(self, positions)

func add_object():
	# 加入总表即出生（D52.4）；字段值在步末统一拍，构造后的赋值也能收到。
	GameData.objects.append(self)
	if ReplayChanges.active() != null:
		ReplayChanges.register_object(self)
		# 出生先于总表变化：出生条目里这个对象已有编号，内容变化才引用得到（D83）
		ReplayChanges.track_container(GameData.objects)

func set_numbers(nums:Array):
	var before:Array = numbers
	numbers = nums
	ReplayChanges.track(self, "BaseObject.numbers", before, nums)

#按名字比对时统一走这里：本名或任一别名相同都算同名
func has_name(object_name:String) -> bool:
	return _name == object_name or _alias_names.has(object_name)

func get_shown_name() -> String:
	if _shown_name == "":
		return _name
	return _shown_name


#按效果名+下标取出本对象上某个效果自带的数字，取不到返回null
func get_effect_number(effect_name:String, index:int = 0):
	if !effect_numbers.has(effect_name):
		return null
	var nums = effect_numbers[effect_name] as Array
	if index < 0 or index >= nums.size():
		return null
	return nums[index]

const MASTER_TAG = "master_tag"
const SERVANT_TAG = "servant_tag"
const SKILL_TAG = "skill_tag"
const ATTACK_TAG = "attack_tag"
const EFFECT_TAG = "effect_tag"
const SITUATION_TAG = "situation_tag"
const EVENT_TAG = "event_tag"
const BUFF_TAG = "buff_tag"
const OTHERS_TAG = "others_tag"
