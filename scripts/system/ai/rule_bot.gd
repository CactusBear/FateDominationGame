class_name DummyBot
extends RefCounted

const Selection = preload("res://scripts/system/ai/rule_bot_selection.gd")
const Search = preload("res://scripts/system/ai/group_search.gd")
const Planner = preload("res://scripts/system/ai/effect_planner.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
const Snapshot = preload("res://scripts/system/ai/regular_play_snapshot.gd")
const MovePlanner = preload("res://scripts/system/ai/bot_move_planner.gd")
const DeployPlanner = preload("res://scripts/system/ai/bot_deploy_planner.gd")
const JobBridge = preload("res://scripts/system/ai/bot_job_bridge.gd")
const PhaseAbilities = preload("res://scripts/system/ai/bot_phase_abilities.gd")
const RegularPlayBot = preload("res://scripts/system/ai/bot_regular_play.gd")
const SeatsQuery = preload("res://scripts/match/match_seat_query.gd")
const Builder = preload("res://scripts/match/view_builder.gd")

const operation_router = preload("res://scripts/system/operation_router.gd")

const RuleRandom = preload("res://scripts/match/rule_random.gd")

# 正式规则 AI 编排；类名 DummyBot 沿用旧名，免去全部调用方改名。
var source_context:SessionContext
var last_search:Dictionary = {}
# 搜索节点预算由调用方决定（正式对局用默认值；测试/无界面驱动可传小值缩短耗时），不影响合法性与威力口径。
var search_budget:int = Search.NODE_BUDGET
# 墙钟熔断阈值同样由调用方决定，默认沿用现有配置；只防卡死，不参与决策。
var search_timeout_usec:int = Search.TIMEOUT_USEC
# 仅校验用随机模拟开启：跳过深度估值搜索与日志刷屏，按合法规则快速推进整局；正式对局保持 false。
var fast_mode:bool = false

func _init(source:SessionContext = null) -> void:
	source_context = source if source != null else GameStart.startup_context()

#AI 策略参数（不是游戏规则，改这里不影响规则层）：
#魔力不高于此值时，优先用令咒换魔力
const CS_CHARGE_MAGIC_AT_OR_BELOW := 2

#同一玩家的同一阶段里，每条无印刷次数限制的主动能力由 AI 尝试一次。
#只存实例 id，不持有效果对象引用；回合/阶段/玩家任一变化即换作用域并清空。
static var _phase_attempt_scope:String = ""
static var _phase_attempted_effect_ids:Dictionary = {}


## 同进程状态令牌：递归复制容器，不克隆 Object；正式集合只存实例 ID 与布尔值。
static func capture_attempts() -> Dictionary:
	return {"scope": _phase_attempt_scope,
		"attempted_effect_ids": _phase_attempted_effect_ids.duplicate(true),
		"move_scope": MovePlanner.get_attempt_scope()}


## 恢复时再次复制，避免实时状态与输入令牌共享容器；空令牌恢复为空状态。
static func restore_attempts(state:Dictionary) -> void:
	_phase_attempt_scope = state.get("scope", "")
	var attempts:Dictionary = state.get("attempted_effect_ids", {})
	_phase_attempted_effect_ids = attempts.duplicate(true)
	MovePlanner.set_attempt_scope(str(state.get("move_scope", "")))


## 仅清理 AI 的尝试记忆，不推进阶段、不执行效果、不改变决策节奏。
static func clear_attempts() -> void:
	_phase_attempt_scope = ""
	_phase_attempted_effect_ids.clear()
	MovePlanner.clear_attempts()


## 只负责从模式提供的合法候选中决策，不在 AI 中重复选人规则。
func pick_master(selection_mode, player_id: int):
	var candidates: Array = selection_mode.available_masters(player_id)
	return RuleRandom.pick(candidates)


#走完该 AI 玩家在当前阶段能做的动作。调用方负责节流与"该不该轮到它"
func step(host, bot_id: int) -> void:
	if not SessionGeneration.validate_context(source_context).ok: return
	var pl_data: Dictionary = GameDataManager.find_player_data(bot_id)
	if pl_data.is_empty(): return
	var phase_name: String = str(GameProgress.get_current_phase().get("name", ""))
	#按"视为处于的阶段"做事：被 phase_as 映射到同一阶段里的前哨与行动依次完成
	var acted: bool = false
	if GameProgress.is_phase_for(bot_id, "outpost") and pl_data.get("location") == null:
		_deploy(host, bot_id)
		acted = true
	if GameProgress.is_phase_for(bot_id, "action"):
		use_command_spell_if_needed(bot_id, pl_data)
		fulfill_action_requirements(bot_id)
		activate_phase_abilities(bot_id)
		if EffectManager.is_waiting_for_choice(): return
		if not fast_mode and MovePlanner.execute_move(bot_id, source_context):
			if EffectManager.is_waiting_for_choice(): return
		if _play_regular_cards(host, bot_id) != &"completed":
			return
		acted = true
	if not acted and (phase_name == "battle" or phase_name == "prepare"):
		#战斗阶段/准备好阶段的主动能力（"战斗阶段：你的总威力+2"这类）必须由使用者发动。
		#AI 不发动就等于永远拿不到自己卡面上的能力，与本地玩家的判定口径不一致。
		activate_phase_abilities(bot_id)
	if JobBridge.can_end_bot_action(source_context, bot_id):
		GameProgress.end_current_player_action(source_context)
	host.refresh_all_ui()


#把此刻能发动的阶段能力逐个发动掉（判据与界面停驻、点击入口同一份 manual_activations）。
#每个能力发动后都重新查一次：选项与费用由既有链路处理，这里只决定"用不用"
func sync_phase_attempt_scope(bot_id:int) -> String:
	var scope:String = MovePlanner.opportunity_scope(bot_id)
	if scope != _phase_attempt_scope:
		_phase_attempt_scope = scope
		_phase_attempted_effect_ids.clear()
	return scope

func mark_phase_effect_attempted(effect:BaseEffect) -> bool:
	if effect == null:
		return false
	var iid := effect.get_instance_id()
	if _phase_attempted_effect_ids.has(iid):
		return false
	_phase_attempted_effect_ids[iid] = true
	return true

func _next_phase_ability(bot_id:int, manual_cache: Variant = null) -> BaseEffect:
	sync_phase_attempt_scope(bot_id)
	var candidates:Array = manual_cache if manual_cache is Array else EffectManager.manual_activations(bot_id)
	for effect:BaseEffect in candidates:
		if mark_phase_effect_attempted(effect):
			if not Evaluator.should_attempt_phase_ability(bot_id, effect):
				continue
			return effect
	return null


## 录像用：进程实例号换成对象引用（记录器再换成稳定编号）；已释放的对象不再参与规则，略去。
static func replay_attempts() -> Dictionary:
	var attempted:Array = []
	for instance in _phase_attempted_effect_ids:
		var object = instance_from_id(int(instance))
		if object != null:
			attempted.append(object)
	return {"scope":_phase_attempt_scope, "attempted":attempted, "move_scope":MovePlanner.get_attempt_scope()}


## 回放写回用：对象引用换回本进程实例号。
static func write_replay_attempts(value:Dictionary) -> bool:
	if not value.get("scope") is String or not value.get("attempted") is Array:
		return false
	if value.has("move_scope") and not value.move_scope is String:
		return false
	var attempts := {}
	for object in value.attempted:
		if not object is BaseEffect or attempts.has(object.get_instance_id()): return false
		attempts[object.get_instance_id()] = true
	_phase_attempt_scope = value.scope
	_phase_attempted_effect_ids = attempts
	MovePlanner.set_attempt_scope(str(value.get("move_scope", "")))
	return true


func activate_phase_abilities(bot_id:int) -> void:
	PhaseAbilities.activate_phase_abilities(self, bot_id)

func activate_phase_abilities_async(bot_id:int,tree:SceneTree) -> void:
	await PhaseAbilities.activate_phase_abilities_async(self, bot_id, tree)

func fulfill_action_requirements(bot_id: int) -> void:
	PhaseAbilities.fulfill_action_requirements(self, bot_id)

func _use_one_command_spell(bot_id:int,force:bool = false) -> bool:
	return PhaseAbilities.use_one_command_spell(self, bot_id, force)

func _use_one_command_spell_async(bot_id:int,tree:SceneTree,force:bool = false) -> bool:
	return await PhaseAbilities.use_one_command_spell_async(self, bot_id, tree, force)


#前哨阶段：在可部署的战区里挑一个、再在该战区挑该占的席位。
#席位不随机：由宿主按"先占满高收益档、同档从左到右"给出，AI 只决定去哪个战区
func _deploy(host, bot_id: int) -> void:
	var areas: Array = host.ai_deploy_areas()
	if areas.is_empty():
		return
	var chosen: BaseMapArea = null
	if fast_mode or areas.size() == 1:
		if fast_mode and areas.size() > 1:
			RuleRandom.shuffle(areas)
		chosen = areas[0]
	else:
		chosen = DeployPlanner.pick_deploy_area(bot_id, areas)
	if chosen == null:
		return
	var target: BaseLocation = host.ai_pick_deploy_location(chosen)
	if target == null:
		return
	if operation_router.exec_registered("deploy", [target, bot_id, false, source_context], source_context):
		DeployRules.apply_benefit(target, bot_id, source_context)


#行动阶段：魔力不足或正处于交战时用一枚令咒（选项由 resolve_active_effect 自动选）。
#公开入口：这一条策略可以单独驱动（测试与将来更聪明的 AI 都用得上）
func use_command_spell_if_needed_async(bot_id:int,pl_data:Dictionary,tree:SceneTree) -> void:
	if _command_spell_needed(pl_data, bot_id): await PhaseAbilities.use_one_command_spell_async(self, bot_id, tree)

func fulfill_action_requirements_async(bot_id:int,tree:SceneTree) -> void:
	await PhaseAbilities.fulfill_action_requirements_async(self, bot_id, tree)

func use_command_spell_if_needed(bot_id: int, pl_data: Dictionary) -> void:
	if _command_spell_needed(pl_data, bot_id): PhaseAbilities.use_one_command_spell(self, bot_id)

func _command_spell_needed(pl_data:Dictionary, bot_id:int = -1) -> bool:
	return PhaseAbilities.command_spell_needed(pl_data, bot_id)


# 行动阶段先无副作用挑出完整一组，再一次提交；不能逐张结算后按变化的上限继续选。
func _play_regular_cards(host, bot_id: int) -> StringName:
	return RegularPlayBot.play_regular_cards(self, host, bot_id)

func _play_fast_random_cards(host, bot_id: int) -> StringName:
	return RegularPlayBot.play_fast_random_cards(self, host, bot_id)

# 每次出牌搜索都把熔断标记、节点数与耗时写进日志：慢机器上看得出是否被熔断、算了多少步。
func _submit_search(host, bot_id:int, result:Dictionary) -> StringName:
	return RegularPlayBot.submit_search(self, host, bot_id, result)


## B 档估计规划；真实费用、次数与选择合法性最终由规则提交入口复核。
func resolve_active_effect_async(effect:BaseEffect,bot_id:int,tree:SceneTree,force:bool = false) -> void:
	var plan:Dictionary = await Planner.plan_async(effect,bot_id,tree,force or not EffectManager.choice_allows_cancel(effect))
	apply_effect_plan(effect,plan)

func resolve_active_effect(effect: BaseEffect, bot_id: int, force: bool = false) -> void:
	if effect == null:
		return
	var budget:int = mini(search_budget, 16) if fast_mode else Search.NODE_BUDGET
	var plan:Dictionary = Planner.plan(effect,bot_id,force or not EffectManager.choice_allows_cancel(effect),budget)
	apply_effect_plan(effect,plan)

func apply_effect_plan(effect:BaseEffect,plan:Dictionary) -> void:
	if plan.get("cancelled",false): return
	if not fast_mode:
		print("AI_EFFECT_ESTIMATE tier=B estimate=",plan.estimate," activate=",plan.activate," nodes=",int(plan.get("nodes",0))," timed_out=",bool(plan.get("timed_out",false)))
	if plan.activate and effect.has_options():
		for index in plan.quantities: effect.set_option_quantity(index,plan.quantities[index])
		EffectManager.submit_option_choice(effect,plan.selection)
	else:
		EffectManager.submit_active_choice(effect,plan.activate)



## 等玩家挑牌：枚举声明范围内的组合，以印刷威力作 B 档启发价值。
func resolve_card_selection(pending: Dictionary) -> void:
	Selection.resolve_card_selection(pending)


## 等玩家选位置：候选计算复用宿主的地图落点规则；没有合法位置时显式取消。
## 每战区只使用 UI 的一个合法落点，以地利数字作 B 档启发价值。
func resolve_location_selection(pending: Dictionary, host) -> void:
	Selection.resolve_location_selection(pending, source_context)


## 等玩家选目标：枚举声明人数范围，以当前总威力作 B 档启发价值。
func resolve_player_selection(pending: Dictionary) -> void:
	Selection.resolve_player_selection(pending)


func resolve_selection_async(kind:String,pending:Dictionary,tree:SceneTree) -> void:
	await Selection.resolve_selection_async(kind, pending, source_context, tree)

func make_search(bot_id:int, excluded: Dictionary = {}, prepared: Dictionary = {}):
	return RegularPlayBot.make_search(self, bot_id, excluded, prepared)

func step_async(host,bot_id:int,tree:SceneTree) -> void:
	if not SessionGeneration.validate_context(source_context).ok: return
	var data:Dictionary = GameDataManager.find_player_data(bot_id)
	if data.is_empty(): return
	if GameProgress.is_phase_for(bot_id,"outpost") and data.get("location") == null: _deploy(host,bot_id)
	if GameProgress.is_phase_for(bot_id,"action"):
		await use_command_spell_if_needed_async(bot_id,data,tree)
		await fulfill_action_requirements_async(bot_id,tree)
		await activate_phase_abilities_async(bot_id,tree)
		if EffectManager.is_waiting_for_choice(): return
		if not fast_mode and MovePlanner.execute_move(bot_id, source_context):
			if EffectManager.is_waiting_for_choice(): return
		if not RegularPlay.completed(bot_id):
			var round_id: int = GameProgress.current_round
			var phase_id: int = GameProgress.current_phase_index
			var attempt: Dictionary = host.regular_play_attempt(bot_id)
			var search = make_search(bot_id, attempt.excluded)
			var started:int = Time.get_ticks_usec()
			last_search = await Planner.run_sliced(search,tree,true)
			last_search["elapsed_usec"] = Time.get_ticks_usec() - started
			if GameProgress.current_round != round_id or GameProgress.current_phase_index != phase_id:
				return
			if _submit_search(host,bot_id,last_search) != &"completed": return
	elif str(GameProgress.get_current_phase().get("name","")) in ["battle","prepare"]:
		await activate_phase_abilities_async(bot_id,tree)
	if JobBridge.can_end_bot_action(source_context, bot_id):
		GameProgress.end_current_player_action(source_context)
		host.refresh_all_ui()
