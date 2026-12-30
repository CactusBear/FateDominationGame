extends RefCounted

const ChoiceContinuation = preload("res://scripts/system/effect_choice_continuation.gd")
const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const RuleDiffFormatter = preload("res://scripts/system/effect_manager/rule_diff_formatter.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func request_choice(choice:BaseEffect, context:SessionContext = null, share_variables:bool = true) -> bool:
	context = rt.mod_execution_origin._captured_function_context(context)
	var root:BaseEffect = rt.active_runs.back().run.effect if not rt.active_runs.is_empty() else (rt.function_frames.back().get("effect") if not rt.function_frames.is_empty() else choice)
	var origin:Dictionary = rt.mod_execution_origin._capture_wait_origin(choice, context, root)
	if origin.is_empty(): return false
	if not rt.mod_guard_transactions._inherit_guard_transaction(choice): return false
	if not rt.mod_execution_origin._wait_origin_is_current(origin): return false
	origin["share_variables"] = share_variables
	rt.pub["_waiting_origins"][choice] = origin
	rt.pub["_pending_choices"].append(choice)
	return true

func activate_effect(effect:BaseEffect):
	if rt.pub["_paused_runs"].has(effect) and not rt.mod_execution_origin._paused_source_is_current(rt.pub["_paused_runs"][effect]): return
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return
	var context:SessionContext = effect.runtime_context()
	var session:RefCounted = rt.mod_payment._payment_session_token()
	if rt.runtime_guard.paused:
		return
	if not rt.mod_guard_transactions._begin_guard_transaction(effect): return
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return
	#选择默认共用父变量；显式独立的收尾使用自己的变量表，避免覆盖父结果。
	#共用时，选项里的步骤能读前面算出的结果，
	#后面的步骤也能读选项里算出的结果。普通激活都从空白的变量表开始，避免读到上一次激活的残留值
	var paused = rt.pub["_paused_runs"].get(effect)
	#效果即将开始结算：作为"即将发生"的动作派发 effect_start，监听者可以 cancel_pending_action 让它不结算
	#（信仰的加护"延后他人能力"这类）。被延后/取消的效果不记为触发过、也不派发 effect_end。
	#选择效果是发起效果的一部分，不单独派发
	if paused == null and rt.mod_announcements._should_announce_effect_start(effect):
		var previous_scope = rt.transaction_scope
		rt.transaction_scope = rt.guard_transactions.get(effect)
		var action:Dictionary = rt.mod_time_point_dispatch.begin_pending_action(TimePoints.EFFECT_START, effect._trigger_player_id, {"effect": effect}, effect)
		var source:Dictionary = rt.mod_execution_origin._effect_execution_status(effect, context)
		if not source.ok:
			rt.mod_execution_origin._reject_execution_source(context, source.reason)
			return
		rt.transaction_scope = previous_scope
		if action.get("invalidated", false): return
		if bool(action.get("cancelled", false)):
			if effect._remove_after_trigger:
				rt.mod_effect_registry.unregister_effect(effect)
			_resume_after_choice(effect)
			return
	var share_variables:bool = bool(rt.pub["_waiting_origins"].get(effect, {}).get("share_variables", true))
	effect.set_self_vars(paused.run.effect._self_vars if paused != null and share_variables else [])
	var run := {
		"effect": effect,
		"context": context,
		"source_rejected": false,
		#多选一效果结算选中分支的funcs，不结算effect自身的_funcs(那里本就是空的)
		"funcs": rt.mod_option_rules.get_chosen_funcs(effect) if effect.has_options() else effect._funcs,
		"index": 0,
		"applied": false,
		#手动发动的结果要写清"谁/哪个对象被改了什么"：结算前后各取一次规则状态快照，
		#差值就是这次发动的实际影响（与卡面文案无关，条件不满足时差值为空）。
		#隐藏牌的纯被动同样要取前态：展示只在差值非空时发生（没改变局面就不暴露）。
		"state_before": RuleDiffFormatter.capture_rule_state() if effect._is_manual or rt.mod_matching_filter._hidden_passive_source(effect) != null else {},
	}
	_continue_run(run)
	if session != rt.mod_payment._payment_session_token(): return
	if not rt.pub["is_running"]:
		rt.mod_guard_transactions._release_guard_transactions()
		rt.mod_guard_transactions._drain_after_rollback_actions()

func _continue_run(run:Dictionary) -> void:
	if not rt.mod_execution_origin._accept_run_source(run): return
	var session:RefCounted = rt.mod_payment._payment_session_token()
	var previous_scope = rt.transaction_scope
	rt.transaction_scope = rt.guard_transactions.get(run.effect)
	if not rt.pub["is_running"] and rt.active_runs.is_empty() and rt.resume_frames.is_empty():
		rt.runtime_guard.begin_slice()
	var parent_frame:Dictionary = rt.function_frames.back() if not rt.function_frames.is_empty() else {}
	var replay_recorder = ReplayChanges.active()
	var replay_step: int = replay_recorder.begin_step("effect", -1, replay_recorder.object_id(run.effect)) if replay_recorder != null else 0
	rt.active_runs.append({"run": run, "previous_effect": rt.pub["activating_eff"]})
	var completed:bool = _continue_run_body(run)
	rt.active_runs.pop_back()
	if replay_step > 0 and replay_recorder.enabled:
		rt.host.report_execution_scene()
		replay_recorder.end_step(replay_step)
	if rt.runtime_guard.paused and not parent_frame.is_empty() and rt.mod_native_guard_adapter._native_guard_adapter(parent_frame) != &"":
		parent_frame["child_run"] = run
	if session != rt.mod_payment._payment_session_token(): return
	rt.transaction_scope = previous_scope
	# 子效果退出活动栈后才交接父等待，不伪装成可暂停的原生祖先。
	if completed: _resume_after_choice(run.effect)
	rt.mod_guard_transactions._consume_rollback_requests()

func _continue_run_body(run:Dictionary) -> bool:
	if not rt.mod_execution_origin._accept_run_source(run): return false
	var context:SessionContext = run.context
	var effect:BaseEffect = run.effect
	#一次结算的执行编号：名下所有 func 日志都带同一个 execution_id。
	#收栈时按编号定位，中途抛错没走到的执行不会留在栈上
	var execution_id:int = GameLog.begin_execution()
	var previous_effect = rt.pub["activating_eff"]
	rt.pub["activating_eff"] = effect
	rt.mod_func_executor.start_effect()
	if not rt.mod_execution_origin._accept_run_source(run): return false
	var funcs:Array = run.funcs
	while int(run.index) < funcs.size():
		if not rt.mod_execution_origin._accept_run_source(run): return false
		if not rt.mod_runtime_guard_runner.runtime_guard_checkpoint():
			run["wait_origin"] = rt.mod_execution_origin._capture_wait_origin(effect, context)
			rt.guard_run = run
			if rt.transaction_scope != null and not rt.transaction_scope.audit("pause", effect, rt.runtime_guard.reason):
				rt.mod_guard_transactions._guard_audit_failed(effect)
			rt.mod_func_executor.end_effect()
			if not rt.mod_execution_origin._accept_run_source(run): return false
			GameLog.end_execution(execution_id)
			rt.pub["activating_eff"] = previous_effect
			return false
		var f:BaseFunc = funcs[int(run.index)]
		run.index = int(run.index) + 1
		var outcome: Array = rt.mod_func_executor.run_base_func(f, effect, context)
		if not rt.mod_execution_origin._accept_run_source(run): return false
		if rt.runtime_guard.paused:
			run.index = int(run.index) - 1
			run["wait_origin"] = rt.mod_execution_origin._capture_wait_origin(effect, context)
			rt.guard_run = run
			if rt.transaction_scope != null and not rt.transaction_scope.audit("pause", effect, rt.runtime_guard.reason):
				rt.mod_guard_transactions._guard_audit_failed(effect)
			rt.mod_func_executor.end_effect()
			if not rt.mod_execution_origin._accept_run_source(run): return false
			GameLog.end_execution(execution_id)
			rt.pub["activating_eff"] = previous_effect
			return false
		if ChoiceContinuation.pending(run): run.index = int(run.index) - 1
		if bool(outcome[0]) and f._var_index == -1 and f._name != "do_nothing":
			run.applied = true
		# 独立消息替代折叠公告，仍保留本次实际发动的日志。
		if outcome[0] and f._name == "show_message" and outcome[1] == true:
			run.applied = true
			run["standalone_message"] = true
		if !rt.pub["_pending_choices"].is_empty():
			var choices:Array = rt.pub["_pending_choices"].duplicate()
			rt.pub["_pending_choices"].clear()
			rt.mod_func_executor.end_effect()
			if not rt.mod_execution_origin._accept_run_source(run): return false
			GameLog.end_execution(execution_id)
			rt.pub["activating_eff"] = previous_effect
			_ask_next_choice({"run": run, "queue": choices, "origin":rt.mod_execution_origin._capture_wait_origin(effect, context)})
			return false
	if not rt.mod_execution_origin._accept_run_source(run): return false
	rt.mod_func_executor.end_effect()
	if not rt.mod_execution_origin._accept_run_source(run): return false
	GameLog.end_execution(execution_id)
	rt.pub["activating_eff"] = previous_effect
	return _finish_effect(effect, bool(run.applied), run.state_before, run)

func _ask_next_choice(paused:Dictionary) -> void:
	if not rt.mod_execution_origin._paused_source_is_current(paused): return
	var queue:Array = paused.queue
	if queue.is_empty():
		if not ChoiceContinuation.pending(paused.run):
			_continue_run(paused.run)
			return
		# 答复分支结束后才安装父帧；保留外层恢复槽，不让嵌套等待串用。
		var previous_frames:Array = rt.resume_frames
		rt.resume_frames = ChoiceContinuation.take(paused.run)
		_continue_run(paused.run)
		rt.resume_frames = previous_frames
		return
	var choice:BaseEffect = queue.pop_front()
	rt.pub["_paused_runs"][choice] = paused
	if not rt.mod_guard_transactions._inherit_guard_transaction(choice): return
	rt.pub["decision_queue"].push_front(choice)
	#不在结算流程里（直接调 activate_effect 的入口）时自己推动一次，否则选择没人问
	if !rt.pub["is_running"]:
		rt.mod_pipeline_runner.run_pipeline()

func _resume_after_choice(choice:BaseEffect) -> void:
	if rt.pub["_paused_runs"].has(choice) and not rt.mod_execution_origin._paused_source_is_current(rt.pub["_paused_runs"][choice]):
		rt.mod_execution_origin._discard_exact_wait(choice)
		return
	if !rt.pub["_paused_runs"].has(choice):
		return
	var paused:Dictionary = rt.pub["_paused_runs"][choice]
	rt.pub["_paused_runs"].erase(choice)
	if choice._remove_after_trigger:
		rt.mod_effect_registry.unregister_effect(choice)
	_ask_next_choice(paused)

func _finish_effect(effect:BaseEffect, applied:bool, state_before:Dictionary, run:Dictionary) -> bool:
	if not rt.mod_execution_origin._accept_run_source(run): return false
	var changes: Array = RuleDiffFormatter.diff_rule_state(state_before, RuleDiffFormatter.capture_rule_state()) if not state_before.is_empty() else []
	var source = effect.from.get_ref() if effect.from is WeakRef else effect.from
	var keep_source_hidden: bool = not effect._reveal_source_on_effect and source is BaseCard and not (source as BaseCard)._is_revealed
	# 在结算时固定可公开的文案，后续翻牌或重选不应改写历史。
	var text: String = rt.mod_announcements.public_effect_text(effect) if (applied or effect._is_manual) and not keep_source_hidden else ""
	var hidden_passive: bool = changes.is_empty() and rt.mod_matching_filter._hidden_passive_source(effect) != null
	#日志：这个效果本局触发过了。"每局限一次"的判断也从这里查，
	#不再另外维护一份 used_once_effects
	GameLog.record("effect", rt.mod_announcements._effect_fact_actor_id(effect), -1, "", effect, ["effect"],
		{"effect_name": effect._name, "shown_effect": str(effect._shown_name),
		 "public_effect": "" if hidden_passive else text,
		 "source_name": rt.mod_announcements._effect_source_name(effect), "applied": applied,
		 "trigger_time_points": effect._trigger_time_points.duplicate()})
	if not rt.mod_execution_origin._accept_run_source(run): return false
	# 手动发动即使没有产生即时数值变化，也要给玩家交代结算结果。
	# applied 只表示执行了写入型函数，不表示玩家没有确认发动。
	if not text.is_empty():
		if effect._is_manual or not run.get("standalone_message", false):
			rt.mod_announcements._announce_effect(effect, text, changes if effect._is_manual else [])
		if not rt.mod_execution_origin._accept_run_source(run): return false
	#隐藏牌的纯「被动：」只在这次执行真的改变了规则局面时才展示（没变就不暴露、不推消息）
	if not changes.is_empty() and not keep_source_hidden:
		rt.mod_matching_filter._show_changed_hidden_passive(effect)
	#效果结算完：派发 effect_end（"受到他人能力影响后"类监听）。来源就是这条效果，
	#监听者用 query_log 查最近一条 time_point 日志的 object 取到它
	#不在流程里时（选择答复后直接续跑的路径）按流程内处理：只收集监听者、不清空当前队列，收集到的再交给常规流程
	if effect._trigger_player_id >= 0 and GameData.player_data_library.has(effect._trigger_player_id):
		var was_running:bool = rt.pub["is_running"]
		rt.pub["is_running"] = true
		TimePointChecker.dynamic_time_point([TimePoints.EFFECT_END], effect._trigger_player_id, effect, run.context)
		if not rt.mod_execution_origin._accept_run_source(run): return false
		rt.pub["is_running"] = was_running
		if !was_running and !rt.mod_choice_submissions.is_waiting_for_choice() and (!rt.pub["decision_queue"].is_empty() or !rt.pub["activation_pool"].is_empty()):
			rt.mod_pipeline_runner.run_pipeline()
	if effect._remove_after_trigger:
		rt.mod_effect_registry.unregister_effect(effect)
	return true
