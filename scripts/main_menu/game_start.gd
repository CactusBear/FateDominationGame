extends Node

const InitialStateCapture = preload("res://scripts/match/replay_initial_state.gd")
const ReplayChanges = preload("res://scripts/match/change_recorder.gd")


## 主菜单场景路径由此统一声明；选人界面、对局暂停菜单等所有「返回主菜单」入口都引用它
const MAIN_MENU_SCENE := "res://assets/scenes/main_menu/main_menu.tscn"

func _init() -> void:
	set_meta(&"replay_publication_backing", {"masters_can_use":[], "servants_can_use":[], "_started":false})

func publication_backing() -> Dictionary:
	return get_meta(&"replay_publication_backing")

var masters_can_use:Array:
	get: return publication_backing()["masters_can_use"]
	set(value): publication_backing()["masters_can_use"] = value
var servants_can_use:Array:
	get: return publication_backing()["servants_can_use"]
	set(value): publication_backing()["servants_can_use"] = value
var _started:bool:
	get: return publication_backing()["_started"]
	set(value): publication_backing()["_started"] = value
# 只保存成功开局实际使用的原回执；调试创建者读取时不签发或重建来源。
var _startup_context:SessionContext


#负责从主菜单进入对局，不负责御主/从者的具体效果绑定。
func game_start(player_ids:Array = [0, 1], assignments:Dictionary = {}, initial_order:Array = [], runtime_guard:Dictionary = {}, initial_state_capture:RefCounted = null, maintenance:Callable = Callable(), resource_variant:Dictionary = {}, mode_id:String = "standard", definition:Dictionary = {}) -> bool:
	if initial_state_capture != null and (initial_state_capture.get_script() != InitialStateCapture or initial_state_capture.finished): return false
	if _started:
		return false
	_startup_context = null
	if not runtime_guard.is_empty() and not preload("res://scripts/match/rule_budget.gd").new().configure(runtime_guard):
		return false

	var ids:Array = player_ids.duplicate()
	var order_ids:Array = ids.duplicate() if initial_order.is_empty() else initial_order.duplicate()
	if not _valid_roster(ids, assignments, order_ids): return false
	var resources := definition if not definition.is_empty() else _prepare_mode(mode_id, ids, resource_variant)
	if not resources.ok:
		push_error(resources.error)
		return false
	var calendar: Dictionary = resources.resources.progress_rules
	for template_id in calendar.climax_schedule.values():
		if not LoadSituation.climax_situations.has(template_id) or LoadSituation.duplicate_climax_ids.has(template_id):
			push_error("climax_schedule 引用了未知或重复的高潮局势模板 %s" % template_id)
			return false
	if not MapData.reset_board(calendar.event_placements, calendar.victory_tiebreak_area_id, resources.get("map", {})): return false

	# 本地启动是随机流生产边界；已由权威/重放声明的流保持原 seed/state。
	# 不把 unknown 的取样消费口改成自动生成，也不覆盖显式 none 声明。
	if not declare_local_random_stream():
		return false
	var context:SessionContext = _begin_session_context(ids, resources.resources)
	if context == null: return false
	# 仅新开局重建规则。续局由 begin_restore_session 安装存档图。
	if not GameProgress.install_new_match_rules(context, resources.resources.progress_rules):
		return _reject_startup(context)
	const Modes = preload("res://scripts/system/match_mode_definition.gd")
	masters_can_use = Modes.roster(resources, "master", get_masters_can_use())
	servants_can_use = Modes.roster(resources, "servant", get_servants_can_use())
	# 重置会清除旧预算；新配置须在任何开局规则开始前显式应用。
	if not runtime_guard.is_empty() and not EffectManager.configure_runtime_guard(runtime_guard):
		return _reject_startup(context)
	if not _startup_is_current(context):
		return _reject_startup(context)

	#本地玩家的默认组合由 GameData 声明：先把声明的那两个模板从池里取出，
	#其余玩家再按加载顺序分剩下的。声明为空或找不到模板时退化为纯顺序分配（不猜、不报错）
	var local_master = _take_named(masters_can_use, GameData.default_master) if assignments.is_empty() else null
	var local_servant = _take_named(servants_can_use, GameData.default_servant) if assignments.is_empty() else null
	var next_master:int = 0
	var next_servant:int = 0

	for i in ids.size():
		if not _startup_is_current(context):
			return _reject_startup(context)
		var id:int = int(ids[i])
		var player_data = GameDataManager.get_player_data(id) as Dictionary
		player_data["is_out"] = false
		player_data["order"].set_num(BaseNumber.new(order_ids.find(id)))
		#玩家名是玩家级数据：开局按号位写默认名，界面与查询 op 只读这个字段
		player_data["player_name"] = GameData.default_player_name_pattern % (i + 1)
		ReplayChanges.track_container(player_data)
		var master = null
		if id == GameData.player_id and local_master != null:
			master = local_master
		elif next_master < masters_can_use.size():
			master = masters_can_use[next_master]
			next_master += 1
		var servant = null
		if id == GameData.player_id and local_servant != null:
			servant = local_servant
		elif next_servant < servants_can_use.size():
			servant = servants_can_use[next_servant]
			next_servant += 1
		if not assignments.is_empty():
			master = assignments[id]["master"]
			servant = assignments[id]["servant"]
		#未加载到御主/从者的测试玩家保留空归属。
		if master != null:
			player_data["master"] = master
			ReplayChanges.track_container(player_data)
			# 初始御主也是历史事实，供“第一名御主”类卡牌规则查询。
			GameLog.record("master_assigned", id, -1, "", master, ["master_assigned"], {"effect_name": ""})
		if servant != null:
			player_data["servant"] = servant
			ReplayChanges.track_container(player_data)
			GameLog.record("servant_assigned", id, -1, "", servant, ["servant_assigned"], {"effect_name": ""})
		if not _startup_is_current(context):
			return _reject_startup(context)
		if not MasterManager.bind_master_effects(id, context):
			return _reject_startup(context)
		if not _startup_is_current(context):
			return _reject_startup(context)
		if not MasterManager.deal_initial_master_cards(id, context):
			return _reject_startup(context)
		if not _startup_is_current(context):
			return _reject_startup(context)
		if not MasterManager.bind_command_spell_effects(id, context):
			return _reject_startup(context)
		if not _startup_is_current(context):
			return _reject_startup(context)
		if not ServantManager.bind_servant_effects(id, context):
			return _reject_startup(context)
		if not _startup_is_current(context):
			return _reject_startup(context)
		# 开局批次间保持传输存活：与 match_replay._tick 同一维护契约，取消即拒绝本次开局。
		if maintenance.is_valid() and maintenance.call() == false:
			return _reject_startup(context)

	var started:Dictionary = GameProgress.start_game(context, initial_state_capture, maintenance)
	if not started.ok or not _startup_is_current(context):
		return _reject_startup(context)
	_startup_context = context
	return true


## 创建层交接：只递送保存的成功启动原值；失效后返回空，不从当前局补来源。
func startup_context() -> SessionContext:
	return _startup_context if _startup_is_current(_startup_context) else null


func _valid_roster(ids:Array, assignments:Dictionary, order:Array) -> bool:
	if ids.is_empty() or order.size() != ids.size(): return false
	if not assignments.is_empty() and not validate_assignments(ids, assignments): return false
	var seen:Array = []
	for id in order:
		if not ids.has(id) or seen.has(id): return false
		seen.append(id)
	return true


func _prepare_mode(mode_id: String, ids: Array, variant: Dictionary) -> Dictionary:
	const Resources = preload("res://scripts/system/global/initial_match_resources.gd")
	var collected := MatchSaveContent.collect(LoadHelper.get_data_dir())
	if not collected.ok: return collected
	var selected := preload("res://scripts/system/match_mode_definition.gd").resolve_snapshot(collected.jsons, mode_id, ids.size())
	if not selected.ok or variant.is_empty(): return selected
	var prepared := Resources.prepare_definition(selected.rules, "rulesets/" + selected.mode.ruleset + ".json", ids, variant, selected.mode.ruleset)
	if not prepared.ok: return prepared
	selected.resources = prepared.resources
	return selected


func _begin_session_context(ids:Array, resources: RefCounted = null) -> SessionContext:
	var generation:Dictionary = SessionGeneration.begin_generation(&"GameStart.game_start")
	if not generation.ok: return null
	var derived:Dictionary = SessionGeneration.derive_context(generation.token, &"GameStart.startup")
	if not derived.ok:
		SessionGeneration.invalidate_generation(&"GameStart.context_unavailable")
		return null
	var context:SessionContext = derived.context
	_started = true
	var prepared:Dictionary = GameData.reset_game_session(ids, context, resources)
	if not prepared.ok or not _startup_is_current(context):
		_reject_startup(context)
		return null
	return context


## 只创建安装存档所需的新会话；阵容、牌堆和进度由已重建的图提供。
func begin_restore_session(ids:Array, assignments:Dictionary, order:Array, resources: RefCounted = null) -> SessionContext:
	if _started or not _valid_roster(ids, assignments, ids if order.is_empty() else order): return null
	_startup_context = _begin_session_context(ids, resources)
	return _startup_context


## 本地选人/直接开局的可信生产边界：真实熵显式声明一次新流。
## RuleRandom 自身永不由 unknown 自动补种子；失败无默认值、无全局 RNG。
func declare_local_random_stream() -> bool:
	const RandomStream = preload("res://scripts/match/rule_random.gd")
	if RandomStream.is_known():
		return true
	if RandomStream.capability().mode != "unknown":
		return false
	var entropy:PackedByteArray = Crypto.new().generate_random_bytes(8)
	if entropy.size() != 8:
		return false
	RandomStream.start_seed(entropy.decode_s64(0))
	return RandomStream.is_known()


# 只验外层捕获的来源；运行期工厂仍由角色管理器负责，不在消费口补票。
func _startup_is_current(context:SessionContext) -> bool:
	return preload("res://scripts/system/session_generation.gd").validate_context(context).ok


func _reject_startup(context:SessionContext) -> bool:
	_startup_context = null
	# 仅关闭本次失败的启动域，不撤销清理回调显式建立的另一权威域。
	var current:Dictionary = preload("res://scripts/system/session_generation.gd").current_token()
	if not current.ok or is_same(current.token, context.token()):
		preload("res://scripts/system/session_generation.gd").invalidate_generation(&"GameStart.startup_failed")
	_started = false
	return false


## 此入口只验证完整角色归属；职阶池等模式规则由选人模式负责。
func validate_assignments(ids:Array, assignments:Dictionary) -> bool:
	if ids.is_empty() or assignments.size() != ids.size():
		return false
	var masters := get_masters_can_use()
	var servants := get_servants_can_use()
	var used_masters:Array = []
	var used_servants:Array = []
	var used_ids:Array = []
	for id in ids:
		if not id is int or used_ids.has(id) or not assignments.get(id) is Dictionary:
			return false
		used_ids.append(id)
		var master = assignments[id].get("master")
		var servant = assignments[id].get("servant")
		if not masters.has(master) or not servants.has(servant):
			return false
		if used_masters.has(master._name) or used_servants.has(servant._name):
			return false
		used_masters.append(master._name)
		used_servants.append(servant._name)
	return true


##按名字从池里摘出模板（找到即移除并返回，找不到返回 null）。
##摘出去是为了不让后面的顺序分配把它再发一次——同一个御主/从者不能同时属于两名玩家。
func _take_named(pool:Array, wanted:String):
	if wanted == "":
		return null
	for i in range(pool.size()):
		if pool[i] != null and str(pool[i]._name) == wanted:
			return pool.pop_at(i)
	return null


func reset():
	_startup_context = null
	_started = false


#结束当前对局并把引擎恢复到「可以再开一局」的状态：对局内所有进度作废。
#只负责编排顺序，各模块的清理内容由模块自己维护：
#先释放整局对象图（卡牌、效果、玩家数据与各加载器缓存），再复位进度/地图/模板加载器。
#模板必须重载，因为 release_game_objects 连已加载的御主/从者模板一起释放了
func end_session() -> void:
	_startup_context = null
	preload("res://scripts/system/session_generation.gd").invalidate_generation(&"GameStart.end_session")
	preload("res://scripts/match/rule_random.gd").stop_tracking()
	GameData.release_game_objects()
	if preload("res://scripts/system/session_generation.gd").current_token().ok:
		return
	var cleared:Dictionary = GameProgress.reset_progress(false, null, &"invalidate")
	if not cleared.ok or preload("res://scripts/system/session_generation.gd").current_token().ok:
		return
	# 局外恢复内置棋盘，独立内容包无需附带冬木。
	MapData.reset_board([], "", {}, LoadHelper.resolve_path(LoadHelper.DATA_DIR_NAME))
	if preload("res://scripts/system/session_generation.gd").current_token().ok:
		return
	LoadGame.reload_game()
	if preload("res://scripts/system/session_generation.gd").current_token().ok:
		return
	GameData.setup_players()
	if preload("res://scripts/system/session_generation.gd").current_token().ok:
		return
	masters_can_use.clear()
	servants_can_use.clear()
	reset()


func get_id():
	return 0


func get_masters_can_use() -> Array:
	var masters:Array = []
	for master in GameData.loaded_masters:
		if master is BaseMaster:
			masters.append(master)
	return masters


func get_servants_can_use() -> Array:
	var servants:Array = []
	for servant in GameData.loaded_servants:
		if servant is BaseServant:
			servants.append(servant)
	return servants
