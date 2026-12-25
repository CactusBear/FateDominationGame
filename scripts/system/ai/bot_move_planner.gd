extends RefCounted

## AI 常规移动候选与规划：复用到目标的稳定最短路报价，只产出可经权威复核的完整移动意图。
const Route = preload("res://scripts/system/move_route.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")

# 同一回合同一玩家在本机推进中最多尝试一次主动常规移动，防止移动失败或环形图反复重试导致卡死。
static var _move_attempt_scope: String = ""

static func clear_attempts() -> void:
	_move_attempt_scope = ""

static func _attempt_scope(player_id: int) -> String:
	return "%d:%s:%d" % [GameProgress.current_round, str(GameProgress.get_current_phase().get("name", "")), player_id]

static func get_attempt_scope() -> String:
	return _move_attempt_scope

static func set_attempt_scope(scope: String) -> void:
	_move_attempt_scope = scope

static func mark_attempted(player_id: int) -> void:
	_move_attempt_scope = _attempt_scope(player_id)

static func has_attempted(player_id: int) -> bool:
	return _move_attempt_scope == _attempt_scope(player_id)

## 列出当前座位所有可支付、可落位的目标及对应最优路线（已按总费用、步数、稳定边 ID 决胜）。
static func available_moves(player_id: int, context: Variant) -> Array:
	var data: Dictionary = GameDataManager.find_player_data(player_id)
	if data.is_empty() or bool(data.get("is_out", false)): return []
	var start := AreaActionRules.current_area(data)
	if start == null or not SetLocation.current_map_location(data.get("location")): return []
	var graph := Route.build_graph(data, start)
	var best := Route.shortest_paths(graph, start._area_id, {}, false)
	var result := []
	for area in MapData.areas:
		if area == start or not best.has(area._area_id): continue
		var quote := AreaActionRules.move_quote(player_id, area, context, best[area._area_id].edges)
		if not quote.ok: continue
		result.append({
			"origin": quote.origin,
			"target": quote.target,
			"landing": quote.seat,
			"edges": quote.edges.duplicate(),
			"cost": quote.cost,
		})
	return result


## 战术评估是否移动：仅在目标区域综合效用明显优于当前站位且留足出牌余量时返回合法移动意图；
## 无可行路线或留在原地更优时返回空字典，确保 AI 绝不卡死在移动决策。
static func choose_move(player_id: int, context: Variant) -> Dictionary:
	if has_attempted(player_id): return {}
	var candidates := available_moves(player_id, context)
	if candidates.is_empty(): return {}
	var data: Dictionary = GameDataManager.find_player_data(player_id)
	var current_area := AreaActionRules.current_area(data)
	if current_area == null: return {}
	# 已交战或常规出牌已完成时不主动常规移动；非有效行动阶段也由 move_quote 拒绝。
	if RegularPlay.completed(player_id): return {}
	# 当前站位若由部署获得有效席位地利，离开会失去该地利；常规移动落点按规则不提供席位地利。
	var current_benefit: int = GetEffectiveLocationBenefit.new().exec(player_id)
	var current_value: int = _area_score_units(player_id, current_area, current_benefit)
	var magic_num: float = float(data.magic.number) if data.get("magic") is BaseNumber else 0.0
	var immune: bool = bool(data.get("is_magic_immune", false))
	var best_intent := {}
	var best_gain: int = 0
	for intent in candidates:
		var cost: int = int(intent.cost)
		var after_magic: float = magic_num if immune else magic_num - float(cost)
		# 移动后若进入战场但魔力耗尽且手牌无零费牌，避免白送威力
		if not immune and intent.target._score_need_win and after_magic <= 0.0 and not Evaluator.has_affordable_hand_faceup(data, 0.0):
			continue
		var gain: int = _area_score_units(player_id, intent.target, 0) - current_value - cost * 85
		if gain <= 0: continue
		if best_intent.is_empty() or gain > best_gain or (gain == best_gain and _better_intent(intent, best_intent)):
			best_gain = gain
			best_intent = intent
	return best_intent


# 用百分位整数（1 战果 = 100 单位）计算精确全序收益，避免浮点容差破坏传递性。
static func _area_score_units(player_id: int, area: BaseMapArea, effective_benefit: int) -> int:
	var event_score: int = 0
	for ev in area._events:
		if ev is BaseEvent and not ev._is_concealed and ev._score is BaseNumber:
			event_score += int(round(float(ev._score.number) * 100.0))
	var rivals: int = Evaluator.rival_count_in_area(player_id, area)
	var base_score: int = int(round(float(area._score.number) * 100.0)) if area._score is BaseNumber else 0
	var value: int = event_score
	if area._score_need_win:
		# 需争胜区域：有对手时计竞争战果，无对手时计基本驻防期望
		value += int(base_score * (75 if rivals > 0 else 35) / 100)
	else:
		# 非争胜区域：直接按战区印刷/当前战果估值
		value += base_score
	value += effective_benefit * 25
	return value


static func _better_intent(a: Dictionary, b: Dictionary) -> bool:
	if Route.better_record({"cost":a.cost, "steps":a.edges.size(), "edges":a.edges}, {"cost":b.cost, "steps":b.edges.size(), "edges":b.edges}):
		return true
	if a.cost == b.cost and a.edges == b.edges:
		return str(a.target._area_id) < str(b.target._area_id)
	return false


static func move_succeeded(outcome: Variant, data: Dictionary, intent: Dictionary) -> bool:
	var landed: BaseLocation = data.get("location") as BaseLocation
	return outcome == true or (outcome == null and landed != intent.origin and landed == intent.landing)


static func execute_move(player_id: int, context: Variant) -> bool:
	var intent: Dictionary = choose_move(player_id, context)
	if intent.is_empty(): return false
	mark_attempted(player_id)
	var data: Dictionary = GameDataManager.find_player_data(player_id)
	return move_succeeded(MatchCommands.new().move(intent, player_id, context), data, intent)
