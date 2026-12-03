class_name AddEventFromDeck
extends RefCounted

#从事件牌堆头真消耗抽一张事件牌挂到指定战区。局势牌「于某战场增加一张事件牌」
#（新都之战/深山町的杀人魔/转机/命运之夜等）都走这里，add_count 由调用方传入，不写死几张。
#事件牌堆里的牌已是开局或重洗时构建的本局独立实例，直接弹出上场；
#牌堆耗尽时通过 reshuffle_event_discard 把事件弃牌堆洗混重组成新牌堆，双空时安全停止。
#concealed=false：正面事件牌明置进场
func exec(map_area:BaseMapArea, add_count:int = 1, concealed:bool = false):
	var state:Dictionary = start(map_area, add_count, concealed)
	if not state.get("ok", true): return state
	return state.placed


## 异步消费方保留状态，completed 为真后 placed 才是最终数量。
func start(map_area:BaseMapArea, add_count:int = 1, concealed:bool = false) -> Dictionary:
	var captured:Dictionary = EffectManager.execution_context()
	if not captured.ok: return captured
	var context:SessionContext = captured.context
	var state:Dictionary = {"area": map_area, "count": maxi(add_count, 0), "concealed": concealed, "placed": 0, "completed": false, "deck": MapData.event_deck, "events": map_area._events if map_area != null else [], "areas": MapData.areas}
	if map_area == null:
		state.completed = true
		return state
	state = EffectManager.record_loop_state(state, self)
	if state.is_empty() or not is_same(state.get("context"), context):
		return DrawCardFromPlDeckToHand.rejection(context, &"unbound_origin")
	var outcome = _resume_add(state)
	if outcome is Dictionary and not outcome.get("ok", true): return outcome
	var returned:Dictionary = _state_source_status(state)
	if not returned.ok: return returned
	return state


static func _resume_add(state:Dictionary):
	while true:
		var source:Dictionary = _state_source_status(state)
		if not source.ok: return source
		# 原来源复核优先；业务拒绝已经终止这个游标，预算恢复不能把它重试成成功。
		if not state.get("ok", true): return state
		if state.placed >= state.count: break
		if not EffectManager.runtime_guard_checkpoint(state):
			var checkpoint_source:Dictionary = _state_source_status(state)
			if not checkpoint_source.ok: return checkpoint_source
			return
		if state.deck.is_empty():
			var reshuffled = preload("res://scripts/system/operation_router.gd").exec_registered("reshuffle_event_discard", [state.context], state.context)
			if reshuffled is Dictionary and not reshuffled.get("ok", true):
				return reshuffled
			var after_reshuffle:Dictionary = _state_source_status(state)
			if not after_reshuffle.ok: return after_reshuffle
			if state.deck.is_empty():
				break
		var event = state.deck.pop_front() as BaseEvent
		SetLocation.ReplayChanges.track_container(state.deck)
		# 事件牌直接消耗自本局牌堆；未绑定或来源失配时拒绝，不为旧对象补票。
		if event == null or not SetCardConcealed.source_is_current(event, state.context):
			return DrawCardFromPlDeckToHand.rejection(state.context, &"unbound_origin")
		preload("res://scripts/system/operation_router.gd").exec_registered("add_map_area_events", [state.area, event], state.context)
		var added:Dictionary = _state_source_status(state)
		if not added.ok: return added
		var concealed = preload("res://scripts/system/operation_router.gd").exec_registered("set_card_concealed", [event, state.concealed, -1, state.context], state.context)
		var flipped:Dictionary = _state_source_status(state)
		if not flipped.ok: return flipped
		if concealed != true: return DrawCardFromPlDeckToHand.rejection(state.context, &"unbound_origin")
		#暗置牌放置时不派发"本牌亮出时"：牌没亮出，提前执行等于泄露暗置信息（ActionPhase 翻开时才派）
		state.placed += 1
		var entered_ok:bool = true
		if not state.concealed: entered_ok = EventResolver.new().register_entered(event, state.context)
		var entered:Dictionary = _state_source_status(state)
		if not entered.ok: return entered
		if not entered_ok:
			# 同一个原生游标保存终止拒绝；placed 是已落事实，不是完成证明。
			# completed 保持 false，既有原生帧恢复器会拒绝未完成尾部，不能宣布数量成功。
			state["ok"] = false
			state["status"] = "REJECTED"
			state["reason"] = &"unbound_origin"
			state["changed"] = state.placed > 0
			return state
		if EffectManager.defer_until_runtime_guard_complete(Callable(AddEventFromDeck, "_resume_add").bind(state)):
			return
	state.completed = true


static func _state_source_status(state:Dictionary) -> Dictionary:
	var source:Dictionary = DrawCardFromPlDeckToHand.source_status(state.get("context"))
	if not source.ok: return source
	if not state.has_all(["area", "placed", "count", "deck", "events", "areas"]) or state.area == null:
		return DrawCardFromPlDeckToHand.rejection(state.get("context"), &"unbound_origin")
	if not is_same(state.deck, MapData.event_deck) or not is_same(state.areas, MapData.areas) or not is_same(state.events, state.area._events):
		return DrawCardFromPlDeckToHand.rejection(state.context, &"unbound_origin")
	return source
