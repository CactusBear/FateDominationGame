extends RefCounted

## 字段读写函数登记。字段号由本档的编号字典给出（开局初始表扫描生成、随档保存），
## 不再 preload 固定编号表：同名的保存声明在本局拿到什么号，写回就用什么号。
## 写入优先走对象现有的 setter；数组原地替换内容以保留其他持有者的同一引用。
## 回放写回期间记录器未安装，setter 里的 track 不会产生新变化。
const Schema = preload("res://scripts/match/replay_state_schema.gd")
const ContainerCodec = preload("res://scripts/match/replay_container_codec.gd")

## 对象自己就是宿主、没有专用写入口的字段：写回直接写属性（数组原地换内容）。
## 守卫探针据此区分「专用写入口」与「直接写属性」，所以放成常量供外部只读引用。
const SIMPLE_FIELDS: Dictionary = {
	"BaseObject._name": "_name",
	"BaseObject._shown_name": "_shown_name",
	"BaseObject.tags": "tags",
	"BaseObject._values": "_values",
	"BaseObject._alias_names": "_alias_names",
	"BaseObject.effect_numbers": "effect_numbers",
	"BaseEffect._allow_while_concealed": "_allow_while_concealed",
	"BaseEffect._source_bound": "_source_bound",
	"BaseEffect._expire_time_points": "_expire_time_points",
	"BaseEffect._power_query": "_power_query",
	"BaseEffect._time_points_require_all": "_time_points_require_all",
	"BaseEffect._once_per_game": "_once_per_game",
	"BaseEffect._is_manual": "_is_manual",
	"BaseCard._attributes": "_attributes",
	"BaseCard._keywords": "_keywords",
	"BaseCard._attached_cards": "_attached_cards",
	"BaseCard._face_index": "_face_index",
	"BaseHandCard._cost": "_cost",
	"BaseHandCard._power": "_power",
	"BaseHandCard._modification_history": "_modification_history",
	"BaseLocation._players": "_players",
	# 地图区/席位/局势牌数值字段（D90.19-98）：经对象自己的属性写入口写回。
	"BaseMapArea.from": "from",
	"BaseMapArea._score": "_score",
	"BaseMapArea._move_cost": "_move_cost",
	"BaseMapArea._linked_map_area": "_linked_map_area",
	"BaseMapArea._can_move_to": "_can_move_to",
	"BaseMapArea._printed_can_move_to": "_printed_can_move_to",
	"BaseMapArea._battle_override": "_battle_override",
	"BaseLocation.from": "from",
	"BaseLocation._magic": "_magic",
	"BaseLocation._benefit": "_benefit",
	"BaseLocation._pl_num_limit": "_pl_num_limit",
	"BaseLocation._printed_pl_num_limit": "_printed_pl_num_limit",
	"BaseSituation._magic": "_magic",
}

## strict=true（生产读档）：字典声明了的类型，其写回器字段必须都有号。
## 号按字典里的位置给出，少一条就整体错位；缺项一次报全，调用方据此拒绝读档。
static func register_all(applier, dictionaries: Dictionary = {}, strict: bool = false) -> bool:
	var ids: Dictionary = _index(dictionaries)
	var simple: Dictionary = SIMPLE_FIELDS
	# 走专用入口的字段：明暗用 setter，曾暴露只写字段（写回不得反向改明暗）。
	var setters: Dictionary = {
		"BaseObject.numbers": [func(o): return o.numbers, func(o, v): o.set_numbers(v); return true],
		"BaseEffect._using_numbers": [func(o): return o._using_numbers, func(o, v): o.set_using_numbers(v); return true],
		"BaseCard._effects": [func(o): return o._effects, func(o, v): o.set_effects(v); return true],
		"BaseMaster._effects": [func(o): return o._effects, func(o, v): o.set_effects(v); return true],
		"BaseServant._effects": [func(o): return o._effects, func(o, v): o.set_effects(v); return true],
		"BaseBuff._effects": [func(o): return o._effects, func(o, v): o.set_effects(v); return true],
		"BaseObject.from": [func(o): return o.get_from(), func(o, v): o.set_from(v); return true],
		"BaseCard._is_concealed": [func(o): return o._is_concealed, func(o, v): o.set_concealed(v); return true],
		"BaseCard._is_revealed": [func(o): return o._is_revealed, func(o, v): o._is_revealed = v; return true],
		"BaseHandCard._is_activating": [func(o): return o._is_activating, func(o, v): o.set_if_activating(v); return true],
		"BaseHandCard._is_closed": [func(o): return o._is_closed, func(o, v): o.set_closed(v); return true],
		"BaseNumber.number": [func(o): return o.number, func(o, v): o.number = v; return true],
		"BaseBuff._buff_level": [func(o): return o._buff_level, func(o, v): o.set_buff_level(v); return true],
		"BaseBuff._is_active": [func(o): return o._is_active, func(o, v): o.set_active(bool(v)); return true],
		"BaseEffect._need_activate": [func(o): return o._need_activate, func(o, v): o.set_need_activate(v); return true],
		"BaseEffect._remove_after_trigger": [func(o): return o._remove_after_trigger, func(o, v): o.set_remove_after_trigger(v); return true],
		"BaseEffect._trigger_time_points": [func(o): return o._trigger_time_points, func(o, v): o.set_trigger_time_points(v); return true],
		"BaseEffect._self_vars": [func(o): return o._self_vars, func(o, v): o.set_self_vars(v); return true],
		"BaseEffect._event_player_id": [func(o): return o._event_player_id, func(o, v): o.set_event_player_id(v); return true],
		"BaseEffect._trigger_player_id": [func(o): return o._trigger_player_id, func(o, v): o.set_trigger_player_id(v); return true],
		"TimePointChecker.time_point_library": [func(o): return o.time_point_library, func(o, v): o.restore_shadow_library(v); return true],
		"EffectManager.time_point_id": [func(o): return o.time_point_id, func(o, v): o.time_point_id = v; return true],
		# 效果的选择记录与时点（D90.19-100）：生产代码整个换引用（effect._selected_players = picked），
		# 记下的新值是新容器的号，写回必须同样换引用；不能走 _assign 对数组的原地换内容，否则写后态对不上号。
		"BaseEffect._options": [func(o): return o._options, func(o, v): o._options = v; return true],
		"BaseEffect._time_points": [func(o): return o._time_points, func(o, v): o._time_points = v; return true],
		"BaseEffect._chosen_selection": [func(o): return o._chosen_selection, func(o, v): o._chosen_selection = v; return true],
		"BaseEffect._option_use_counts": [func(o): return o._option_use_counts, func(o, v): o._option_use_counts = v; return true],
		"BaseEffect._option_quantities": [func(o): return o._option_quantities, func(o, v): o._option_quantities = v; return true],
		"BaseEffect._selected_cards": [func(o): return o._selected_cards, func(o, v): o._selected_cards = v; return true],
		"BaseEffect._selected_location": [func(o): return o._selected_location, func(o, v): o._selected_location = v; return true],
		"BaseEffect._selected_players": [func(o): return o._selected_players, func(o, v): o._selected_players = v; return true],
		"BaseEffect._selected_player": [func(o): return o._selected_player, func(o, v): o._selected_player = v; return true],
	}
	# 先按 strict 口径查缺项，再登记：拒绝时一个字段也不注册。
	if strict:
		var missing: String = _missing_writers(simple, setters, dictionaries, ids)
		if not missing.is_empty():
			applier.error = "写回器需要的字段号在字典里缺失: " + missing
			return false
	for name in simple:
		var key: String = name
		var field: String = simple[name]
		if not _register(applier, ids, key, func(o): return o.get(field), func(o, v): return _assign(o, field, v)):
			return false
	for name in setters:
		if not _register(applier, ids, name, setters[name][0], setters[name][1]):
			return false
	# 事实枚举里的事实对象只由「增」行带出，没有单独写回器。
	applier.set_fact_writer(func(fact):
		return GameLog.restore_fact(fact))
	# 删除核类型：与记录器写类型名同一口径（对象 Schema.object_type、容器只分数组/字典，D90.19-91）。
	applier.set_type_reader(func(value):
		return Schema.object_type(value) if value is Object else ContainerCodec.type_name(value))
	# 倒写里的事实：收回日志最后一条；收回前核对日志末尾（D90.19-92）。
	applier.set_fact_retractor(func(fact): return GameLog.retract_fact(fact),
		func(facts): return GameLog.fact_tail_matches(facts))
	for name in ids:
		var host: String = name.get_slice(".", 0)
		# 效果管理器执行现场字段（D90.19-73/78）：走属性 setter 写回宿主存储；已有专用写入口的（time_point_id）不重复登记。
		if host == "EffectManager" and not setters.has(name):
			var field: String = name.trim_prefix(host + ".")
			if not applier.register_field(ids[name], func(o): return o.get(field), func(o, v): return _set_progress(o, field, v)):
				return false
			continue
		if host != "GameProgress" and host != "MapData":
			continue
		var key: String = name.trim_prefix(host + ".")
		# 走属性 setter，也就是 GameProgress._write_progress / MapData._write_deck 统一写入口。
		if not applier.register_field(ids[name], func(o): return o.get(key), func(o, v): return _set_progress(o, key, v)):
			return false
	return true

## strict 口径的缺项：字典 types 里有的类型（含继承），其写回器字段都必须拿到号。
static func _missing_writers(simple: Dictionary, setters: Dictionary, dictionaries: Dictionary, ids: Dictionary) -> String:
	var types: Array = dictionaries.get("types", [])
	var missing: String = ""
	for name in simple.keys() + setters.keys():
		if ids.has(name):
			continue
		var owner: String = str(name).get_slice(".", 0)
		for type_name in types:
			if Schema.inherits_type(str(type_name), owner):
				missing += ("、" if not missing.is_empty() else "") + str(name)
				break
	return missing

static func _index(dictionaries: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var fields: Array = dictionaries.get("fields", []) if dictionaries is Dictionary else []
	for index in fields.size():
		var declaration = fields[index]
		if declaration is Array and declaration.size() >= 3:
			result[str(declaration[0]) + "." + str(declaration[1])] = index + 1
	return result

static func _register(applier, ids: Dictionary, name: String, reader: Callable, writer: Callable) -> bool:
	if not ids.has(name):
		return true
	return applier.register_field(int(ids[name]), reader, writer)

static func _assign(target, field: String, value) -> bool:
	var current = target.get(field)
	if current is Array and value is Array:
		current.clear()
		current.append_array(value)
		return true
	target.set(field, value)
	return true

static func _set_progress(progress: Object, key: String, value) -> bool:
	progress.set(key, value)
	return true
