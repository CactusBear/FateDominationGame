extends RefCounted

const InitialStateCapture = preload("res://scripts/match/replay_initial_state.gd")
const DISPATCHING_GAME_START := "dispatching_game_start"
const AFTER_GAME_START := "after_game_start"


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
	gp.current_phase_index = -1
	gp.current_phase_player_index = 0
	gp.current_player_id = -1
	TimePointChecker.set_phase_time_points([TimePoints.DAY], context)
	if not gp._progress_context_valid(context):
		return
	TimePointChecker.global_time_point([TimePoints.DAY_END], null, context)
	if not await gp._wait_round_choices(context, serial):
		return
	if gp.climax_keep_counts.has(gp.current_round):
		TimePointChecker.global_time_point([TimePoints.CLIMAX_START], null, context)
		if not await gp._wait_round_choices(context, serial):
			return
		ClimaxResolver.new().exec(gp.climax_keep_counts[gp.current_round], context)
		if not await gp._wait_round_choices(context, serial):
			return
		TimePointChecker.global_time_point([TimePoints.CLIMAX_END], null, context)
		if not await gp._wait_round_choices(context, serial):
			return
	if gp.current_round == gp.total_rounds.number or GameDataManager.get_active_player_ids().size() <= 1:
		gp._round_end_running = false
		gp.end_game(VictoryResolver.new().exec(gp.last_battle_result), context)
		return
	for id in GameDataManager.get_active_player_ids():
		if not gp._progress_context_valid(context):
			return
		var player_data:Dictionary = GameDataManager.find_player_data(id)
		if player_data.is_empty(): return
		var original_location = player_data.get("location")
		SetPlayerData.new().exec("last_turn_location", original_location, id, context)
		SetPlayerData.new().exec("is_battle", false, id, context)
		var removed:Variant = preload("res://scripts/system/operation_router.gd").exec_registered("remove_from_board", [id, context], context)
		if not gp._progress_context_valid(context) or serial != gp._session_serial or not is_same(player_data, GameDataManager.find_player_data(id)):
			return
		if original_location != null and (typeof(removed) != TYPE_BOOL or not removed):
			return
		var discarded:Dictionary = await gp.wait_progress_operation(gp.start_progress_operation("discard_played_cards", [id], context), false)
		if not discarded.get("ok", false) or not gp._progress_context_valid(context):
			return
		preload("res://scripts/system/operation_router.gd").exec_registered("sync_power", [id], context)
		if not gp._progress_context_valid(context):
			return
		(player_data["total_power_bonus"] as BaseNumber).set_num(BaseNumber.new(0))
	if not gp._progress_context_valid(context):
		return
	if not DefeatBuff.clear_all(context): return
	if not gp._progress_context_valid(context):
		return
	var cleared_situation:Dictionary = SituationResolver.new().clear_all(context)
	if not cleared_situation.ok: return
	if not gp._progress_context_valid(context):
		return
	var cleared_events:Dictionary = EventResolver.new().clear_all(context)
	if not cleared_events.ok: return
	if not gp._progress_context_valid(context):
		return
	preload("res://scripts/system/operation_router.gd").exec_registered("restore_location_benefits", [], context)
	if not gp._progress_context_valid(context):
		return
	preload("res://scripts/system/operation_router.gd").exec_registered("change_pl_order", [null, BaseNumber.new(-1)], context)
	if not gp._progress_context_valid(context):
		return
	gp._round_end_running = false
	gp.start_round(context)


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
	if phase["name"] == "battle" and gp._battle_result_state == -1:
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
	if phase["name"] == "battle":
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
	if phase["name"] == "battle" and gp._battle_result_state == BattleResolver.ResultState.SEALED and not gp.is_game_over and gp.battle_broadcast_requires_confirm:
		gp._battle_broadcast_pending = true
		gp._battle_broadcast_confirmed = []
		gp.renew_battle_broadcast_batch()
		return
	gp.advance_phase(context)
