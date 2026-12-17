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
	var score_query:Callable = func(cards:Array, flags:Array) -> float:
		var value:int = baseline
		for i in cards.size():
			value += declared_power(effect._options[cards[i]].get("funcs",[]), effect, {cards[i]:flags[i].quantity}, RESOURCE_VALUES) * int(flags[i].count) if flags[i] is Dictionary else 0
		return value
	var search = Search.new(items,mode_query,legal_query,score_query,Callable(),Callable(),Callable(),node_budget)
	return {"search":search,"baseline":baseline,"force":force,"effect":effect,"empty":empty}

static func complete(state:Dictionary) -> Dictionary:
	if state.has("plan"): return state.plan
	var search = state.search
	var group:Dictionary = search.result().group
	if group.is_empty() or (search.best_score <= state.baseline and not state.force and EffectManager.choice_allows_cancel(state.effect)):
		var declined:Dictionary = state.empty.duplicate(true)
		declined["nodes"] = search.nodes
		declined["timed_out"] = search.timed_out
		return declined
	var selection:Dictionary = {}
	var quantities:Dictionary = {}
	for i in group.cards.size():
		selection[group.cards[i]] = group.hidden[i].count
		quantities[group.cards[i]] = group.hidden[i].quantity
	return {"activate":true, "selection":selection, "quantities":quantities, "estimate":search.best_score, "tier":"B", "nodes":search.nodes, "timed_out":search.timed_out}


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
	return Search.new(candidates,modes,legal,score)

static func choose(candidates:Array,low:int,high:int,required:Array,value:Callable) -> Array:
	return selection_search(candidates,low,high,required,value).run_sync().group.get("cards",[])

static func choose_async(candidates:Array,low:int,high:int,required:Array,value:Callable,tree:SceneTree) -> Dictionary:
	return await run_sliced(selection_search(candidates,low,high,required,value),tree,true)
