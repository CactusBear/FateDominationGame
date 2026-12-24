extends RefCounted

const InitialStateCapture = preload("res://scripts/match/replay_initial_state.gd")
const RoundEndCleanup = preload("res://scripts/system/round_end_cleanup.gd")
const DISPATCHING_GAME_START := "dispatching_game_start"
const AFTER_GAME_START := "after_game_start"


## 把每名玩家从者的 _specials 按 card_deal_rules 发放到对应区域。
## 发出去的是克隆体、模板留在从者身上，避免改到同一组数字/效果或串入下一局。
## player_id 传具体玩家时只发给他一个人（换从者时只重发当事玩家）；
## 缺省 -1 不是全体：由 DealPlayerCards 先解析触发玩家，解析不到就拒绝。
static func deal_player_cards(gp, player_id: int = -1, source_context:Variant = null) -> Dictionary:
	if SessionGeneration.in_private_frame(): return {"ok":false, "context":null, "reason":&"unsupported_domain_runtime_factory"}
	var context:SessionContext = source_context as SessionContext
	if not gp._progress_context_valid(context):
		return {"ok":false, "context":context, "reason":&"unbound_origin"}
	if player_id < 0:
		return {"ok":false, "context":context, "reason":&"missing_player"}
	var ids: Array = [player_id]
	var retired_total:int = 0
	for id in ids:
		if not gp._progress_context_valid(context): return {"ok":false, "context":context, "reason":&"stale_session"}
		var player_data:Dictionary = GameDataManager.find_player_data(id)
		if player_data.is_empty(): return {"ok":false, "context":context, "reason":&"unknown_player"}
		#重发前先把该玩家各牌区里属于“他曾经持有、现已被替换的从者”的牌移出游戏（用户 2026-10-18 口径）。
		var retired:Dictionary = ServantCardRetirement.retire(id, player_data, context)
		if not retired.ok: return retired
		retired_total += int(retired.get("retired", 0))
		var servant = player_data.get("servant")
		if servant == null or not "_specials" in servant: continue
		var prepared:Dictionary = {}
		for rule in gp.card_deal_rules:
			if rule.get("shuffle", false) and not ShuffleArray.can_shuffle():
				return {"ok":false, "context":context, "reason":&"unknown_random_stream"}
			prepared[rule.area] = servant._specials.get(rule.special_key, [])
		# 角色已由 S0 工厂生产；这里只继承 runtime，绝不重配模板/补票。
		var copied:Dictionary = CloneContext.new().copy_result(prepared, context)
		if not copied.ok: return copied
		# 全部洗牌先验成功后再发布区域，未知流拒绝不留下先发布的非洗牌区。
		for rule in gp.card_deal_rules:
			var cards:Array = copied.object[rule.area]
			if rule.get("shuffle", false) and ShuffleArray.new().exec(cards) == null:
				return {"ok":false, "context":context, "reason":&"unknown_random_stream"}
		for rule in gp.card_deal_rules:
			var cards:Array = copied.object[rule.area]
			for card in cards:
				if not gp._progress_context_valid(context): return {"ok":false, "context":context, "reason":&"stale_session"}
				if rule.get("concealed", false): card.set_concealed(true)
			player_data[rule.area] = cards
			for card in cards:
				if not RegisterObjectEffects.can_register_object(card, id, context): return {"ok":false, "context":context, "reason":&"operation_rejected"}
				preload("res://scripts/system/operation_router.gd").exec_registered("register_object_effects", [card, id, context], context)
				if not gp._progress_context_valid(context): return {"ok":false, "context":context, "reason":&"stale_session"}
	return {"ok":true, "context":context, "reason":&"current", "retired":retired_total}


static func start_game(gp, startup_context:Variant = null, initial_state_capture:RefCounted = null, maintenance:Callable = Callable()) -> Dictionary:
	if initial_state_capture != null and (initial_state_capture.get_script() != InitialStateCapture or initial_state_capture.finished): return gp._progress_failure(&"invalid_initial_state_capture")
	if SessionGeneration.in_private_frame(): return gp._progress_failure(&"unsupported_domain_startup_services")
	var prepared:Dictionary = gp.reset_progress(gp.battle_broadcast_requires_confirm, startup_context)
	if not prepared.ok:
		return prepared
	var context:SessionContext = prepared.context
	if not gp._progress_context_valid(context):
		return gp._progress_failure(&"stale_session")
	EffectManager.sync_loaded_effect_pool()
	if not gp._progress_context_valid(context):
		return gp._progress_failure(&"stale_session")
	if not gp._tick_begin_maintenance(maintenance): return gp._progress_failure(&"begin_maintenance_cancelled")
	var events:Dictionary = MapData.reset_event_deck(context)
	if not events.ok: return events
	if not gp._progress_context_valid(context):
		return gp._progress_failure(&"stale_session")
	var situations:Dictionary = MapData.reset_situation_deck(context)
	if not situations.ok: return situations
	if not gp._progress_context_valid(context):
		return gp._progress_failure(&"stale_session")
	if not gp._tick_begin_maintenance(maintenance): return gp._progress_failure(&"begin_maintenance_cancelled")
	for id in GameDataManager.get_active_player_ids():
		var dealt:Dictionary = gp.deal_player_cards(int(id), context)
		if not dealt.ok: return dealt
		if not gp._progress_context_valid(context):
			return gp._progress_failure(&"stale_session")
	if not gp._tick_begin_maintenance(maintenance): return gp._progress_failure(&"begin_maintenance_cancelled")
	TimePointChecker.set_phase_time_points([TimePoints.GAME], context)
	if not gp._progress_context_valid(context):
		return gp._progress_failure(&"stale_session")
	if not EffectManager.defer_until_runtime_guard_complete(Callable(gp, "_dispatch_game_start").bind(context, initial_state_capture, Callable()), context):
		dispatch_game_start(gp, context, initial_state_capture, maintenance)
	if not gp._progress_context_valid(context):
		return gp._progress_failure(&"stale_session")
	if not gp._round_start_state.get("ok", true):
		var failed:Dictionary = gp._round_start_state.duplicate(true)
		failed["context"] = context
		return failed
	return {"ok":true, "context":context, "reason":&"current"}


static func dispatch_game_start(gp, context:SessionContext, initial_state_capture:RefCounted = null, maintenance:Callable = Callable()) -> void:
	var serial:int = gp._session_serial
	var idle:Dictionary = await gp.wait_progress_state({"ok":true, "completed":true, "context":context}, context)
	if not idle.ok: return
	if serial != gp._session_serial or not gp._progress_context_valid(context):
		return
	if not gp._tick_begin_maintenance(maintenance): return
	if initial_state_capture != null:
		var captured:Dictionary = initial_state_capture.capture(context)
		if not gp._tick_begin_maintenance(maintenance): return
		if initial_state_capture.on_captured.is_valid():
			if not captured.get("ok", false):
				return
			if not bool(initial_state_capture.on_captured.call(captured)):
				return
	if not gp._tick_begin_maintenance(maintenance): return
	if serial != gp._session_serial or not gp._progress_context_valid(context): return
	# 监听器能在同步派发内写检查点；此时还不能把时点当成已派发。
	var dispatching := {"ok":true, "completed":false, "phase":DISPATCHING_GAME_START}
	gp._round_start_state = dispatching
	var accepted:bool = TimePointChecker.global_time_point([TimePoints.GAME_START], null, context)
	if not _game_start_state_is_current(gp, dispatching, context): return
	if not accepted:
		gp._round_start_state = {"ok":false, "completed":true, "reason":&"game_start_dispatch_rejected"}
		return
	var pending := {"ok":true, "completed":false, "phase":AFTER_GAME_START}
	gp._round_start_state = pending
	resume_game_start(gp, pending, context, maintenance)


static func _game_start_state_is_current(gp, state:Dictionary, context:SessionContext) -> bool:
	return gp._progress_context_valid(context) and is_same(gp._round_start_state, state)


static func resume_game_start(gp, pending:Dictionary, context:SessionContext, maintenance:Callable = Callable()) -> void:
	# 只有现场派发会安排唤醒；只读还原游标本身不会执行规则。
	if pending.get("phase") != AFTER_GAME_START: return
	while _game_start_state_is_current(gp, pending, context):
		if not (gp._effects_block_progress() or gp._battle_broadcast_pending or gp.get_tree().paused): break
		await gp.get_tree().process_frame
	if not _game_start_state_is_current(gp, pending, context): return
	var keep_going:bool = gp._tick_begin_maintenance(maintenance)
	if not _game_start_state_is_current(gp, pending, context): return
	# 先消费再进入规则；同一待办的另一个唤醒不能再次开回合。
	gp._round_start_state = {}
	if keep_going: gp.start_round(context)


static func resume_round_start(gp, state:Dictionary, context:SessionContext) -> void:
	if not gp._progress_context_valid(context):
		state.merge({"ok":false, "completed":true, "reason":&"stale_session"}, true)
		gp._save_round_start(state)
		return
	while not gp.is_game_over and gp._progress_context_valid(context):
		match state.phase:
			"reset":
				if state.index >= state.players.size():
					state.phase = "window"
					gp._save_round_start(state)
					continue
				var id:int = state.players[state.index]
				state.index += 1
				SetPlayerData.new().exec("temp_locations", [], id, context)
				TimePointChecker.dynamic_time_point([TimePoints.ROUND_START_RESET], id, null, context)
			"window":
				state.phase = "refill_setup"
				TimePointChecker.set_phase_time_points([TimePoints.DAY], context)
			"refill_setup":
				state.players = gp.get_ordered_player_ids()
				state.index = 0
				state.phase = "refill"
			"refill":
				if state.index >= state.players.size():
					state.phase = "situation"
					gp._save_round_start(state)
					continue
				var id:int = state.players[state.index]
				state.index += 1
				var operation:Dictionary = gp.start_progress_operation("refill_hand", [id, GameData.player_hand_limit(id)], context)
				var refill:Dictionary = await gp.wait_progress_operation(operation)
				if not refill.ok:
					state.merge(refill, true)
					gp._save_round_start(state)
					return
			"situation":
				state.phase = "day_start"
				var activation:Dictionary = SituationResolver.new().activate(context)
				var activated:Dictionary = await gp.wait_progress_state(activation, context)
				if not activated.ok:
					state.merge(activated, true)
					gp._save_round_start(state)
					return
			"day_start":
				state.phase = "events"
				TimePointChecker.global_time_point([TimePoints.DAY_START], null, context)
			"events":
				state.phase = "advance"
				var placing:Dictionary = EventResolver.new().place(gp.event_placements, context)
				var placed:Dictionary = await gp.wait_progress_state(placing, context)
				if not placed.ok:
					state.merge(placed, true)
					gp._save_round_start(state)
					return
			"advance":
				state.completed = true
				gp._save_round_start(state)
				gp.advance_phase(context)
				return
		if not gp._progress_context_valid(context):
			return
		gp._save_round_start(state)
		while gp._progress_context_valid(context) and (EffectManager.is_running or EffectManager.is_waiting_for_choice() or gp.get_tree().paused):
			await gp.get_tree().process_frame


static func end_round_body(gp, context:SessionContext, serial:int) -> void:
	if gp.is_game_over:
		return
	gp.current_phase_index = -1
	gp.current_phase_player_index = 0
	gp.current_player_id = -1
	TimePointChecker.set_phase_time_points([TimePoints.DAY], context)
	var valid:Callable = func() -> bool:
		return gp._progress_context_valid(context) and serial == gp._session_serial and not gp.is_game_over
	if not valid.call():
		return
	# 步骤2：将每名御主移出版图（先记录 last_turn_location 并清除交战标记）。
	if not RoundEndCleanup.remove_players_from_board(context, valid):
		return
	if not await gp._wait_round_choices(context, serial):
		return
	# 步骤3：弃置所有激活的局势牌与事件牌，清除回合级【败北】并还原地利基线。
	if not RoundEndCleanup.clear_board_cards_and_round_states(context, valid):
		return
	if not await gp._wait_round_choices(context, serial):
		return
	# 步骤4-5：保持激活残留牌、移出已使用的卡牌级 <每局游戏限一次> 牌、关闭其余非残留牌，
	# 在 RoundEndCleanup.cleanup_played_cards 内完成回合数值还原后再同步威力与加成基线。
	var played_ids:Array = RoundEndCleanup.played_cleanup_player_ids()
	if not await RoundEndCleanup.cleanup_played_cards(gp, played_ids, context, valid, true):
		return
	# 步骤6：结算“回合结束时”效果（含到期效果注销与阶段禁令清理）。
	TimePointChecker.global_time_point([TimePoints.DAY_END], null, context)
	if not await gp._wait_round_choices(context, serial) or not valid.call():
		return
	# 高潮淘汰与淘汰后的残留牌收尾。
	if gp.climax_keep_counts.has(gp.current_round):
		TimePointChecker.global_time_point([TimePoints.CLIMAX_START], null, context)
		if not await gp._wait_round_choices(context, serial) or not valid.call():
			return
		ClimaxResolver.new().exec(gp.climax_keep_counts[gp.current_round], context)
		if not await gp._wait_round_choices(context, serial) or not valid.call():
			return
		TimePointChecker.global_time_point([TimePoints.CLIMAX_END], null, context)
		if not await gp._wait_round_choices(context, serial) or not valid.call():
			return
		var newly_out_ids:Array = RoundEndCleanup.eliminated_residual_player_ids()
		if not newly_out_ids.is_empty():
			if not await RoundEndCleanup.cleanup_played_cards(gp, newly_out_ids, context, valid, false):
				return
	if gp.current_round == gp.total_rounds.number or GameDataManager.get_active_player_ids().size() <= 1:
		gp._round_end_running = false
		gp.end_game(VictoryResolver.new().exec(gp.last_battle_result), context)
		return
	preload("res://scripts/system/operation_router.gd").exec_registered("change_pl_order", [null, BaseNumber.new(-1)], context)
	if not valid.call():
		return
	gp._round_end_running = false
	gp.start_round(context)


# 阶段固定窗口完成后翻计划事件，翻牌完成后派发阶段开始。
static func begin_phase_events(gp, phase:Dictionary, context:SessionContext) -> void:
	var idle:Dictionary = await gp.wait_progress_state({"ok":true, "completed":true, "context":context}, context)
	if not idle.ok or not gp._progress_context_valid(context): return
	if phase.get("reveal_events", false):
		var reveal:Dictionary = EventResolver.new().start_reveal(gp.event_placements, context)
		var revealed:Dictionary = await gp.wait_progress_state(reveal, context)
		if not revealed.ok: return
	if not gp._progress_context_valid(context): return
	if not EffectManager.defer_until_runtime_guard_complete(dispatch_phase_start.bind(gp, phase, context), context):
		dispatch_phase_start(gp, phase, context)


static func dispatch_phase_start(gp, phase:Dictionary, context:SessionContext) -> void:
	var idle:Dictionary = await gp.wait_progress_state({"ok":true, "completed":true, "context":context}, context)
	if not idle.ok or not gp._progress_context_valid(context): return
	TimePointChecker.global_time_point([TimePoints.PHASE_START, phase["start"]], null, context)
	var dispatched:Dictionary = await gp.wait_progress_state({"ok":true, "completed":true, "context":context}, context)
	if not dispatched.ok or not gp._progress_context_valid(context): return
	var advance := Callable(gp, "next_player_in_phase" if phase.get("player_window", true) else "end_phase").bind(context)
	if not EffectManager.defer_until_runtime_guard_complete(advance, context):
		advance.call()


static func phase_is_skipped(gp, round_num:int, phase_index:int) -> bool:
	var names = gp.skipped_phases.get(round_num, [])
	return names is Array and phase_index >= 0 and phase_index < gp.phases.size() \
		and names.has(str(gp.phases[phase_index].get("name", "")))


static func advance_phase(gp, context: SessionContext) -> void:
	const Graph = preload("res://scripts/system/global/match_phase_flow.gd")
	var active_count := 0 if gp.phase_flow.is_empty() else GameDataManager.get_active_player_ids().size()
	gp.current_phase_index = Graph.next_phase(gp.phase_flow, gp.phases, gp.current_phase_index, gp.current_round, active_count)
	gp.current_phase_player_index = 0
	gp.current_player_id = -1
	while gp.current_phase_index < gp.phases.size() and phase_is_skipped(gp, gp.current_round, gp.current_phase_index):
		record_skipped_phase(gp, gp.current_round, gp.current_phase_index)
		gp.current_phase_index = Graph.next_phase(gp.phase_flow, gp.phases, gp.current_phase_index, gp.current_round, active_count)
	if gp.current_phase_index >= gp.phases.size():
		gp.end_round(context)
		return
	gp.begin_phase(context)


# 跳过的阶段没有开始，留一条只展示的事实。跳过战斗时清空上一回合的战果。
static func record_skipped_phase(gp, round_num:int, phase_index:int) -> void:
	var phase_name: String = str(gp.phases[phase_index].get("name", ""))
	if gp.phases[phase_index].get("resolve_battle", false):
		gp.last_battle_result = {}
	preload("res://scripts/match/phase_skip_fact.gd").record(round_num, phase_name)


static func end_phase(gp, source_context:Variant = null) -> void:
	var context:SessionContext = gp._capture_progress_context(source_context)
	if context == null:
		return
	if gp.is_game_over or gp._phase_end_running or gp._effects_block_progress() or gp._battle_broadcast_pending:
		return
	var phase = gp.get_current_phase()
	if phase.is_empty():
		return
	gp._phase_end_pending = true
	gp._phase_end_running = true
	if phase.get("resolve_battle", false) and gp._battle_result_state == -1:
		var outcome:Array = BattleResolver.new().exec_result(GameDataManager.get_board_player_ids(), BaseNumber.new(1))
		if not gp._progress_context_valid(context):
			return
		gp.last_battle_result = outcome[1]
		gp._battle_result_state = outcome[0]
		if gp._battle_result_state == BattleResolver.ResultState.PENDING_POST_BATTLE or gp._battle_result_state == BattleResolver.ResultState.SEALED:
			gp.has_battle_resolved = true
	if gp.is_game_over or gp._effects_block_progress():
		gp._phase_end_running = false
		return
	if phase.get("resolve_battle", false):
		var sealed_state:int = BattleResolver.finalize_result_state(gp.last_battle_result, gp._battle_result_state, context)
		if not gp._progress_context_valid(context):
			return
		gp._battle_result_state = sealed_state
		if gp._battle_result_state != BattleResolver.ResultState.SEALED:
			gp._phase_end_running = false
			return
	if !gp._phase_player_end_dispatched:
		gp._phase_player_end_dispatched = true
		gp._dispatch_player_phase_end(phase, context)
	if not gp._progress_context_valid(context):
		return
	if gp.is_game_over or gp._effects_block_progress():
		gp._phase_end_running = false
		return
	if !gp._phase_end_dispatched:
		gp._phase_end_dispatched = true
		TimePointChecker.global_time_point([TimePoints.PHASE_END, phase["end"]], null, context)
	if not gp._progress_context_valid(context):
		return
	gp._phase_end_running = false
	if gp.is_game_over or gp._effects_block_progress():
		return
	gp._phase_end_pending = false
	if phase.get("resolve_battle", false) and gp._battle_result_state == BattleResolver.ResultState.SEALED and not gp.is_game_over and gp.battle_broadcast_requires_confirm:
		gp._battle_broadcast_pending = true
		gp._battle_broadcast_confirmed = []
		gp.renew_battle_broadcast_batch()
		return
	gp.advance_phase(context)
