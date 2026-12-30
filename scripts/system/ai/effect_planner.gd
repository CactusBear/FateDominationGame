extends RefCounted

const Search = preload("res://scripts/system/ai/group_search.gd")

# AI 策略参数（不是游戏规则，改这里不影响规则层）：
# edit_data_number 改写这些玩家数值字段时，每变化 1 点折算成多少「启发威力」。
# 没列在这里的字段不参与估值（与改前一致）；总威力加成原本就算，系数固定为 1，不在此表。
const RESOURCE_VALUES := {"command_spell_count": 1}

# B 档声明数值估计：威力/魔力增量作启发价值，魔力不冒称已结算威力。
# values：字段名 → 每 1 点折算的启发威力，由调用方传入；默认空＝只认原来的威力/魔力/总威力加成。
# shortcut: 未知/条件/变量链记零；需要真实因果评分时必须先具备严格无副作用沙箱。
static func declared_power(funcs:Array, effect:BaseEffect, quantities:Dictionary = {}, values:Dictionary = {}) -> int:
	var total:int = 0
	for fn in funcs:
		if not fn is BaseFunc or fn._condition != null: continue
		var p:Array = fn._parameters
		var slot:int = 1
		var weight:int = 1
		if fn._name == "edit_data_number":
			if p.is_empty() or not p[0] is String or (p[0] not in ["power","total_power_bonus"] and not values.has(p[0])): continue
			if values.has(p[0]): weight = int(values[p[0]])
			slot = 2
		elif fn._name not in ["edit_power","edit_magic"]: continue
		if p.size() <= slot: continue
		var actor:Variant = p[slot + 1] if p.size() > slot + 1 else -1
		if actor != null and not (actor is int or actor is float): continue
		if actor != null and actor != -1 and actor != effect._trigger_player_id: continue
		var value:Variant = p[slot]
		if value is Dictionary:
			if value.has("number_index"):
				var index:int = int(value.number_index)
				value = effect.numbers[index] if index >= 0 and index < effect.numbers.size() else 0
			elif value.has("option_quantity_index"):
				value = quantities.get(int(value.option_quantity_index), 0)
			else: value = 0
		if value is BaseNumber: total += int(value.number) * weight
		elif value is int or value is float: total += int(value) * weight
	return total

## 只将公开争胜结果改变产生的战果差记为收益。未知威力和胜者替代由现有结算预览处理。
static func power_option_value(effect: BaseEffect, bot_id: int, index: int) -> int:
	var funcs: Array = effect._options[index].get("funcs", [])
	var power_funcs := funcs.filter(func(fn): return fn is BaseFunc and fn._name != "edit_magic")
	var power_delta := declared_power(power_funcs, effect)
	if power_delta <= 0:
		return 0
	var data := GameDataManager.find_player_data(bot_id)
	var base := int(GetPlayerTotalPower.breakdown(bot_id).total)
	var evaluator = load("res://scripts/system/ai/bot_tactical_evaluator.gd")
	var ctx: Dictionary = evaluator.build_context(bot_id, data, GameProgress.current_round, base)
	if not ctx.use_score_core or not ctx.area_spec.needs_win or ctx.area_spec.players.size() < 2:
		return 0
	var estimate = preload("res://scripts/system/ai/bot_score_estimator.gd")
	var powers: Dictionary = ctx.baseline_powers.duplicate()
	var before: Dictionary = estimate.estimate_area_outcome(ctx.area_spec, powers, ctx.battle_scoring, bot_id)
	powers[bot_id] = base + power_delta
	var after: Dictionary = estimate.estimate_area_outcome(ctx.area_spec, powers, ctx.battle_scoring, bot_id)
	if not before.ok or not after.ok or before.degraded or after.degraded:
		return 0
	return maxi(0, int(after.my_gain) - int(before.my_gain))


static func relocation_gain(effect: BaseEffect, bot_id: int, spec: Dictionary) -> int:
	var source: Dictionary = SessionGeneration.origin_of(effect)
	if not source.ok:
		return 0
	const Seats = preload("res://scripts/match/match_seat_query.gd")
	const Builder = preload("res://scripts/match/view_builder.gd")
	const Move = preload("res://scripts/system/ai/bot_move_planner.gd")
	var query = Seats.new(Builder.new(), source.context)
	var best := 0
	for slot in query.location_candidates({"effect": effect, "spec": spec}).values():
		best = maxi(best, Move.relocation_value(bot_id, slot))
	return floori(best / 100.0)


static func _spell_gains(effect: BaseEffect, bot_id: int, force: bool) -> Dictionary:
	var gate = preload("res://scripts/system/ai/bot_action_gate.gd")
	if force or not gate.effect_spends_command_spell(effect) or effect._max_choices != 1:
		return {}
	var data := GameDataManager.find_player_data(bot_id)
	var gains := {}
	for index in effect._options.size():
		if not EffectManager.is_option_available(effect, index, 1):
			continue
		var funcs: Array = effect._options[index].get("funcs", [])
		var magic: float = gate._sum_edit_magic(funcs, effect)
		if magic > 0.0:
			gains[index] = 1 if gate.command_spell_unlocks_play(bot_id, data, data.magic.number, magic) else 0
		elif effect._options[index].get("select_location") is Dictionary:
			gains[index] = relocation_gain(effect, bot_id, effect._options[index].select_location)
		else:
			gains[index] = power_option_value(effect, bot_id, index)
	return gains


static func prepare(effect:BaseEffect, bot_id:int, force:bool = false, node_budget:int = Search.NODE_BUDGET) -> Dictionary:
	var baseline:int = int(GetPlayerTotalPower.breakdown(bot_id).total)
	var empty := {"activate":false, "selection":{}, "quantities":{}, "estimate":baseline, "tier":"B"}
	if not EffectManager.can_pay_effect_cost(effect): return {"plan":empty}
	if not effect.has_options():
		var delta:int = declared_power(effect._funcs, effect, {}, RESOURCE_VALUES)
		return {"plan":{"activate":force or delta > 0 or not EffectManager.choice_allows_cancel(effect), "selection":{}, "quantities":{}, "estimate":baseline + delta, "tier":"B"}}
	var items:Array = range(effect._options.size())
	var mode_query:Callable = func(cards:Array, flags:Array, index:int) -> Array:
		var used:int = 0
		for flag in flags: used += int(flag.count)
		var cap:int = node_budget
		for limit in [effect._max_choices, effect._max_total_uses - EffectManager.get_total_use_count(effect) if effect._max_total_uses != -1 else -1, EffectManager.get_source_resource_level(effect)]:
			if limit != -1: cap = mini(cap, maxi(0, int(limit) - used))
		var opt:Dictionary = effect._options[index]
		if int(opt.get("max_uses",-1)) != -1: cap = mini(cap, int(opt.max_uses) - EffectManager.get_option_use_count(effect,index))
		var result:Array = []
		var bounds:Array = opt.get("quantity_range", [0,0])
		# shortcut: 不限次数/数量空间只展开节点预算内前缀；有精确效果模拟时再升级。
		for count in range(1, maxi(0,cap) + 1):
			if not EffectManager.is_option_available(effect,index,count): break
			for quantity in range(int(bounds[0]), mini(int(bounds[1]) + 1, int(bounds[0]) + node_budget)):
				result.append({"count":count, "quantity":quantity})
				if result.size() >= node_budget: return result
		return result
	var legal_query:Callable = func(cards:Array, flags:Array) -> bool:
		var selection:Dictionary = {}
		for i in cards.size(): selection[cards[i]] = int(flags[i].count)
		return EffectManager.validate_selection(effect,selection)
	var gains := _spell_gains(effect, bot_id, force)
	var score_query:Callable = func(cards:Array, flags:Array) -> float:
		var value:int = baseline
		for i in cards.size():
			if gains.has(cards[i]):
				value += int(gains[cards[i]])
				continue
			value += declared_power(effect._options[cards[i]].get("funcs",[]), effect, {cards[i]:flags[i].quantity}, RESOURCE_VALUES) * int(flags[i].count) if flags[i] is Dictionary else 0
		return value
	var search = Search.new(items,mode_query,legal_query,score_query,Callable(),Callable(),Callable(),node_budget)
	return {"search":search,"baseline":baseline,"force":force,"effect":effect,"empty":empty}

## 复用选项搜索结果判定与返回值拼装（同步与后台快照两条路径共用）。
static func _finalize_option_search(search, baseline: int, force: bool, allow_cancel: bool) -> Dictionary:
	var group: Dictionary = search.result().group
	if group.is_empty() or (search.best_score <= baseline and not force and allow_cancel):
		return {"activate": false, "selection": {}, "quantities": {}, "estimate": baseline, "tier": "B", "nodes": search.nodes, "timed_out": search.timed_out}
	var selection: Dictionary = {}
	var quantities: Dictionary = {}
	for i in range(group.cards.size()):
		var idx: int = int(group.cards[i])
		selection[idx] = int(group.hidden[i].count)
		quantities[idx] = int(group.hidden[i].quantity)
	return {"activate": true, "selection": selection, "quantities": quantities, "estimate": search.best_score, "tier": "B", "nodes": search.nodes, "timed_out": search.timed_out}

static func complete(state:Dictionary) -> Dictionary:
	if state.has("plan"): return state.plan
	return _finalize_option_search(state.search, state.baseline, state.force, EffectManager.choice_allows_cancel(state.effect))


static func plan(effect:BaseEffect, bot_id:int, force:bool = false, node_budget:int = Search.NODE_BUDGET) -> Dictionary:
	var state:Dictionary = prepare(effect,bot_id,force,node_budget)
	if state.has("search"):
		while not state.search.done: state.search.advance()
	return complete(state)

static func run_sliced(search,tree:SceneTree,greedy:bool = false) -> Dictionary:
	var projector = load("res://scripts/match/rule_state.gd")
	var ids = preload("res://scripts/match/net_ids.gd").new()
	var before = null
	while not search.done:
		if greedy and not search.greedy_done: search.greedy_advance()
		else: search.advance()
		if not search.done:
			# 首次让出帧前局面不可能被外部改动，基线推迟到此刻拍：一帧内算完的搜索不拍快照。
			if before == null: before = projector.capture(ids)
			await tree.process_frame
	# 整局快照约 0.4s/次，只在结束时比一次（不再每帧比）；直接比字典，省去约 0.2s 的序列化。
	# 中途变化仍会被发现并作废，提交时规则另有校验。
	# shortcut: 中途改动又改回会漏检，等回放方案的局面版本号落地后改为比版本号。
	if before != null and projector.capture(ids) != before:
		search.cancelled = true
	return search.result()

static func plan_async(effect:BaseEffect,bot_id:int,tree:SceneTree,force:bool = false) -> Dictionary:
	var state:Dictionary = prepare(effect,bot_id,force)
	if state.has("search"):
		var result:Dictionary = await run_sliced(state.search,tree)
		if result.cancelled or not effect.runtime_source_status().ok: return {"cancelled":true}
	return complete(state)
static func selection_search(candidates:Array,low:int,high:int,required:Array,value:Callable):
	var cap:int = candidates.size() if high == -1 else mini(high,candidates.size())
	var legal:Callable = func(cards:Array, _flags:Array) -> bool:
		if cards.size() < low or cards.size() > cap: return false
		for card in required:
			if not cards.has(card): return false
		return true
	var modes:Callable = func(cards:Array,_flags:Array,item) -> Array:
		var missing:int = 0
		for card in required:
			if not cards.has(card) and card != item: missing += 1
		return [false] if cards.size() + 1 + missing <= cap else []
	var score:Callable = func(cards:Array, _flags:Array) -> float:
		var total:float = 0
		for card in cards: total += float(value.call(card))
		return total
	var search := Search.new(candidates,modes,legal,score)
	if low == 0 and required.is_empty():
		search.seed_empty()
	return search

static func choose(candidates:Array,low:int,high:int,required:Array,value:Callable) -> Array:
	return selection_search(candidates,low,high,required,value).run_sync().group.get("cards",[])

static func choose_async(candidates:Array,low:int,high:int,required:Array,value:Callable,tree:SceneTree) -> Dictionary:
	return await run_sliced(selection_search(candidates,low,high,required,value),tree,true)

## 将无动态回调的选项规划快照成纯值数组，供 WorkerThreadPool 在后台线程中零全局依赖执行。
static func try_build_option_snapshot(effect:BaseEffect, bot_id:int, force:bool = false, node_budget:int = Search.NODE_BUDGET) -> Dictionary:
	if effect == null or not effect.has_options():
		return {}
	if not EffectManager.can_pay_effect_cost(effect):
		return {}
	# 含前置激活条件或其他动态约束的选项退回主线程走 EffectManager.validate_selection，不复制规则判断。
	for opt in effect._options:
		if opt is Dictionary and not (opt.get("activation_requirements", []) as Array).is_empty():
			return {}
	var baseline:int = int(GetPlayerTotalPower.breakdown(bot_id).total)
	var total_cap:int = node_budget
	var max_total:int = effect._max_total_uses - EffectManager.get_total_use_count(effect) if effect._max_total_uses != -1 else -1
	for limit in [effect._max_choices, max_total, EffectManager.get_source_resource_level(effect)]:
		if limit != -1:
			total_cap = mini(total_cap, maxi(0, int(limit)))
	var max_choices:int = int(effect._max_choices)
	var options_plain:Array = []
	var gains := _spell_gains(effect, bot_id, force)
	for index in range(effect._options.size()):
		var opt:Dictionary = effect._options[index]
		var bounds:Array = opt.get("quantity_range", [0, 0])
		if bounds.size() < 2:
			bounds = [0, 0]
		var opt_cap:int = total_cap
		var opt_max:int = int(opt.get("max_uses", -1))
		if opt_max != -1:
			opt_cap = mini(opt_cap, maxi(0, opt_max - EffectManager.get_option_use_count(effect, index)))
		var modes:Array = []
		for count in range(1, maxi(0, opt_cap) + 1):
			if not EffectManager.is_option_available(effect, index, count):
				break
			for q in range(int(bounds[0]), mini(int(bounds[1]) + 1, int(bounds[0]) + node_budget)):
				var gain:int = int(gains[index]) if gains.has(index) else declared_power(opt.get("funcs", []), effect, {index: q}, RESOURCE_VALUES) * count
				modes.append({"count": count, "quantity": q, "gain": gain})
				if modes.size() >= node_budget:
					break
			if modes.size() >= node_budget:
				break
		options_plain.append({"index": index, "modes": modes})
	return {
		"baseline": baseline,
		"force": force,
		"allow_cancel": EffectManager.choice_allows_cancel(effect),
		# 与 option_rules.gd:validate_selection 的 selection.is_empty() 拒绝口径一致。
		"min_choices": 1,
		"max_choices": max_choices,
		"total_cap": total_cap,
		"options": options_plain,
		"node_budget": node_budget,
	}

## 纯线程安全：只读取纯值 option snapshot，不触碰任何全局单例或 EffectManager。
static func run_option_snapshot(snapshot:Dictionary, cancel_box:Dictionary = {}) -> Dictionary:
	var options_plain:Array = snapshot.get("options", [])
	var items:Array = range(options_plain.size())
	var baseline:int = int(snapshot.get("baseline", 0))
	var min_choices:int = int(snapshot.get("min_choices", 0))
	var max_choices:int = int(snapshot.get("max_choices", -1))
	var total_cap:int = int(snapshot.get("total_cap", 0))
	var budget:int = int(snapshot.get("node_budget", Search.NODE_BUDGET))
	var mode_query:Callable = func(_cards:Array, flags:Array, index:int) -> Array:
		var used:int = 0
		for flag in flags: used += int(flag.count)
		var rem:int = total_cap - used
		var out:Array = []
		for m in options_plain[index].modes:
			if int(m.count) <= rem:
				out.append(m)
		return out
	var legal_query:Callable = func(_cards:Array, flags:Array) -> bool:
		var total:int = 0
		for flag in flags: total += int(flag.count)
		if total < min_choices: return false
		if max_choices != -1 and total > max_choices: return false
		return total <= total_cap
	var score_query:Callable = func(_cards:Array, flags:Array) -> float:
		var value:int = baseline
		for flag in flags: value += int(flag.gain)
		return value
	var current_fn := Callable()
	if not cancel_box.is_empty():
		current_fn = func() -> bool:
			return not bool(cancel_box.get("cancelled", false))
	var search = Search.new(items, mode_query, legal_query, score_query, Callable(), Callable(), current_fn, budget)
	while not search.done:
		search.advance()
	return _finalize_option_search(search, baseline, bool(snapshot.get("force", false)), bool(snapshot.get("allow_cancel", true)))
