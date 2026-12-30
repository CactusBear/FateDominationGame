class_name MatchDriver
extends RefCounted

## 无界面的单局推进器。界面节奏闸门由调用者维护，不把窗口状态带入规则。
const Seats = preload("res://scripts/match/seat_controller.gd")
const EffectPlanner = preload("res://scripts/system/ai/effect_planner.gd")
const BotWorker = preload("res://scripts/system/ai/bot_worker.gd")
const BotJobBridge = preload("res://scripts/system/ai/bot_job_bridge.gd")
const BotMovePlanner = preload("res://scripts/system/ai/bot_move_planner.gd")
const BotShortPlan = preload("res://scripts/system/ai/bot_short_plan.gd")
const GroupSearchRef = preload("res://scripts/system/ai/group_search.gd")

signal state_changed
signal ai_turn_started(player_id: int)
signal ai_played_card(player_id: int, card: BaseCard)

var seats = Seats.new()
var step_interval: float = 0.7
var _cooldown: float = 0.0
var _acting: bool = false
var _answering_effect:bool = false
var _answering_selection:bool = false
var _location_query_source: Dictionary = {}
var _location_query_spec: Dictionary = {}
var source_context: SessionContext = null
var _seat_query: MatchSeatQuery
var _ai_worker := BotWorker.new()
var _effect_force_map: Dictionary = {}
var _ai_regular_play_fault := false
var _regular_play_attempt_signature: Array = []
var _rejected_regular_play_groups: Dictionary = {}
var _short_plan := BotShortPlan.new()
# AI 每次出牌搜索的节点预算；默认与正式 AI 相同，调用方可调小（测试墙钟）。
var ai_search_budget: int = GroupSearchRef.NODE_BUDGET
var ai_search_timeout_usec: int = GroupSearchRef.TIMEOUT_USEC
var ai_fast_mode: bool = false
## 教学模式下关闭人类席位的无动作自动结束阶段，让玩家自行阅读当前局面并点击「结束阶段」。
var auto_end_human_phase: bool = true

func _init(seat_table = null, captured_context: SessionContext = null) -> void:
	if seat_table != null:
		seats = seat_table
	# 创建边界保存成功开局的原来源；延期消费不重新领票。
	source_context = captured_context if captured_context != null else GameStart.startup_context()

static func capture_runtime_context() -> SessionContext:
	var seen: Array = []
	var guard_effect = EffectManager.runtime_guard_effect()
	var from_guard: SessionContext = _context_from_value(guard_effect, seen, 0)
	if from_guard != null:
		return from_guard
	for player_id in GameData.player_data_library:
		var context: SessionContext = _context_from_value(GameData.player_data_library[player_id], seen, 0)
		if context != null:
			return context
	return null

static func _context_from_value(value, seen: Array, depth: int) -> SessionContext:
	if value == null or depth > 4:
		return null
	if value is SessionContext:
		return value if SessionGeneration.validate_context(value).get("ok", false) else null
	if value is Object:
		if seen.has(value):
			return null
		seen.append(value)
		var origin: Dictionary = SessionGeneration.origin_of(value)
		return origin.context if origin.get("ok", false) else null
	if value is Dictionary:
		for nested in value.values():
			var nested_context: SessionContext = _context_from_value(nested, seen, depth + 1)
			if nested_context != null:
				return nested_context
	elif value is Array:
		for nested in value:
			var nested_context: SessionContext = _context_from_value(nested, seen, depth + 1)
			if nested_context != null:
				return nested_context
	return null

func _source_is_current() -> bool:
	return SessionGeneration.validate_context(source_context).get("ok", false)

func source_is_current() -> bool:
	return _source_is_current()

func take_action_prereq(bot_id: int) -> Dictionary:
	return BotJobBridge.take_next_action_prereq(_bot(), bot_id)

func take_action_move(bot_id: int) -> Dictionary:
	if ai_fast_mode or not _source_is_current(): return {}
	return BotMovePlanner.choose_move(bot_id, source_context)

func remember_effect_force(effect: BaseEffect, force: bool) -> void:
	if effect != null:
		_effect_force_map[effect.get_instance_id()] = force

func pending_effect_force(effect: BaseEffect) -> bool:
	if effect == null:
		return false
	return bool(_effect_force_map.get(effect.get_instance_id(), false))

func clear_effect_force(effect: BaseEffect) -> void:
	if effect != null:
		_effect_force_map.erase(effect.get_instance_id())

func ai_worker_busy() -> bool:
	return _ai_worker.is_busy()

func cancel_ai_work() -> void:
	_ai_worker.cancel()
	_effect_force_map.clear()
	_short_plan.clear()

func stop_ai_regular_play(bot_id: int, reason: String = "regular play submission failed") -> void:
	_ai_regular_play_fault = true
	push_warning("AI seat %d: %s; automatic actions suspended" % [bot_id, reason])

func clear_regular_play_rejections() -> void:
	_regular_play_attempt_signature = []
	_rejected_regular_play_groups.clear()
	_short_plan.clear()

func sync_short_plan(bot_id: int) -> bool:
	return _short_plan.sync_for_player(bot_id, source_context)

func short_plan_snapshot() -> Dictionary:
	return _short_plan.snapshot()

func regular_play_attempt(bot_id: int) -> Dictionary:
	var scope := BotJobBridge.regular_play_attempt_scope(bot_id, source_context)
	var signature: Array = scope.get("signature", [])
	if signature != _regular_play_attempt_signature:
		_rejected_regular_play_groups.clear()
		_regular_play_attempt_signature = signature
	scope["excluded"] = _rejected_regular_play_groups.duplicate()
	return scope

func remember_regular_play_rejection(bot_id: int, attempt: Dictionary, key: String) -> void:
	var current := regular_play_attempt(bot_id)
	if current.has("signature") and current.signature == attempt.get("signature", []):
		_rejected_regular_play_groups[key] = true
	_short_plan.invalidate("regular_play_rejected")

func start_ai_regular_play(bot_id: int) -> bool:
	var data: Dictionary = GameDataManager.find_player_data(bot_id)
	if _ai_worker.is_busy() or not _source_is_current() or ai_fast_mode or data.is_empty() or bool(data.get("is_out", false)) or RegularPlay.completed(bot_id):
		return false
	var bot = _bot()
	var attempt := regular_play_attempt(bot_id)
	var job: Dictionary = BotJobBridge.prepare_regular_play_job(bot, bot_id, attempt)
	if not job.is_empty():
		job.snapshot["excluded_groups"] = attempt.excluded
		if _ai_worker.start(bot_id, job.snapshot, job.token):
			return true
	var candidates: Array = attempt.get("candidates", [])
	var baseline: int = int(attempt.baseline) if attempt.has("baseline") else int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0))
	var payment: Dictionary = attempt.get("payment", {})
	if payment.is_empty():
		payment = RegularPlay.payment_quote(bot_id, source_context)
	var token: Dictionary = BotJobBridge.build_regular_play_token(bot_id, payment, candidates, data, baseline, ai_search_budget, ai_search_timeout_usec, {}, attempt)
	return _ai_worker.start_sliced(bot_id, bot.make_search(bot_id, attempt.excluded, attempt), token)

func poll_ai_work() -> Dictionary:
	var polled: Dictionary = _ai_worker.poll(source_context)
	if polled.state == "done":
		var token: Dictionary = polled.token
		if not seats.is_ai(int(token.get("bot_id", -1))):
			clear_effect_force(token.get("effect"))
			return {"state": "stale", "token": token}
	return polled

func start_ai_effect_plan(effect: BaseEffect, force: bool = false) -> bool:
	if _ai_worker.is_busy() or not _source_is_current() or ai_fast_mode or effect == null or not effect.has_options():
		return false
	if not _can_answer_effect(effect):
		return false
	var bid: int = effect._trigger_player_id
	if GameDataManager.find_player_data(bid).get("is_out", true):
		return false
	var snap: Dictionary = EffectPlanner.try_build_option_snapshot(effect, bid, force, GroupSearchRef.NODE_BUDGET)
	if snap.is_empty() or not BotWorker.freeze_value_input(snap):
		return false
	var token: Dictionary = BotJobBridge.build_effect_token(bid, effect, force, snap)
	return _ai_worker.start_callable(func(cbox: Dictionary):
		return EffectPlanner.run_option_snapshot(snap, cbox)
	, token, "AI effect option plan")

func step(delta: float) -> bool:
	if not _source_is_current():
		cancel_ai_work()
		return false
	if _ai_worker.is_busy():
		var polled: Dictionary = poll_ai_work()
		if polled.state == "done":
			var token: Dictionary = polled.get("token", {})
			if str(polled.get("kind", "")) == BotWorker.KIND_EFFECT_OPTION:
				var eff: BaseEffect = token.get("effect")
				clear_effect_force(eff)
				if eff != null and is_same(EffectManager.get_pending_active_effect(), eff):
					_bot().apply_effect_plan(eff, polled.get("result", {}))
			else:
				var bot_id: int = int(token.get("bot_id", -1))
				BotJobBridge.apply_regular_play_result(self, _bot(), bot_id, polled.get("result", {}), token)
			return true
		return false
	var pending_eff = EffectManager.get_pending_active_effect()
	if pending_eff != null and seats.is_ai(pending_eff._trigger_player_id) and not ai_fast_mode and pending_eff.has_options():
		if start_ai_effect_plan(pending_eff, pending_effect_force(pending_eff)):
			return false
	var action:String = prepare_step(delta)
	if action == "end_current_player_action":
		return GameProgress.end_current_player_action(source_context, true)
	if action == "ai_turn":
		var pid: int = GameProgress.current_player_id
		var data: Dictionary = GameDataManager.find_player_data(pid)
		if not ai_fast_mode and not bool(data.get("is_out", false)) and GameProgress.is_phase_for(pid, "action") and not RegularPlay.completed(pid):
			sync_short_plan(pid)
			var prereq: Dictionary = take_action_prereq(pid)
			if not prereq.is_empty():
				if not _short_plan.check_step("prereq", data, source_context):
					return false
				var force: bool = bool(prereq.get("force", false))
				if EffectManager.request_manual_activation(prereq.effect, pid):
					remember_effect_force(prereq.effect, force)
					_short_plan.record_done("prereq", data)
					if prereq.effect.has_options() and start_ai_effect_plan(prereq.effect, force):
						return false
					answer_effect(prereq.effect)
				return true
			var move_intent: Dictionary = take_action_move(pid)
			if not move_intent.is_empty():
				if _short_plan.check_step("move", data, source_context):
					BotMovePlanner.mark_attempted(pid)
					var outcome: Variant = MatchCommands.new().move(move_intent, pid, source_context)
					if BotMovePlanner.move_succeeded(outcome, data, move_intent):
						_short_plan.record_done("move", data)
						refresh_all_ui()
						return true
					_short_plan.record_failed("move", "move_failed", data)
			if start_ai_regular_play(pid):
				return false
		run_bot_turn(pid)
		return true
	return false

## 只判断推进时机及更新表现节奏；返回动作名，由调用方执行或录制。
func prepare_step(delta: float) -> String:
	if not _source_is_current() or _acting or GameProgress.is_game_over or EffectManager.is_waiting_for_choice():
		return ""
	var id: int = GameProgress.current_player_id
	if id < 0 or seats.kind_of(id) not in [Seats.LOCAL, Seats.REMOTE, Seats.AI]:
		return ""
	if _ai_regular_play_fault and seats.is_ai(id) and GameProgress.is_phase_for(id, "action"):
		return ""
	# 复用既有推进节奏，不在每个绘制帧重新枚举动作与整组出牌。
	_cooldown -= delta
	if _cooldown > 0.0:
		return ""
	_cooldown = step_interval
	if seats.is_ai(id) and ai_fast_mode:
		return "ai_turn"
	if (seats.is_ai(id) or auto_end_human_phase) and _has_no_available_action(id):
		return "end_current_player_action"
	return "ai_turn" if seats.is_ai(id) else ""

func _has_no_available_action(id: int) -> bool:
	if _seat_query == null:
		_seat_query = MatchSeatQuery.new(MatchViewBuilder.new(), source_context)
	var actions: Dictionary = _seat_query.actions(id)
	if not actions.get("can_end", false):
		return false
	# 真人提交完常规组合后保留结束按钮，给本人确认结算结果的时间。
	if not seats.is_ai(id) and actions.get("regular_play_completed", false):
		return false
	for key in ["effects", "deploy_areas", "move_areas"]:
		if not actions.get(key, []).is_empty():
			return false
	if GameProgress.is_phase_for(id, "action"):
		var preview: Dictionary = _seat_query.preview(id, [], [])
		if not preview.get("ok", false) or not preview.get("candidates", []).is_empty():
			return false
	return true

## 保留手动 AI 单步入口；正常自动推进必须先通过座位类型判断。
func run_bot_turn(player_id: int) -> void:
	if not _source_is_current() or _acting:
		return
	_acting = true
	ai_turn_started.emit(player_id)
	_bot().step(self, player_id)
	_acting = false

## v2 分帧入口；回放及旧调用仍使用同步 run_bot_turn。
func run_bot_turn_async(player_id:int, tree:SceneTree) -> void:
	if not _source_is_current() or _acting: return
	_acting = true
	ai_turn_started.emit(player_id)
	await _bot().step_async(self,player_id,tree)
	_acting = false

func _can_answer_effect(pending: BaseEffect) -> bool:
	return pending != null and _source_is_current() and seats.is_ai(pending._trigger_player_id) \
		and not GameProgress.is_game_over and not EffectManager.runtime_guard_status().paused \
		and is_same(EffectManager.get_pending_active_effect(), pending) and _pending_source_is_current({"effect": pending})

func answer_effect_async(pending:BaseEffect,tree:SceneTree) -> bool:
	if _acting or _answering_effect or not _can_answer_effect(pending): return false
	_answering_effect = true
	await _bot().resolve_active_effect_async(pending,pending._trigger_player_id,tree,pending_effect_force(pending))
	if not is_same(EffectManager.get_pending_active_effect(), pending):
		clear_effect_force(pending)
	_answering_effect = false
	return true

func answer_effect(pending: BaseEffect) -> bool:
	if not _can_answer_effect(pending):
		return false
	var force := pending_effect_force(pending)
	clear_effect_force(pending)
	_bot().resolve_active_effect(pending, pending._trigger_player_id, force)
	return true

func answer_selection_async(kind:String,pending:Dictionary,tree:SceneTree) -> bool:
	if _acting or _answering_selection or not _source_is_current() or not _bot_owns_request(pending) or not _pending_source_is_current(pending): return false
	_answering_selection = true
	await _bot().resolve_selection_async(kind,pending,tree)
	_answering_selection = false
	return true

func answer_card(pending: Dictionary) -> bool:
	if not _source_is_current() or not _bot_owns_request(pending):
		return false
	if not _pending_source_is_current(pending):
		return false
	_bot().resolve_card_selection(pending)
	return true

func answer_player(pending: Dictionary) -> bool:
	if not _source_is_current() or not _bot_owns_request(pending):
		return false
	if not _pending_source_is_current(pending):
		return false
	_bot().resolve_player_selection(pending)
	return true

func answer_location(pending: Dictionary) -> bool:
	if not _source_is_current() or not _bot_owns_request(pending):
		return false
	var original:Dictionary = AreaActionRules.get_pending_location_selection()
	if original.is_empty() or original.effect != pending.get("effect") or not is_same(original.spec, pending.get("spec")):
		return false
	var source:Dictionary = SessionGeneration.origin_of(pending.effect)
	if not source.ok or not SessionGeneration.validate_context(source.context).ok or not is_same(source.context.token(), source_context.token()):
		return false
	# 同步 AI 选点只消费这份原请求；嵌套答复结束后恢复外层来源。
	var previous_source:Dictionary = _location_query_source
	var previous_spec:Dictionary = _location_query_spec
	_location_query_source = source
	_location_query_spec = pending.spec
	_bot().resolve_location_selection(pending, self)
	_location_query_source = previous_source
	_location_query_spec = previous_spec
	return true

func _pending_source_is_current(pending: Dictionary) -> bool:
	var effect: BaseEffect = pending.get("effect")
	if effect == null:
		return false
	var source: Dictionary = SessionGeneration.origin_of(effect)
	return source.get("ok", false) and SessionGeneration.validate_context(source.get("context")).get("ok", false) and is_same(source.context.token(), source_context.token())

func _bot_owns_request(pending: Dictionary) -> bool:
	var effect: BaseEffect = pending.get("effect")
	return effect != null and seats.is_ai(effect._trigger_player_id)

func answer_pending_for_bots() -> bool:
	if not _source_is_current() or ai_worker_busy() or EffectManager.runtime_guard_status().paused:
		return false
	# 每次提交后重新读下一个等待项，不能提前快照四份请求。
	var effect := EffectManager.get_pending_active_effect()
	if start_ai_effect_plan(effect, pending_effect_force(effect)):
		return false
	var changed := answer_effect(effect)
	changed = answer_card(EffectManager.get_pending_card_selection()) or changed
	changed = answer_player(EffectManager.get_pending_player_selection()) or changed
	changed = answer_location(EffectManager.get_pending_location_selection()) or changed
	changed = confirm_broadcast_for_bots() or changed
	return changed

## 战斗播报屏障：AI 席位与真人一样需要确认；资格与批次由 GameProgress 判定，这里只代 AI 席位提交。
## 真人席位不代确认。与 match_authority / local_battle_commands 走同一个批次确认入口。
func confirm_broadcast_for_bots() -> bool:
	if not _source_is_current() or not GameProgress.is_battle_broadcast_pending():
		return false
	var batch:int = GameProgress.battle_broadcast_batch_id()
	var changed := false
	for seat in GameProgress.battle_broadcast_confirmers():
		if seat is int and seats.is_ai(seat) and GameProgress.can_confirm_battle_broadcast(seat, batch):
			changed = GameProgress.confirm_battle_broadcast_batch(seat, batch) or changed
			if not GameProgress.is_battle_broadcast_pending():
				break
	return changed

func _bot():
	var bot = DummyBot.new(source_context)
	bot.search_budget = ai_search_budget
	bot.search_timeout_usec = ai_search_timeout_usec
	bot.fast_mode = ai_fast_mode
	return bot

# DummyBot 宿主契约：复用已有查询和操作，表现通过信号交给界面。
func ai_deploy_areas() -> Array:
	if not _source_is_current():
		return []
	var areas: Array = []
	for area: BaseMapArea in MapData.areas:
		if not DeployRules.open_locations(area).is_empty():
			areas.append(area)
	return areas

func ai_pick_deploy_location(area: BaseMapArea) -> BaseLocation:
	return DeployRules.pick_location(area) if _source_is_current() else null

func ai_apply_deploy_benefit(loc: BaseLocation, player_id: int) -> void:
	if not _source_is_current():
		return
	DeployRules.apply_benefit(loc, player_id)

func ai_pick_effect_location(spec: Dictionary) -> BaseLocation:
	if not _source_is_current():
		return null
	var source:Dictionary = _location_query_source
	if not source.get("ok", false) or not SessionGeneration.validate_context(source.get("context")).get("ok", false) or not is_same(source.context.token(), source_context.token()) or not is_same(spec, _location_query_spec):
		return null
	var forbidden: Array = spec.get("forbidden_target_areas", []) as Array
	for area: BaseMapArea in MapData.areas:
		if forbidden.has(str(area._area_name)):
			continue
		var target: BaseLocation = AreaActionRules.first_effect_location_target(area, spec, source.context)
		if target != null:
			return target
	return null

func ai_record_played_card(player_id: int, card: BaseCard) -> void:
	ai_played_card.emit(player_id, card)

func refresh_all_ui() -> void:
	state_changed.emit()
