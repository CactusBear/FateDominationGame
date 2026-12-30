extends BaseObject
class_name BaseEffect

# 运行期来源句柄只由可信工厂显式绑定；模板与未绑定外来对象保持不可执行。
# 不从 current_token() 补票，也不把成员、费用或规则状态塞进效果来源。
var _runtime_context:SessionContext = null


# 可信工厂在先调用 SessionGeneration.bind_origin(self, token, origin) 后使用。
# 本入口再次核对服务登记与 context identity，避免仅凭同形句柄或可变字段洗票。
# 已绑定对象不可被换成另一会话；换局后的旧 context 只能拒绝。
func bind_runtime_context(context:Variant) -> bool:
	if not context is SessionContext:
		return false
	var context_status:Dictionary = SessionGeneration.validate_context(context)
	if not context_status.get("ok", false):
		return false
	var origin_status:Dictionary = SessionGeneration.origin_of(self)
	if not origin_status.get("ok", false):
		return false
	var registered_context = origin_status.get("context")
	if registered_context == null or not is_same(registered_context, context):
		return false
	if _runtime_context != null:
		return is_same(_runtime_context, context) and SessionGeneration.validate_context(_runtime_context).get("ok", false)
	_runtime_context = context as SessionContext
	return true


# 纯读取：模板/未绑定对象返回 null；绝不查询 current_token() 或创建绑定。
func runtime_context() -> SessionContext:
	return _runtime_context


# 统一来源门的局部只读结果；消费方必须把失败当来源拒绝而不是条件不命中。
func runtime_source_status() -> Dictionary:
	if _runtime_context == null:
		return {"ok":false, "reason":&"unbound_origin"}
	return SessionGeneration.validate_context(_runtime_context)

func clone_data(context):
	var cloned = BaseEffect.new(_name, _time_points.duplicate(), _priority, _is_pure_passive, _is_residue, false)
	# 登记会同步录制出生，必须先继承来源才能与原效果共用组号。
	cloned._runtime_context = _runtime_context
	cloned._register_effect_object()
	var born: Dictionary = cloned.declared_field_values()
	copy_clone_fields(cloned, context)
	cloned._need_activate = _need_activate
	cloned._allow_while_concealed = _allow_while_concealed
	cloned._reveal_source_on_effect = _reveal_source_on_effect
	cloned._activation_prompt = _activation_prompt
	cloned._source_bound = _source_bound
	cloned._expire_time_points.assign(_expire_time_points)
	cloned._time_points_require_all = _time_points_require_all
	cloned._cost = context.copy_value(_cost)
	cloned.set_numbers(context.copy_value(numbers))
	cloned.set_using_numbers(cloned.numbers)
	cloned._funcs.assign(context.copy(_funcs))
	ReplayChanges.track_container(cloned._funcs)
	cloned._power_query.assign(_power_query.duplicate(true))
	cloned._max_choices = _max_choices
	cloned._max_total_uses = _max_total_uses
	cloned._reset_counts_each_round = _reset_counts_each_round
	cloned._consumes_source_resource = _consumes_source_resource
	cloned.set_remove_after_trigger(_remove_after_trigger)
	cloned._selected_location = null
	cloned._selected_players = []
	cloned._selected_player = -1
	for opt in _options:
		if opt is Dictionary:
			var copied:Dictionary = context.copy_value(opt)
			copied["funcs"] = context.copy(opt.get("funcs", []))
			if opt.has("activation_requirements"):
				var copied_requirements:Array = []
				for requirement in opt.get("activation_requirements", []):
					if requirement is Dictionary:
						copied_requirements.append({
							"message": str(requirement.get("message", "")),
							"funcs": context.copy(requirement.get("funcs", []))
						})
				copied["activation_requirements"] = copied_requirements
			cloned._options.append(copied)
	cloned._once_per_game = _once_per_game
	cloned._is_manual = _is_manual
	cloned._disabled = _disabled
	#选择、用量、触发上下文沿用构造默认值；原所属对象的数字索引不变。
	cloned.report_declared_fields(born)
	return cloned

var _power_query:Array = []
# 选择记录与时点：对局中会被整个换掉，写入口自带上报（D90.19-100）；原地改由写入现场补 track_container。
var _time_points:Array: #[String]
	set(value):
		var before = _time_points
		_time_points = value
		ReplayChanges.track(self, "BaseEffect._time_points", before, value)
#时点匹配模式：false(默认)=命中任一时点即触发；true=必须同时命中_time_points里的全部时点。
#AND模式用于"两个时点同时成立才算"的规则，例如宝石魔术的高潮版要求
#"高潮回合(self_climax)"且"正处于自己的行动阶段(self_action_phase)"，
#单写一个时点都表达不了，写两个又会被OR语义放宽成"任一满足"
var _time_points_require_all:bool = false
var _funcs:Array#[BaseFunc]
var _is_pure_passive:bool = false
var _reveal_source_on_effect: bool = true
var _activation_prompt: String = "auto"
# 只响应自身作为时点来源的效果，由卡牌数据声明；独立监听不设置此项。
var _source_bound:bool = false
# 未命中目标时点、但命中这里声明的任一时点时注销；空数组表示永久等待。
var _expire_time_points:Array = []
var _need_activate:bool = true
# 仅事件明暗许可：缺省暗置不结算；显式允许也不绕过其他状态与来源门。
var _allow_while_concealed:bool = false
var _is_residue:bool = false
var _self_vars:Array
var _priority:int
var _using_numbers:Array
var _cost = null
#每局限一次：声明后该效果本局只触发一次，判断依据是游戏日志里的效果触发记录
var _once_per_game:bool = false
#手动发动：声明后不由时点自动询问，只由玩家在它自己声明的时点里主动发动(如令咒)。
#time_points 在这类效果上表达的是"允许发动的时机窗口"，而不是自动触发时机
var _is_manual:bool = false
#被禁用的效果不结算（"不能再发动"、选项被封锁）。用 set_property 打开/关闭，不删效果
var _disabled:bool = false
#选项分支：{"shown_option_name":String, "funcs":Array[BaseFunc],
#  "max_uses":int(单个选项在本次重置周期内最多能用几次，-1不限，默认-1),
#  "quantity_range":[min,max](可选。声明后玩家选中该项时还需额外选一个范围内的数量)}。
#非空时结算走_chosen_selection里选中的各分支funcs，而不是_funcs
var _options:Array = []
#这一次提交(一次呼出/一次弹窗)最多能选几项：1=单选(默认)，>1=多选，-1=不限数量随便选几个
var _max_choices:int = 1
#跨多次呼出累计的用量上限(次数加总)，-1表示不限(默认)——用于"本回合/本周期总计至多用Y次"，
#与_max_choices是两个不同维度：_max_choices管这一次选几个，_max_total_uses管很多次呼出加起来最多几次
var _max_total_uses:int = -1
#玩家提交的选择：{选项下标:int -> 本次用了几次:int}。单选/简单多选时每项的次数都是1，
#"同一选项一次提交里连用多次"也走这同一个字典，只是次数>1
var _chosen_selection:Dictionary = {}:
	set(value):
		var before = _chosen_selection
		_chosen_selection = value
		ReplayChanges.track(self, "BaseEffect._chosen_selection", before, value)
#{选项下标:本次重置周期内累计已用次数}。配合_max_total_uses/选项自己的max_uses做限制；
#是否重置由_reset_counts_each_round决定，不重置就是全局永久计数
var _option_use_counts:Dictionary = {}:
	set(value):
		var before = _option_use_counts
		_option_use_counts = value
		ReplayChanges.track(self, "BaseEffect._option_use_counts", before, value)
#{选项下标:玩家为该选项额外选择的数量}。选项声明quantity_range时才会有值，
#供效果的funcs后续通过{"option_quantity_index":i}占位符取用(留给具体func实现时读取)
var _option_quantities:Dictionary = {}:
	set(value):
		var before = _option_quantities
		_option_quantities = value
		ReplayChanges.track(self, "BaseEffect._option_quantities", before, value)
#是否在每回合开始时(ROUND_START_RESET)自动清空_option_use_counts/_option_quantities。
#默认false=不重置(全局永久上限)；宝石这类"每回合限额"的效果需要声明为true
var _reset_counts_each_round:bool = false
#是否在选中生效时消耗来源对象(effect.from)的_buff_level层数(duck-typed，不限定BaseBuff)。
#层数不足时对应选项不可选；多个效果共享同一个from对象时天然共享同一份资源池
var _consumes_source_resource:bool = false
# 延迟/一次性监听效果在首次实际结算后自动从效果池移除，避免后续同类时点重复执行。
var _remove_after_trigger:bool = false
#玩家为"需要挑牌"的选项实际选中的牌（运行期状态，由 EffectManager.submit_card_selection 写入）。
#选项上的声明写在 option 的 select_cards 里；效果链想读这些牌，用现成的
#get_activating_eff + get_property("_selected_cards") 即可，不必为选牌单开一个 operation
var _selected_cards:Array = []:
	set(value):
		var before = _selected_cards
		_selected_cards = value
		ReplayChanges.track(self, "BaseEffect._selected_cards", before, value)
# 选项级 select_location 的提交结果；效果 funcs 通过 get_property 读取。
var _selected_location:BaseLocation = null:
	set(value):
		var before = _selected_location
		_selected_location = value
		ReplayChanges.track(self, "BaseEffect._selected_location", before, value)
# 选项级 select_players 的提交结果（玩家id数组）。只选一名时同时写 _selected_player，
# 让效果链不必为了"取第0个"再引入一个下标 operation：
# get_activating_eff + get_property("_selected_player") 就能直接把目标喂给任意 func 的玩家参数位
var _selected_players:Array = []:
	set(value):
		var before = _selected_players
		_selected_players = value
		ReplayChanges.track(self, "BaseEffect._selected_players", before, value)
var _selected_player:int = -1:
	set(value):
		var before = _selected_player
		_selected_player = value
		ReplayChanges.track(self, "BaseEffect._selected_player", before, value)
#激活瞬间的触发上下文快照。start_effect会清空各玩家的动态时点，所以要在清空前记下来
var _trigger_player_id:int = -1
# 时点当事人与能力持有者不同；收集时快照，等待输入期间不会串到后续事件。
var _event_player_id:int = -1
var _trigger_time_points:Array


func _init(effect_name:String, time_points:Array, priority:int = -1, is_pure_passive:bool = false, is_residue:bool = false, register_object:bool = true):
	_name = effect_name
	_time_points = time_points
	_funcs = []
	_priority = priority
	_is_pure_passive = is_pure_passive
	_is_residue = is_residue

	if register_object:
		_register_effect_object()

func _register_effect_object() -> void:
	super.add_object()
	GameData.effects.append(self)
	ReplayChanges.track_container(GameData.effects)


#是否是选项类效果(单选/多选/数量选择)：有选项时UI要弹选项列表，不是普通的确认/放弃二选一
func has_options() -> bool:
	return !_options.is_empty()


#是否允许一次提交里用超过1次(次数加总>1)：max_choices != 1
func allows_multi_choice() -> bool:
	return _max_choices != 1


#记录某个选项玩家额外选择的数量(如"弃置1-3张"里选中的具体张数)，供funcs后续读取
func set_option_quantity(option_index:int, quantity:int) -> void:
	_option_quantities[option_index] = quantity
	ReplayChanges.track_container(_option_quantities)


func has_option_quantity(option_index:int) -> bool:
	return _option_quantities.has(option_index)


func get_option_quantity(option_index:int) -> int:
	return _option_quantities.get(option_index, 0) as int


#按选中的选择字典取要结算的funcs：次数>1的选项，其funcs重复追加相应次数。
#只读查询：选择规则唯一实现在效果自身，EffectManager 的旧入口转发到这里。
func get_chosen_funcs() -> Array:
	var result:Array = []
	for idx in _chosen_selection.keys():
		if !(idx is int) or idx < 0 or idx >= _options.size():
			continue
		var count:int = _chosen_selection[idx] as int
		var opt_funcs:Array = _options[idx].get("funcs", [])
		#空分支不管次数多大都不产生函数：直接跳过，避免按次数空转。
		if opt_funcs.is_empty(): continue
		for i in range(count):
			result.append_array(opt_funcs)
	return result


#把效果自带的数字按效果名登记到所属对象上，供外部效果按"效果名+下标"寻址。
#from和numbers都要先赋值，所以由加载方在两者就绪后调用
func register_numbers_to_source():
	if !(from is BaseObject):
		return
	var _from = from as BaseObject
	_from.effect_numbers[_name] = numbers
	ReplayChanges.track_container(_from.effect_numbers)



func edit_effect_name(effect_name:String):
	_name = effect_name
	
func edit_time_points(add_time_points:Array = [], del_time_points:Array = [], set_time_points:Array = [""]):
	if set_time_points != [""]:
		_time_points = set_time_points
	_time_points.append_array(add_time_points)
	for del in del_time_points:
		var i = _time_points.find(del)
		if i != -1:
			_time_points.pop_at(i)
	ReplayChanges.track_container(_time_points)

func edit_funcs(add_funcs:Array = [], set_funcs:Array = []):
	var before:Array = _funcs
	if set_funcs != []:
		_funcs = set_funcs
	_funcs.append_array(add_funcs)
	ReplayChanges.track(self, "BaseEffect._funcs", before, _funcs, "array")


func add_func(_func:BaseFunc):
	var before:Array = _funcs
	_funcs.append(_func)
	ReplayChanges.track(self, "BaseEffect._funcs", before, _funcs, "array")

func del_func(_func:BaseFunc):
	var before:Array = _funcs
	var i = _funcs.find(_func)
	while i != -1:
		_funcs.remove_at(i)
		i = _funcs.find(_func)
	ReplayChanges.track(self, "BaseEffect._funcs", before, _funcs, "array")

## 触发玩家快照的唯一写入口：写入后立即上报（与 BaseBuff.set_buff_level 同一做法）。
## 加载器在构造后才赋的声明字段：出生条目拍的是构造那一刻的默认值，读档要靠这里补报。
## 取值与上报各列一遍字段名（守卫按字面量识别上报点）；新增「构造后才赋」的字段两处都要加。
func declared_field_values() -> Dictionary:
	return {
		"_need_activate": _need_activate, "_allow_while_concealed": _allow_while_concealed,
		"_source_bound": _source_bound, "_expire_time_points": _expire_time_points.duplicate(),
		"_power_query": _power_query.duplicate(true), "_time_points_require_all": _time_points_require_all,
		"_once_per_game": _once_per_game, "_is_manual": _is_manual,
		"_shown_name": _shown_name,
	}


## before 是 declared_field_values() 在赋值前取的快照；只上报真变了的字段。
func report_declared_fields(before: Dictionary) -> void:
	var now: Dictionary = declared_field_values()
	if now["_need_activate"] != before["_need_activate"]:
		ReplayChanges.track(self, "BaseEffect._need_activate", before["_need_activate"], now["_need_activate"], "bool")
	if now["_allow_while_concealed"] != before["_allow_while_concealed"]:
		ReplayChanges.track(self, "BaseEffect._allow_while_concealed", before["_allow_while_concealed"], now["_allow_while_concealed"], "bool")
	if now["_source_bound"] != before["_source_bound"]:
		ReplayChanges.track(self, "BaseEffect._source_bound", before["_source_bound"], now["_source_bound"], "bool")
	if now["_expire_time_points"] != before["_expire_time_points"]:
		ReplayChanges.track_container(_expire_time_points)
	if now["_power_query"] != before["_power_query"]:
		ReplayChanges.track_container(_power_query)
	if now["_time_points_require_all"] != before["_time_points_require_all"]:
		ReplayChanges.track(self, "BaseEffect._time_points_require_all", before["_time_points_require_all"], now["_time_points_require_all"], "bool")
	if now["_once_per_game"] != before["_once_per_game"]:
		ReplayChanges.track(self, "BaseEffect._once_per_game", before["_once_per_game"], now["_once_per_game"], "bool")
	if now["_is_manual"] != before["_is_manual"]:
		ReplayChanges.track(self, "BaseEffect._is_manual", before["_is_manual"], now["_is_manual"], "bool")
	if now["_shown_name"] != before["_shown_name"]:
		ReplayChanges.track(self, "BaseObject._shown_name", before["_shown_name"], now["_shown_name"], "string")


func set_using_numbers(value:Array) -> void:
	var before:Array = _using_numbers
	_using_numbers = value
	ReplayChanges.track(self, "BaseEffect._using_numbers", before, value)

func set_trigger_time_points(value:Array) -> void:
	var before:Array = _trigger_time_points
	_trigger_time_points = value
	ReplayChanges.track(self, "BaseEffect._trigger_time_points", before, value, "array")

func set_self_vars(value:Array) -> void:
	var before:Array = _self_vars
	_self_vars = value
	ReplayChanges.track(self, "BaseEffect._self_vars", before, value, "array")

func set_event_player_id(value:int) -> void:
	var before:int = _event_player_id
	_event_player_id = value
	ReplayChanges.track(self, "BaseEffect._event_player_id", before, value, "int")

func set_trigger_player_id(value:int) -> void:
	var before:int = _trigger_player_id
	_trigger_player_id = value
	ReplayChanges.track(self, "BaseEffect._trigger_player_id", before, value, "int")

func set_passive(T_or_F:bool):
	_is_pure_passive = T_or_F

func set_need_activate(T_or_F:bool):
	var before:bool = _need_activate
	_need_activate = T_or_F
	ReplayChanges.track(self, "BaseEffect._need_activate", before, T_or_F, "bool")

func set_remove_after_trigger(value:bool) -> void:
	var before:bool = _remove_after_trigger
	_remove_after_trigger = value
	ReplayChanges.track(self, "BaseEffect._remove_after_trigger", before, value, "bool")

func set_is_residue(T_or_F:bool):
	_is_residue = T_or_F
