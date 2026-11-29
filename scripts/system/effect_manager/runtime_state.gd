extends RefCounted

const ChoiceContinuation = preload("res://scripts/system/effect_choice_continuation.gd")
const Types = preload("res://scripts/system/effect_manager/types.gd")

var host: Object = null
var pub: Dictionary = {}

var messages: Array = []
var message_serial: Types.MessageRecordStream = Types.MessageRecordStream.new()
var effect_results: Array = []
var pending_announcements: Dictionary = {}
var function_frames: Array = []
var active_runs: Array = []
var runtime_guard = preload("res://scripts/match/rule_budget.gd").new()
var guard_run: Dictionary = {}
var guard_frames: Array = []
var resume_frames: Array = []
var guard_continuations: Array = []
var draining_guard_continuations: bool = false
var guard_transactions: Dictionary = {}
var transaction_scope = null
var rollback_requests: Array = []
var after_rollback_actions: Array = []
var continuation_transactions: Dictionary = {}
var batch_transactions: Array = []
var registration_owners: Array = []
# 仅供恢复后精确注销，不授予来源或支付资格。
var restored_cleanup: Dictionary = {}

var mod_runtime_cleanup = null
var mod_announcements = null
var mod_execution_origin = null
var mod_guard_transactions = null
var mod_runtime_guard_runner = null
var mod_native_guard_adapter = null
var mod_effect_registry = null
var mod_option_rules = null
var mod_time_point_dispatch = null
var mod_matching_filter = null
var mod_payment = null
var mod_choice_queries = null
var mod_choice_submissions = null
var mod_active_choice_and_manual = null
var mod_pipeline_runner = null
var mod_effect_activation = null
var mod_func_executor = null

func release_modules() -> void:
	mod_runtime_cleanup = null
	mod_announcements = null
	mod_execution_origin = null
	mod_guard_transactions = null
	mod_runtime_guard_runner = null
	mod_native_guard_adapter = null
	mod_effect_registry = null
	mod_option_rules = null
	mod_time_point_dispatch = null
	mod_matching_filter = null
	mod_payment = null
	mod_choice_queries = null
	mod_choice_submissions = null
	mod_active_choice_and_manual = null
	mod_pipeline_runner = null
	mod_effect_activation = null
	mod_func_executor = null

func _init(owner: Object) -> void:
	host = owner
	pub = owner.publication_backing()
func active_transaction_root() -> BaseEffect:
	return transaction_scope.root if transaction_scope != null else null

func capture_transaction_state(context:SessionContext = null) -> Dictionary:
	context = mod_execution_origin._captured_function_context(context)
	return {"context":context,
		"transaction_bindings":guard_transactions.duplicate(),
		"batch_transactions":batch_transactions.duplicate(),
		"continuation_queue":guard_continuations.duplicate(),
		"continuation_transactions":continuation_transactions.duplicate()}

func restore_transaction_state(state:Dictionary, context:SessionContext = null) -> bool:
	var captured = context if context != null else state.get("context")
	if not state.get("transaction_bindings") is Dictionary or not state.get("batch_transactions") is Array or not state.get("continuation_queue") is Array or not state.get("continuation_transactions") is Dictionary:
		return false
	# A1-12 的无来源空投影没有可恢复执行资格：仅兼容成功 no-op，绝不清掉新图。
	if captured == null and state.transaction_bindings.is_empty() and state.batch_transactions.is_empty() and state.continuation_queue.is_empty() and state.continuation_transactions.is_empty(): return true
	if not SessionGeneration.validate_context(captured).ok: return false
	context = captured
	for effect in state.transaction_bindings:
		if not mod_execution_origin._effect_execution_status(effect, context).ok: return false
		var owner = state.transaction_bindings[effect]
		if owner == null or not mod_execution_origin._effect_execution_status(owner.root, context).ok: return false
	for registration in state.continuation_queue:
		if not registration is Types.GuardContinuation or not mod_execution_origin._wait_origin_is_current(registration.origin): return false
	for registration in state.continuation_transactions:
		if not registration is Types.GuardContinuation or not mod_execution_origin._wait_origin_is_current(registration.origin): return false
		var owner = state.continuation_transactions[registration]
		if owner == null or not mod_execution_origin._effect_execution_status(owner.root, context).ok: return false
	for record in state.batch_transactions:
		if not record is Dictionary or not SessionGeneration.validate_context(record.get("batch", {}).get("context")).ok: return false
		if not mod_execution_origin._wait_origin_is_current(record.batch.get("origin", {})): return false
		if record.get("transaction") == null or not mod_execution_origin._effect_execution_status(record.transaction.root, context).ok: return false
	guard_continuations = state.continuation_queue.duplicate()
	guard_transactions = state.transaction_bindings.duplicate()
	batch_transactions = state.batch_transactions.duplicate()
	continuation_transactions = state.continuation_transactions.duplicate()
	return true

func paused_runs_snapshot() -> Dictionary:
	var paused:Dictionary = {}
	for choice in pub["_paused_runs"]:
		paused[choice] = pub["_paused_runs"][choice].duplicate()
	return paused

func waiting_snapshot() -> Dictionary:
	if not _restore_stack_is_idle(): return {"ok":false,"error":"执行栈或事务现场尚不支持保存"}
	var choice:BaseEffect = mod_pipeline_runner.get_pending_active_effect()
	if choice == null or pub["_paused_runs"].size() != 1 or not pub["_paused_runs"].has(choice): return {"ok":false,"error":"只支持单个真实等待"}
	if pub["decision_queue"] != [choice] or not pub["_pending_choices"].is_empty(): return {"ok":false,"error":"额外待答队列尚不支持保存"}
	if not pub["pending_actions"].is_empty(): return {"ok":false,"error":"未完成动作尚不支持保存"}
	if pub["waiting_selection"] != null or pub["waiting_location"] != null or pub["waiting_players"] != null or not pub["_pending_selection_choice"].is_empty() or not pub["_pending_location_choice"].is_empty() or not pub["_pending_player_choice"].is_empty(): return {"ok":false,"error":"选牌选人选地点现场尚不支持保存"}
	var paused:Dictionary = pub["_paused_runs"][choice]
	if not mod_execution_origin._paused_source_is_current(paused): return {"ok":false,"error":"等待来源已失效"}
	if not paused.queue.is_empty() or not paused.run.state_before.is_empty(): return {"ok":false,"error":"后续选择队列或效果前态尚不支持保存"}
	return {"ok":true,"error":"","state":{"choice":choice,"run":paused.run}}

func _restore_stack_is_idle() -> bool:
	return not pub["is_running"] and function_frames.is_empty() and active_runs.is_empty() and resume_frames.is_empty() and guard_run.is_empty() and guard_frames.is_empty() and guard_continuations.is_empty() and guard_transactions.is_empty() and continuation_transactions.is_empty() and batch_transactions.is_empty() and transaction_scope == null and not draining_guard_continuations

func prepare_waiting_state(state:Dictionary, context:SessionContext, members:Dictionary, areas:Array, archive_mode:String = "") -> Dictionary:
	if not SessionGeneration.validate_context(context).ok: return {"ok":false,"error":"恢复来源无效"}
	if not _restore_stack_is_idle(): return {"ok":false,"error":"当前执行栈或事务未结束"}
	var choice:BaseEffect = state.choice
	var source:Dictionary = state.run
	var effect:BaseEffect = source.effect
	var origin:Dictionary = mod_execution_origin._capture_wait_origin(choice,context,effect,members,areas)
	if origin.is_empty(): return {"ok":false,"error":"等待来源快照无法准备"}
	for f in source.funcs:
		if not mod_execution_origin._function_origin_status(f,effect,context).ok: return {"ok":false,"error":"父函数来源无效"}
	var frames:Array = []
	for saved in source.choice_frames:
		var f:BaseFunc = saved.function
		if not mod_execution_origin._function_origin_status(f,effect,context).ok: return {"ok":false,"error":"父调用帧来源无效"}
		var callback:Callable = f.runtime_callable(effect,context)
		if not callback.is_valid() or f._instance == null: return {"ok":false,"error":"父调用帧无合法运行实例"}
		var frame:Dictionary = saved.duplicate()
		frame["context"] = context
		frame["callable"] = callback
		frame["loop"] = saved.loop.duplicate()
		frame.loop["context"] = context
		frame["loop_owner"] = f._instance
		frames.append(frame)
	var run:Dictionary = {"effect":effect,"context":context,"source_rejected":false,"funcs":source.funcs,"index":source.index,"applied":source.applied,"state_before":{}}
	if archive_mode != "after_function" or not frames.is_empty():
		if not ChoiceContinuation.capture(run,frames): return {"ok":false,"error":"父调用帧校验失败"}
	var paused_origin := origin
	if not archive_mode.is_empty():
		paused_origin = mod_execution_origin._capture_wait_origin(effect,context,effect,members,areas)
		if paused_origin.is_empty(): return {"ok":false,"error":"父执行来源无法准备"}
	return {"ok":true,"error":"","fields":{"_waiting_origins":{choice:origin},"_paused_runs":{choice:{"run":run,"queue":[],"origin":paused_origin}},"decision_queue":[choice],"waiting_effect":choice,"_pending_choices":[]}}
