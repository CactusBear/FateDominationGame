class_name BattleResolver
extends RefCounted

const ResolverOps = preload("res://scripts/system/global/battle_resolver_ops.gd")

#新建结算对象是来源捕获边界；旧 resolver/绑定 Callable 消费时绝不重领当前票。
var _context:SessionContext = null

func _init(source_context:SessionContext = null):
	var parent:Variant = source_context
	if parent == null:
		var frame:Dictionary = EffectManager.execution_context()
		if frame.ok:
			parent = frame.context
		elif not EffectManager.is_running and EffectManager.execution_runtime_snapshot().functions.is_empty():
			#无执行根的正式阶段入口新建对象；运行中的拒绝帧不能退回 current。
			parent = SessionGeneration.current_token().get("token")
	var captured:Dictionary = SessionGeneration.derive_context(parent, &"battle_resolver")
	if captured.ok:
		_context = captured.context

## 本局来源只在本进程里：战报字典随档保存，凭据按当前会话重建（D58）。
func source_context() -> SessionContext:
	return _context

static func _result_source_valid(source_context:Variant) -> bool:
	return SessionGeneration.validate_context(source_context).get("ok", false)

static func _is_current(result:Dictionary, source_context:Variant) -> bool:
	return _result_source_valid(source_context) and _has_registered_subjects(result.get("_battle_subjects", []))

func _battle_is_current(result:Dictionary) -> bool:
	return _is_current(result, _context)

#控制通道与战报数据分离；不把任意 Dictionary/非空明细当成功收据。
#COMMITTED_STOP 承认本战已有结算，不冒称 REJECTED_NO_EFFECT。
enum ResultState { REJECTED_NO_EFFECT, PENDING_POST_BATTLE, SEALED, COMMITTED_STOP }


#按战场分别结算战斗。规则要点：
#1. _score_need_win=true 的区域（深山町、新都）才进行战力结算；_score_need_win=false 的区域（侦察）直接发战果。
#2. 魔术工房也设成 _score_need_win=false，不参与战斗结算。
#3. 被【败北】的玩家既无法获胜，也不能阻止他人获胜（不计入最高判定）。
#4. 胜利者获得事件牌战果；若该战场有至少一名对手参战，再获得竞争战果（_score）。
#5. 多名玩家并列最高时，战果平分后向上取整。
#6. 结算前派发 BATTLE 时点，胜者派发 BATTLE_WIN，败者派发 BATTLE_LOSE。
func exec(active_player_ids:Array = [], area_battle_score:BaseNumber = BaseNumber.new(1)) -> Dictionary:
	#兼容数据消费者：只投影同一次调用，不二次执行，不隐式投影控制状态为 bool。
	return exec_result(active_player_ids, area_battle_score)[1]


#显式结果 ABI：[ResultState, 原 Dictionary 战报]；本入口只执行一次。
func exec_result(active_player_ids:Array = [], area_battle_score:BaseNumber = BaseNumber.new(1)) -> Array:
	var result:Dictionary = {
		"winners_by_area" : {},
		"draw_areas" : [],
		#每个战场的完整结算过程（谁参战、各自威力构成、战果怎么分）。
		#界面战报只读它，不重新计算任何数值
		"details_by_area" : {}
	}
	if not SessionGeneration.validate_context(_context).get("ok", false):
		return [ResultState.REJECTED_NO_EFFECT, result]
	var ids:Array = active_player_ids.duplicate()
	if ids.is_empty():
		#版图上的全部参战条目：独立玩家 + 分身棋子/NPC（add_player 创建的受控条目）
		ids = GameDataManager.get_board_player_ids()
	#整批参战者与战果代表者先验成员；拒绝不得留下建库、战果、日志或时点。
	if !_has_registered_subjects(ids):
		return [ResultState.REJECTED_NO_EFFECT, result]

	#原来源留在 resolver 实例上（不进战报字典）；封存后仍可识别历史来源，不从参战 ID 推断资格。
	result["_battle_subjects"] = ids.duplicate()

	#在任何结算效果执行前固定参战区域与数值起点，之后移动不改变战报归属。
	var score_before:Dictionary = {}
	#按战场区域分组，并缓存 location -> area
	var area_to_players:Dictionary = {}
	var location_to_area:Dictionary = {}
	for id in ids:
		if not _battle_is_current(result):
			return [ResultState.COMMITTED_STOP, result]
		var player_data = GameDataManager.get_player_data(id) as Dictionary
		if player_data["is_out"]:
			continue
		var loc = player_data["location"] as BaseLocation
		if loc == null:
			continue
		if !location_to_area.has(loc):
			for area:BaseMapArea in MapData.areas:
				if not _battle_is_current(result):
					return [ResultState.COMMITTED_STOP, result]
				if area._locations.has(loc):
					location_to_area[loc] = area
					break
		var area:BaseMapArea = location_to_area.get(loc, null)
		if area == null:
			continue
		if !area_to_players.has(area):
			area_to_players[area] = []
		area_to_players[area].append(id)
		score_before[id] = (player_data["score"] as BaseNumber).number
	#仅在本次结果等待收尾时保留；封存后删除，不在玩家或 resolver 上积累状态。
	result["_score_before"] = score_before

	for id in ids:
		if not _battle_is_current(result):
			return [ResultState.COMMITTED_STOP, result]
		var player_data = GameDataManager.get_player_data(id) as Dictionary
		if player_data["is_out"]:
			continue
		SetPlayerData.new().exec("is_battle", true, id, _context)
		TimePointChecker.dynamic_time_point([TimePoints.BATTLE], id, null, _context)
		if not _battle_is_current(result):
			return [ResultState.COMMITTED_STOP, result]

	#注册场上所有事件牌效果（归属存活玩家作锚点），再派发一次全局战斗结算时点。
	#事件牌效果挂battle_resolve时点，触发时用event.from反查所在战场遍历战场玩家。
	if not _register_event_effects(ids, result):
		return [ResultState.COMMITTED_STOP, result]
	TimePointChecker.global_time_point([TimePoints.BATTLE_RESOLVE], null, _context)
	if not _battle_is_current(result):
		return [ResultState.COMMITTED_STOP, result]

	# 先固定全部战场的威力和胜者，避免先发的战果改变其他战场的排名加成。
	for area:BaseMapArea in area_to_players:
		if not _battle_is_current(result):
			return [ResultState.COMMITTED_STOP, result]
		if area._score_need_win and not ResolverOps.resolve_battle_area(self, area, area_to_players[area], result):
			return [ResultState.COMMITTED_STOP, result]

	for area:BaseMapArea in area_to_players:
		if not _battle_is_current(result):
			return [ResultState.COMMITTED_STOP, result]
		if result["details_by_area"].has(area._area_name):
			if not ResolverOps.apply_battle_result(self, area, result):
				return [ResultState.COMMITTED_STOP, result]
		elif not _resolve_non_battle_area(area, area_to_players[area], result):
			return [ResultState.COMMITTED_STOP, result]
	#胜负改写只对本回合这一次结算有效：没人参战、不比威力的战场上的声明也一并作废，不留到下一回合
	for area:BaseMapArea in MapData.areas:
		if not _battle_is_current(result):
			return [ResultState.COMMITTED_STOP, result]
		area._battle_override = {}

	#胜者判定之后的时点：派发在全部区域结算完之后。
	#"此战场胜者可恢复1枚令咒"这类规则要在知道本场胜者之后才能触发，
	#而 battle_resolve 派发在胜者计算之前，查不到本场结果——所以另设全局时点
	TimePointChecker.global_time_point([TimePoints.BATTLE_END], null, _context)
	if not _battle_is_current(result):
		return [ResultState.COMMITTED_STOP, result]
	#等待中的预览沿用已完成实得；主体失效时不通过 getter 建库更新预览。
	if _has_registered_result_subjects(result, _context):
		_update_score_gained(result, _context)
	return [finalize_result_state(result, ResultState.PENDING_POST_BATTLE, _context), result]

#规则奖励复用正式描述符/执行帧；只创建本次函数的运行期载体，不入池、不激活、不补 current。
#router 第三参只认证派发，不能给 EditScore 凭空创建执行帧，所以旧无帧直调改走此既有入口。
func _award_score(amount:int, player_id:int, result:Dictionary) -> bool:
	if not _battle_is_current(result):
		return false
	var context:SessionContext = _context
	var carriers:Array = LoadHelper.load_effects([{
		"effect_name":"battle_score", "time_points":[], "priority":0,
		"is_pure_passive":true, "is_residue":false, "effect_numbers":[], "funcs":[]
	}], null, context)
	if carriers.size() != 1 or not _battle_is_current(result):
		return false
	var outcome:Array = EffectManager.run_func_descriptor({
		"func_name":"edit_score", "parameters":[null, BaseNumber.new(amount), player_id]
	}, carriers[0], context)
	return bool(outcome[0]) and _battle_is_current(result)


#只读资格门：无禁令不等于成员；分身的战果/胜败时点代表者也必须已登记。
static func _has_registered_subjects(ids:Array) -> bool:
	for id in ids:
		if GameDataManager.find_player_data(id).is_empty():
			return false
		if GameDataManager.find_player_data(GameDataManager.represented_id(id)).is_empty():
			return false
	return true


#GameProgress 在 BATTLE_END 所有选择完成后、派发下一时点前调用。
#同步结算立即封存；等待中的结果只展示已完成部分，绝不代替玩家作选择。
#已封存的历史结果再次传入是 no-op，后续结算不能污染它。
static func finalize_result(result:Dictionary) -> Dictionary:
	#旧数据 ABI 保留：历史无标记是 no-op；它本身不能向消费者证明结算被接受。
	if result.has("_score_before"):
		finalize_result_state(result, ResultState.PENDING_POST_BATTLE)
	return result


#必须携同一次 exec_result 的先前状态；拒绝/中断不因无 _score_before 变成成功。
#战报不再自带凭据：来源由调用方以本进程的本局 context 显式传入，缺省即当过期（失败关闭）。
static func finalize_result_state(result:Dictionary, prior_state:int, source_context:Variant = null) -> int:
	if prior_state != ResultState.PENDING_POST_BATTLE:
		return prior_state
	if not _result_source_valid(source_context):
		return ResultState.COMMITTED_STOP
	#只有已接受的本次结果，才复用“封存删除临时起点”的既有可观察合同。
	if !result.has("_score_before"):
		return ResultState.SEALED
	if not _is_current(result, source_context) or not _has_registered_result_subjects(result, source_context):
		return ResultState.COMMITTED_STOP
	if EffectManager.is_running or EffectManager.is_waiting_for_choice():
		return ResultState.PENDING_POST_BATTLE
	if not _update_score_gained(result, source_context):
		return ResultState.COMMITTED_STOP
	result.erase("_score_before")
	return ResultState.SEALED


static func _has_registered_result_subjects(result:Dictionary, source_context:Variant) -> bool:
	if not _result_source_valid(source_context):
		return false
	for detail:Dictionary in result["details_by_area"].values():
		if !_has_registered_subjects(detail["players"]):
			return false
	return true


static func _update_score_gained(result:Dictionary, source_context:Variant) -> bool:
	if not _is_current(result, source_context):
		return false
	var before:Dictionary = result.get("_score_before", {})
	for detail:Dictionary in result["details_by_area"].values():
		if not _is_current(result, source_context):
			return false
		var gained:Dictionary = {}
		for id in detail["players"]:
			if not _is_current(result, source_context):
				return false
			var score:BaseNumber = GameDataManager.get_player_data(id)["score"]
			gained[id] = score.number - before[id]
		detail["score_gained"] = gained
	return true


#把场上所有事件牌的效果登记进效果池，归属一个存活玩家作锚点。
#事件牌效果挂battle_resolve时点，触发时用event.from反查所在战场再遍历战场玩家，
#所以锚点玩家是谁不影响效果作用对象。只对尚未归属的效果登记一次，避免重复入池。

func _register_event_effects(ids:Array, result:Dictionary) -> bool:
	if not _battle_is_current(result):
		return false
	var anchor:int = -1
	for id in ids:
		if not _battle_is_current(result):
			return false
		if !(GameDataManager.get_player_data(id) as Dictionary)["is_out"]:
			anchor = id
			break
	if anchor == -1:
		return true
	for area:BaseMapArea in MapData.areas:
		if not _battle_is_current(result):
			return false
		for event:BaseEvent in area._events:
			if not _battle_is_current(result):
				return false
			for effect in event._effects:
				if not _battle_is_current(result):
					return false
				if effect._trigger_player_id == -1:
					EffectManager.register_effect(effect, anchor)
					if not _battle_is_current(result):
						return false
	return true


#把一场战斗的结果写进日志：参与者、胜者，以及开打时就已经出局的玩家（has_out 直接可筛）。
#按参与者逐个记一条，效果用 actor 查就自动只拿到自己参与过的战斗

func _record_battle(area:BaseMapArea, player_ids:Array, winners:Array, result:Dictionary, powers:Dictionary = {}) -> bool:
	if not _battle_is_current(result):
		return false
	var out_players:Array = []
	for pid in player_ids:
		if not _battle_is_current(result):
			return false
		if (GameDataManager.get_player_data(pid) as Dictionary)["is_out"]:
			out_players.append(pid)
	for pid in player_ids:
		if not _battle_is_current(result):
			return false
		GameLog.record("battle", int(pid), -1, area._area_name, null, ["battle"],
			{"players": player_ids.duplicate(), "winners": winners.duplicate(),
			"out_players": out_players.duplicate(), "has_out": !out_players.is_empty(),
			"powers": powers.duplicate()})
		if not _battle_is_current(result):
			return false
	return true


#处理不需要战斗胜利即可拿战果的区域（侦察）：所有在场玩家直接获得 _score 点战果

func _resolve_non_battle_area(area:BaseMapArea, player_ids:Array, result:Dictionary) -> bool:
	if not _battle_is_current(result):
		return false
	var score:int = (area._score as BaseNumber).number
	for id in player_ids:
		if not _battle_is_current(result):
			return false
		if score > 0:
			if not _award_score(score, id, result):
				return false
	#这类战区不比威力，但同样要能在战报里看到"谁在这里拿了多少战果"
	result["details_by_area"][area._area_name] = {
		"players": player_ids.duplicate(),
		"effective_players": player_ids.duplicate(),
		"powers": {},
		"winners": player_ids.duplicate(),
		"is_draw": false,
		"needs_win": false,
		"highest_power": 0,
		"event_score": 0,
		"competition_score": score,
		"total_score": score,
		"score_gained": {}
	}
	return true
