extends RefCounted

const Worker = preload("res://scripts/system/ai/bot_worker.gd")
const JobBridge = preload("res://scripts/system/ai/bot_job_bridge.gd")

## 录制权威模式下的 AI 推进器：集中处理非阻塞轮询、过期清理、前置效果规划与命令录制提交。
static func step_recorded(host, delta: float) -> bool:
	var driver = host.driver
	if not driver.source_is_current():
		driver.cancel_ai_work()
		return false
	if driver.ai_worker_busy():
		var polled: Dictionary = driver.poll_ai_work()
		if polled.state == "done":
			return _commit_polled(host, polled)
		return false
	# 每个答复重新读取下一份等待，不把跨答复失效的对象带入日志。
	var changed: bool = false
	var effect = EffectManager.get_pending_active_effect()
	if effect != null and driver.seats.is_ai(effect._trigger_player_id):
		if not driver.ai_fast_mode and effect.has_options():
			var force: bool = driver.pending_effect_force(effect)
			if driver.start_ai_effect_plan(effect, force):
				return false
		if bool(host._run_recorded_driver("answer_effect")):
			return true
	for kind in ["card", "player", "location"]:
		if host._archive_pulse_running:
			break
		var pending: Dictionary = EffectManager.call("get_pending_" + kind + "_selection")
		if driver._bot_owns_request(pending):
			if bool(host._run_recorded_driver("answer_" + kind)):
				return true
	if not host._archive_pulse_running:
		var action: String = driver.prepare_step(delta)
		if action == "end_current_player_action":
			changed = bool(host._run_command(action, [true])) or changed
		elif action == "ai_turn":
			var pid: int = GameProgress.current_player_id
			var data: Dictionary = GameDataManager.find_player_data(pid)
			if not driver.ai_fast_mode and not bool(data.get("is_out", false)) and GameProgress.is_phase_for(pid, "action") and not RegularPlay.completed(pid):
				driver.sync_short_plan(pid)
				var prereq: Dictionary = driver.take_action_prereq(pid)
				if not prereq.is_empty():
					if not driver._short_plan.check_step("prereq", data, driver.source_context):
						return false
					var started := bool(host._run_command("request_manual_activation", [prereq.effect, pid]))
					if started:
						driver.remember_effect_force(prereq.effect, bool(prereq.get("force", false)))
						driver._short_plan.record_done("prereq", data)
					return started
				var move_intent: Dictionary = driver.take_action_move(pid)
				if not move_intent.is_empty():
					if not driver._short_plan.check_step("move", data, driver.source_context):
						return false
					driver.BotMovePlanner.mark_attempted(pid)
					var prior_error: String = host.error
					var recorder_fault: bool = host.recorder != null and (not host.recorder.error.is_empty() or not host.recorder._recording)
					var outcome: Variant = host._run_command("move", [move_intent, pid])
					if driver.BotMovePlanner.move_succeeded(outcome, data, move_intent):
						driver._short_plan.record_done("move", data)
						return true
					driver._short_plan.record_failed("move", "move_failed", data)
					if recorder_fault or (not host.error.is_empty() and host.error != prior_error):
						return false
				if driver.start_ai_regular_play(pid):
					return false
			host._run_recorded_driver(action, [pid])
			changed = true
	return changed

static func _commit_polled(host, polled: Dictionary) -> bool:
	var kind: String = str(polled.get("kind", ""))
	if kind == Worker.KIND_EFFECT_OPTION:
		return _commit_effect_plan(host, polled.get("token", {}), polled.get("result", {}))
	return _commit_regular_play(host, polled.get("token", {}), polled.get("result", {}))

static func _commit_effect_plan(host, token: Dictionary, plan: Dictionary) -> bool:
	if bool(plan.get("cancelled", false)):
		return false
	var eff: BaseEffect = token.get("effect")
	host.driver.clear_effect_force(eff)
	if eff == null or not is_same(EffectManager.get_pending_active_effect(), eff):
		return false
	JobBridge.log_effect_estimate(host.driver.ai_fast_mode, plan)
	if bool(plan.get("activate", false)):
		return bool(host._run_command("submit_option_choice", [eff, plan.get("selection", {}), plan.get("quantities", {})]))
	return bool(host._run_command("submit_active_choice", [eff, false]))

static func _commit_regular_play(host, token: Dictionary, bg: Dictionary) -> bool:
	JobBridge.log_search_done(host.driver.ai_fast_mode, bg, int(token.get("search_budget", 4096)))
	if bool(bg.get("cancelled", false)):
		return false
	var bot_id: int = int(token.get("bot_id", -1))
	var cards: Array = JobBridge.extract_selected_cards(token, bg)
	var hidden: Array = bg.get("hidden", [])
	var attempt: Dictionary = host.driver.regular_play_attempt(bot_id)
	var may_end := false
	if cards.is_empty() and not RegularPlay.completed(bot_id):
		if not bg.get("indices", []).is_empty():
			host.driver.stop_ai_regular_play(bot_id, "search candidate positions are invalid")
			return false
		var fallback := JobBridge.fallback_regular_play(bot_id, host.driver.source_context, attempt)
		match fallback.outcome:
			&"candidate":
				cards = fallback.group.cards
				hidden = fallback.group.hidden
			&"can_end": may_end = true
			&"stopped":
				host.driver.stop_ai_regular_play(bot_id, fallback.reason)
				return false
			_: return false
	var changed: bool = false
	if not cards.is_empty():
		var positions := JobBridge.group_positions(attempt.get("candidates", []), cards)
		if positions.is_empty():
			return false
		var key := str([positions, hidden])
		if attempt.excluded.has(key):
			return false
		var receipt := {}
		var accepted: Variant = host._run_command("submit_group", [bot_id, cards, hidden], null, receipt)
		var outcome := JobBridge.regular_play_outcome(host.driver.source_context, receipt, accepted)
		if outcome == &"fault":
			host.driver.stop_ai_regular_play(bot_id)
		if outcome == &"rejected":
			host.driver.remember_regular_play_rejection(bot_id, attempt, key)
		if outcome == &"pending":
			return accepted == true
		if outcome != &"completed":
			return false
		changed = true
	if RegularPlay.completed(bot_id):
		host.driver.clear_regular_play_rejections()
		var logs := GameLog.query({"type": "play", "actor": bot_id, "data": {"extra": false}}, 0, 1)
		if not logs.is_empty():
			host.driver.ai_record_played_card(bot_id, logs[0].object)
		if JobBridge.can_end_bot_action(host.driver.source_context, bot_id):
			changed = bool(host._run_command("end_current_player_action", [false])) or changed
	elif may_end and JobBridge.can_end_bot_action(host.driver.source_context, bot_id):
		changed = bool(host._run_command("end_current_player_action", [false])) or changed
	return changed
