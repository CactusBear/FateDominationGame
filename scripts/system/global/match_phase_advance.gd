extends RefCounted

const Graph = preload("res://scripts/system/global/match_phase_flow.gd")
const Budget = preload("res://scripts/match/rule_budget.gd")
const Flow = preload("res://scripts/system/global/game_progress_flow.gd")
const Choice = preload("res://scripts/system/global/match_phase_choice.gd")
const SYNC_ADVANCE := &"phase_sync_advance"

static func advance(gp, source_context: Variant) -> void:
	var context: SessionContext = gp._capture_progress_context(source_context)
	if context == null or gp.is_game_over or gp._phase_end_running or gp._battle_broadcast_pending: return
	if gp._phase_end_pending:
		gp.end_phase(context)
		return
	# 无玩家窗口、无等待的阶段可同步结束。交还外层循环，避免递归和重置预算。
	var active: Dictionary = gp.get_meta(SYNC_ADVANCE, {})
	if is_same(active.get("context"), context):
		active.again = true
		return
	run(gp, context)

static func begin(gp, source_context: Variant) -> void:
	var context: SessionContext = gp._capture_progress_context(source_context)
	if context == null: return
	var phase: Dictionary = gp.get_current_phase()
	if phase.is_empty(): return
	# 仅新进入战斗阶段时解除上次封存，阶段收尾续行仍沿用本次结果。
	if phase.get("resolve_battle", false) and gp.battle_resolution_state() == BattleResolver.ResultState.SEALED:
		gp._battle_result_state = -1
	gp._phase_end_pending = false
	gp._phase_end_dispatched = false
	gp._phase_player_end_dispatched = false
	GameLog.set_context(gp.current_round, str(phase.get("name", "")))
	var points := [TimePoints.DAY, TimePoints.PHASE, phase.mid]
	points.append(TimePoints.CLIMAX if gp.is_climax_round() else TimePoints.NON_CLIMAX)
	TimePointChecker.set_phase_time_points(points, context)
	if not gp._progress_context_valid(context): return
	var reveal := Flow.begin_phase_events.bind(gp, phase, context)
	if not EffectManager.defer_until_runtime_guard_complete(reveal, context): reveal.call()

static func resume(gp) -> bool:
	var context: SessionContext = gp._capture_progress_context()
	if context == null or not gp.phase_flow_pending.get("paused", false) or gp.is_game_over: return false
	run(gp, context, true)
	return true

static func run(gp, context: SessionContext, resume := false) -> void:
	var pending: Dictionary = gp.phase_flow_pending
	if not pending.is_empty() and not resume: return
	var budget := Budget.new()
	if not gp.phase_flow.is_empty():
		var guard := EffectManager.runtime_guard_status()
		budget.configure({"enabled":guard.enabled, "steps":guard.steps, "seconds":guard.seconds})
	while gp._progress_context_valid(context) and not gp.is_game_over:
		if gp.current_phase_index < 0 and pending.is_empty() and not gp.phase_flow_counts.is_empty(): gp.phase_flow_counts = {}
		if not await _select_phase(gp, context, budget.checkpoint, pending): return
		pending = {}
		gp.current_phase_player_index = 0
		gp.current_player_id = -1
		while gp.current_phase_index < gp.phases.size() and Flow.phase_is_skipped(gp, gp.current_round, gp.current_phase_index):
			Flow.record_skipped_phase(gp, gp.current_round, gp.current_phase_index)
			if not await _select_phase(gp, context, budget.checkpoint, {}): return
		# 只在同步调用栈上保留推进请求。等待玩家、效果或战报时立即释放。
		var active := {"context":context,"again":false}
		gp.set_meta(SYNC_ADVANCE, active)
		if gp.current_phase_index >= gp.phases.size(): gp.end_round(context)
		else: gp.begin_phase(context)
		gp.remove_meta(SYNC_ADVANCE)
		if not active.again: return


static func _select_phase(gp, context: SessionContext, checkpoint: Callable, pending: Dictionary) -> bool:
	if gp.phase_flow.is_empty():
		gp.current_phase_index += 1
		return true
	var state := pending if not pending.is_empty() else {"counts":gp.phase_flow_counts}
	var selection: Dictionary
	while true:
		if state.get("operation", false):
			selection = state.duplicate()
			selection.erase("paused")
		else:
			selection = Graph.traverse(gp.phase_flow, gp.phases, gp.current_phase_index, gp.current_round,
				GameDataManager.get_active_player_ids().size(), state, checkpoint)
		if not selection.get("operation", false): break
		var node: Dictionary = gp.phase_flow.nodes[selection.cursor]
		if not await _apply_operation(gp, context, node, selection, checkpoint): return false
		state = {"cursor":node.next,"counts":selection.counts,"loop":selection.loop}
	if selection.get("waiting", false):
		if GameDataManager.get_active_player_ids().is_empty():
			gp.phase_flow_pending = {}
			gp.current_phase_index = gp.phases.size()
			return true
		gp.phase_flow_pending = selection
		_resume_choice(gp, selection, context)
		return false
	if selection.get("paused", false):
		gp.phase_flow_pending = selection
		return false
	if not gp.phase_flow_pending.is_empty(): gp.phase_flow_pending = {}
	if selection.counts != gp.phase_flow_counts: gp.phase_flow_counts = selection.counts
	gp.current_phase_index = selection.stage
	return true


static func _apply_operation(gp, context: SessionContext, node: Dictionary, state: Dictionary, checkpoint: Callable) -> bool:
	if not state.has("targets"):
		var active := GameDataManager.get_active_player_ids()
		state.targets = active.slice(0, 1) if node.target == "first_active" else active
		state.index = 0
	# 首个目标由遍历节点时的预算覆盖。每个后续目标都有独立的续行位置。
	while state.index < state.targets.size():
		if state.index > 0 and not checkpoint.call():
			gp.phase_flow_pending = state.merged({"paused":true})
			return false
		var id: int = state.targets[state.index]
		var running := state.merged({"index":state.index + 1}, true)
		gp.phase_flow_pending = running
		var op: Dictionary = gp.start_progress_operation(node.func_name, Graph.parameters(node, id), context)
		var result: Dictionary = await gp.wait_progress_operation(op, false)
		if not gp._progress_context_valid(context) or gp.is_game_over or not is_same(running, gp.phase_flow_pending): return false
		if not result.ok:
			gp.phase_flow_pending = state.merged({"paused":true, "error":str(result.get("reason", node.func_name))}, true)
			return false
		state = running
	return true


static func _resume_choice(gp, waiting: Dictionary, context: SessionContext) -> void:
	var outcome := await Choice.request(gp, gp.phase_flow.nodes[waiting.cursor], context)
	_continue_choice(gp, waiting, context, outcome)


static func restore_choice(gp, context: SessionContext) -> bool:
	var waiting: Dictionary = gp.phase_flow_pending
	if waiting.get("operation", false):
		var action = gp.phase_flow.get("nodes", {}).get(waiting.get("cursor"))
		if not action is Dictionary or action.get("type") != "operation" or not waiting.get("targets") is Array \
				or not waiting.get("index") is int or waiting.index < 0 or waiting.index > waiting.targets.size(): return false
		if not waiting.get("paused", false): _wait_restored_operation(gp, waiting, context)
		return true
	if not waiting.get("waiting", false): return true
	var node = gp.phase_flow.get("nodes", {}).get(waiting.get("cursor"))
	var choice: BaseEffect = EffectManager.waiting_effect
	if not node is Dictionary or node.get("type") != "choice" or choice == null \
			or choice._name != "progress:ask_player_option_choice" or choice._options.size() != node.options.size(): return false
	_wait_restored_choice(gp, waiting, context, node, choice)
	return true


static func _wait_restored_operation(gp, waiting: Dictionary, context: SessionContext) -> void:
	var idle: Dictionary = await gp.wait_progress_state({"ok":true,"completed":true,"context":context}, context)
	if idle.ok and is_same(gp.phase_flow_pending, waiting): run(gp, context, true)


static func _wait_restored_choice(gp, waiting: Dictionary, context: SessionContext, node: Dictionary, choice: BaseEffect) -> void:
	var idle: Dictionary = await gp.wait_progress_state({"ok":true,"completed":true,"context":context}, context)
	if idle.ok: _continue_choice(gp, waiting, context, Choice.resolve(node, choice))


static func _continue_choice(gp, waiting: Dictionary, context: SessionContext, outcome: Dictionary) -> void:
	if not gp._progress_context_valid(context) or not is_same(gp.phase_flow_pending, waiting) or not outcome.ok: return
	var state := waiting.duplicate()
	state.erase("waiting")
	state.cursor = outcome.next
	gp.phase_flow_pending = state
	run(gp, context, true)
