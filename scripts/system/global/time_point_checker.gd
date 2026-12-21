extends Node

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

#时点表的维护者：负责把时点写进全局时点库，
#写完后交给EffectManager去检查效果池。它自己不再做任何效果筛选。


func _init() -> void:
	set_meta(&"replay_publication_backing", {"time_point_library":[]})

func publication_backing() -> Dictionary:
	return get_meta(&"replay_publication_backing")

#全局时点库：S3 起是正式声明字段（初始表 time_points 根 / 变化表 / 整局哈希）。
#条目形状与每次改动的上报入口见文件尾部「全局时点库」一段。
var time_point_library:Array:
	get: return publication_backing()["time_point_library"]
	set(value): publication_backing()["time_point_library"] = value


#阶段推进时由GameProgress设置。换阶段会清掉上一阶段残留的动态时点
func set_phase_time_points(time_points:Array, context:Variant = null):
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return
	var library_before:Array = _library_before()
	_shadow_phase_reset(time_points)
	_track_library(library_before)
	#阶段整体轮转：上一阶段的持续窗口结算记录一并作废
	EffectManager.reset_phase_window_settlements()


#派发一个不属于任何玩家的时点(阶段开始/结束、回合开始/结束等)。
#所有玩家拿到的都是原始时点，没有self_/others_之分
func global_time_point(time_points:Array, source = null, context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context, source):
		return false
	if time_points.has(TimePoints.DAY_END):
		AbilityRestrictions.round_ended()
	var library_before:Array = _library_before()
	_shadow_global_points(time_points, source)
	_track_library(library_before)
	#日志：全局时点（不属于任何玩家，actor 记 -1）
	GameLog.record("time_point", -1, -1, "", source, ["global"] + time_points.duplicate(),
		{"time_points": time_points.duplicate()})
	if not EffectManager.run_time_point(source, -1, context): return false
	#同步效果可能换局；旧派发尾部不得读取/清理新局时点表。
	if not RegisterObjectEffects.source_is_current(context, source):
		return false
	#Entry is a transient event, not a lasting phase window.
	if source != null:
		var tail_before:Array = _library_before()
		_shadow_drop_global_points(time_points, source)
		_track_library(tail_before)
	return true



#派发卡牌亮出事件，同时提供三种可声明的时点：任意、自身、其他。
#source 是实际亮出的卡牌；EffectManager 根据 effect.from 与 source 的关系
#筛选 SELF_CARD_REVEALED / OTHERS_CARD_REVEALED，CARD_REVEALED 不做来源筛选。
func card_revealed(source, context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context, source):
		return false
	if source == null:
		return false
	return global_time_point([
		TimePoints.CARD_REVEALED,
		TimePoints.SELF_CARD_REVEALED,
		TimePoints.OTHERS_CARD_REVEALED
	], source, context)


#清掉时点库里所有玩家级(self_/others_)条目。
#这类时点表达的是"现在是谁的阶段"，含义随轮次整体改变，所以要按轮次重算：
#不清的话，上一个玩家的 self_action_phase / others_action_phase 会留到下一个玩家身上，
#同一个人会同时满足"自己的行动阶段"和"他人的行动阶段"两个互斥的效果窗口。
#只按前缀过滤，不写死具体时点名（BATTLE、PLAYED_CARD 这类由效果自己用完即清的时点不受影响）
func clear_player_scope_time_points(context:Variant = null):
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return
	var library_before:Array = _library_before()
	_shadow_clear_player_scope()
	_track_library(library_before)
	#玩家级阶段窗口整体换人/换阶段：窗口内"已结算过"的记录随之清空，
	#下一个人的同一阶段窗口才能重新结算（否则第二个玩家的阶段能力会被当成已用过）
	EffectManager.reset_phase_window_settlements()


# 结算一条效果后只消费瞬时事件；当前玩家/其他玩家的阶段窗口持续到轮转时再统一清除。
# 阶段名从 GameProgress.phases 读取，不在这里写死 prepare/outpost/action/battle。
func consume_transient_time_points() -> void:
	var library_before:Array = _library_before()
	_shadow_consume_transient()
	_track_library(library_before)


## 这个时点是不是"持续窗口"（按当前阶段/行动者成立的 self_/others_ 阶段窗口或高潮标记）。
## 持续窗口与一次性事件不同：它派发后会一直留在玩家的时点表里，直到阶段轮转才被清掉，
## 所以"同一窗口内只结算一次"的去重必须基于这个判定。
## EffectManager 收集效果时也用它，因此这里是唯一口径
func is_persistent_player_window(time_point:String) -> bool:
	for phase_data in GameProgress.phases:
		var mid:String = str(phase_data.get("mid", ""))
		if time_point == TimePoints.SELF_PREFIX + mid or time_point == TimePoints.OTHERS_PREFIX + mid:
			return true
	for round_window in [TimePoints.CLIMAX, TimePoints.NON_CLIMAX]:
		if time_point == TimePoints.SELF_PREFIX + round_window or time_point == TimePoints.OTHERS_PREFIX + round_window:
			return true
	return false


#派发一个由玩家操作/效果引发的动态时点。
#触发者拿到"self_xx"，其他人拿到"others_xx"，这样同一个时点对不同玩家有不同含义，
#效果只要写self_/others_前缀就能自动区分是不是自己的回合
func dynamic_time_point(time_points:Array, current_player_id:int, source = null, context:Variant = null) -> bool:
	return _dynamic_time_point(time_points, current_player_id, source, true, context)


#只派发玩家级变体，不重复派发原始时点。
#阶段全局开始/结束已经由global_time_point派发；玩家自己的开始/结束不能再次触发原始监听。
func player_time_point(time_points:Array, current_player_id:int, source = null, context:Variant = null) -> bool:
	return _dynamic_time_point(time_points, current_player_id, source, false, context)


func _dynamic_time_point(time_points:Array, current_player_id:int, source, include_unscoped:bool, context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context, source):
		return false
	var current_player_data:Dictionary = GameDataManager.find_player_data(current_player_id)
	if current_player_data.is_empty():
		return false
	var library_before:Array = _library_before()
	_shadow_dynamic_points(time_points, current_player_id, include_unscoped, source)
	_track_library(library_before)

	#日志：谁在什么时点被派发（历史查询最基础的一条事实）
	GameLog.record("time_point", current_player_id, -1, "", source, time_points.duplicate(),
		{"time_points": time_points.duplicate()})
	return EffectManager.run_time_point(source, current_player_id, context)


#时点表更新完后统一走这里。效果的发现、询问、结算全在EffectManager里
func time_point_check(context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return false
	return EffectManager.run_time_point(null, -1, context)


# ---------------- 全局时点库（S3 起是正式声明字段 time_point_library） ----------------
# 库条目入初始表 time_points 根、进变化表、进整局哈希；每次改动都经 _library_before/_track_library 上报。
# 条目形状 {name, prefixed, trigger, source, batch, survival, except}：
#   name    声明名，原样（self_xx/others_xx 不在写入时展开）
#   prefixed true＝查询时按“效果主人是否为触发者”现算 self_/others_ 前缀；false＝原名，人人可见
#   trigger 触发者；全局时点 -1
#   source  来源对象
#   batch   派发批次号，只用于关联与调试
#   survival 0 一次性 / 1 持续窗口 / 2 阶段
#   except  close_time_point 按玩家局部关闭：玩家 id -> true（该玩家此刻看不见这条）
# 去重键＝name+prefixed+trigger+source+survival。可见性与存活是条目形状的一部分：
# 同一条目不可能既是原名又是前缀名，也不可能既是一次性又是持续窗口，合并会把清理规则弄错。
const SURVIVAL_TRANSIENT:int = 0
const SURVIVAL_WINDOW:int = 1
const SURVIVAL_PHASE:int = 2


func shadow_library() -> Array:
	return time_point_library


#当前阶段的固定时点名（库内 survival==SURVIVAL_PHASE 的条目，按写入顺序）。
#与旧 phase_time_points 同口径：是人人可见的原名条目，不受 close_time_point 的 except 掩码影响。
func phase_point_names() -> Array:
	var result:Array = []
	for entry:Dictionary in shadow_library():
		if int(entry["survival"]) == SURVIVAL_PHASE:
			result.append(str(entry["name"]))
	return result


#上报助手：无记录器时省掉拷贝；只拷数组（浅拷贝），条目增删由数组比对发现，条目内部被原地改由改动现场上报（见 track_container）；条目没变就不写空变化（重算/消费入口每次都会走到）。
func _library_before() -> Array:
	return []


func _track_library(before:Array) -> void:
	#测试比对钩子挂在唯一的库上报助手上：每次库写入都观察一次，没装记录器时也要触发。
	if has_meta(&"time_point_library_compare_hook"):
		var hook:Callable = get_meta(&"time_point_library_compare_hook")
		if hook.is_valid(): hook.call()
	# 库数组本身从没被换过，只是内容变了：按「容器内容变化」上报，由记录器与上次内容比对；
	# 不能再把每次 duplicate() 的新数组当字段新值（那会被记成「字段指向新数组」，读档永远对不上）。
	ReplayChanges.track_container(time_point_library)


#换局/重建运行期：整库清空。与其它写入同一条上报通道，不直写字段。
func clear_library() -> void:
	var before:Array = _library_before()
	shadow_library().clear()
	_track_library(before)


func _shadow_next_batch() -> int:
	var batch:int = int(get_meta(&"time_point_library_shadow_batch", 0)) + 1
	set_meta(&"time_point_library_shadow_batch", batch)
	return batch


#存活类型沿用现有口径：按展开后的名字问 is_persistent_player_window，不另写规则。
func _shadow_survival(name:String) -> int:
	return SURVIVAL_WINDOW if is_persistent_player_window(name) else SURVIVAL_TRANSIENT


func _shadow_add(name:String, prefixed:bool, trigger:int, source, batch:int, survival:int = -1) -> void:
	if survival < 0:
		survival = _shadow_survival(name if not prefixed else TimePoints.SELF_PREFIX + name)
	var entries:Array = shadow_library()
	for entry:Dictionary in entries:
		if str(entry["name"]) != name or bool(entry["prefixed"]) != prefixed: continue
		if int(entry["trigger"]) != trigger or int(entry["survival"]) != survival: continue
		if not is_same(entry["source"], source): continue
		#同名同触发者同来源在消费前再派发只留一条（D70）；再次派发让被 close 屏蔽的玩家重新看见
		(entry["except"] as Dictionary).clear()
		entry["batch"] = batch
		#库上报按浅拷贝比较，条目内部被原地改发现不了：改动现场当场报
		ReplayChanges.track_container(entry["except"])
		ReplayChanges.track_container(entry)
		return
	entries.append({"name":name, "prefixed":prefixed, "trigger":trigger, "source":source,
		"batch":batch, "survival":survival, "except":{}})


func _shadow_name_of(entry:Dictionary, player_id:int) -> String:
	var name:String = str(entry["name"])
	if not bool(entry["prefixed"]): return name
	return (TimePoints.SELF_PREFIX if int(entry["trigger"]) == player_id else TimePoints.OTHERS_PREFIX) + name


#给定玩家此刻可见的时点名（去重）：玩家的唯一读侧，效果查询都走这里。
func shadow_visible_time_points(player_id:int) -> Array:
	var result:Array = []
	for entry:Dictionary in shadow_library():
		if (entry["except"] as Dictionary).has(player_id): continue
		var name:String = _shadow_name_of(entry, player_id)
		if not result.has(name): result.append(name)
	return result


func _shadow_phase_masks_clear() -> void:
	for entry:Dictionary in shadow_library():
		if int(entry["survival"]) == SURVIVAL_PHASE:
			(entry["except"] as Dictionary).clear()
			ReplayChanges.track_container(entry["except"])


func _shadow_all_players_excluded(entry:Dictionary) -> bool:
	var ids:Array = EffectManager.get_all_players_id()
	if ids.is_empty(): return false
	for id in ids:
		if not (entry["except"] as Dictionary).has(int(id)): return false
	return true


#set_phase_time_points：换阶段＝阶段条目整体替换，同时清掉上一阶段残留的全部动态条目。
func _shadow_phase_reset(time_points:Array) -> void:
	var entries:Array = shadow_library()
	#换阶段：旧阶段条目整体替换，上一阶段残留的动态条目一起清掉
	entries.clear()
	var batch:int = _shadow_next_batch()
	for tp in time_points:
		_shadow_add(str(tp), false, -1, null, batch, SURVIVAL_PHASE)


#global_time_point：每个玩家都看得见原名，没有 self_/others_ 之分。
func _shadow_global_points(time_points:Array, source) -> void:
	_shadow_phase_masks_clear()
	var batch:int = _shadow_next_batch()
	for tp in time_points:
		_shadow_add(str(tp), false, -1, source, batch)


#global_time_point 尾部回收：按 name+来源整条删除；D70 去重后同名只存一条，删即无。
func _shadow_drop_global_points(time_points:Array, source) -> void:
	var entries:Array = shadow_library()
	for tp in time_points:
		var name:String = str(tp)
		for i in range(entries.size() - 1, -1, -1):
			var entry:Dictionary = entries[i]
			if str(entry["name"]) != name or bool(entry["prefixed"]): continue
			if int(entry["trigger"]) != -1 or not is_same(entry["source"], source): continue
			entries.remove_at(i)


#dynamic_time_point/player_time_point：include_unscoped 时原名与前缀名各成一条，
#前缀名按触发者现算，clear_player_scope_time_points 只清前缀名、原名留下。
func _shadow_dynamic_points(time_points:Array, player_id:int, include_unscoped:bool, source) -> void:
	_shadow_phase_masks_clear()
	var batch:int = _shadow_next_batch()
	for tp in time_points:
		var name:String = str(tp)
		if include_unscoped:
			_shadow_add(name, false, player_id, source, batch)
		_shadow_add(name, true, player_id, source, batch)


#clear_player_scope_time_points：除阶段条目外，凡前缀条目或名字本身以 self_/others_ 开头的一起清。
func _shadow_clear_player_scope() -> void:
	_shadow_phase_masks_clear()
	var entries:Array = shadow_library()
	for i in range(entries.size() - 1, -1, -1):
		var entry:Dictionary = entries[i]
		if int(entry["survival"]) == SURVIVAL_PHASE: continue
		var name:String = str(entry["name"])
		if bool(entry["prefixed"]) or name.begins_with(TimePoints.SELF_PREFIX) or name.begins_with(TimePoints.OTHERS_PREFIX):
			entries.remove_at(i)


#consume_transient_time_points：全量扫删所有一次性条目（不按批次，D70①）。
func _shadow_consume_transient() -> void:
	_shadow_phase_masks_clear()
	var entries:Array = shadow_library()
	for i in range(entries.size() - 1, -1, -1):
		if int(entries[i]["survival"]) == SURVIVAL_TRANSIENT:
			entries.remove_at(i)


#close_time_point 同步：按“该玩家此刻看到的名字”屏蔽。
#阶段条目不删（阶段条目是库的一部分），下一次重算时恢复可见。
func shadow_close_time_point(time_point:String, player_ids:Array) -> void:
	var library_before:Array = _library_before()
	var entries:Array = shadow_library()
	for i in range(entries.size() - 1, -1, -1):
		var entry:Dictionary = entries[i]
		var hit:bool = false
		for id in player_ids:
			if _shadow_name_of(entry, int(id)) == time_point:
				(entry["except"] as Dictionary)[int(id)] = true
				ReplayChanges.track_container(entry["except"])
				hit = true
		if not hit or int(entry["survival"]) == SURVIVAL_PHASE: continue
		if _shadow_all_players_excluded(entry):
			entries.remove_at(i)
	_track_library(library_before)


func shadow_library_snapshot() -> Array:
	return shadow_library().duplicate(true)


#等待批次恢复：整库换成等待前的快照（等待期间新派的条目一并丢弃），与旧表整串还原同口径。
func restore_shadow_library(snapshot:Array) -> void:
	var library_before:Array = _library_before()
	shadow_library().assign(snapshot.duplicate(true))
	_track_library(library_before)


#测试专用比对钩子：只在测试里安装，生产不装时每次写入只多一次 has_meta。
func set_shadow_compare_hook(hook:Callable) -> void:
	if hook.is_valid(): set_meta(&"time_point_library_compare_hook", hook)
	elif has_meta(&"time_point_library_compare_hook"): remove_meta(&"time_point_library_compare_hook")
