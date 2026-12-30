extends RefCounted

const Snapshot = preload("res://scripts/system/ai/regular_play_snapshot.gd")

const KIND_NONE := ""
const KIND_REGULAR := "regular"
const KIND_SLICED := "sliced"
const KIND_EFFECT_OPTION := "effect_option"

## AI 后台线程作业管理器：仅执行纯值 snapshot 搜索，主线程非阻塞轮询。
## 过期任务通过协作取消旗标 + 退休队列异步回收，避免主线程卡等。
var _task_id: int = -1
var _kind: String = KIND_NONE
var _sliced_search = null
var _sliced_started_usec: int = 0
var _slice_usec: int = 3500
var _token: Dictionary = {}
var _result_box: Dictionary = {}
var _cancel_box: Dictionary = {}
var _retired_ids: Array[int] = []

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if not _cancel_box.is_empty():
			_cancel_box["cancelled"] = true
		if _task_id >= 0:
			WorkerThreadPool.wait_for_task_completion(_task_id)
			_task_id = -1
		for tid in _retired_ids:
			WorkerThreadPool.wait_for_task_completion(tid)
		_retired_ids.clear()

func is_busy() -> bool:
	return _task_id >= 0 or _sliced_search != null

func start_task(kind: String, job_fn: Callable, token: Dictionary, description: String = "AI search") -> bool:
	reap_retired()
	if is_busy() or not job_fn.is_valid():
		return false
	_token = token.duplicate()
	_kind = kind
	_result_box = {}
	_cancel_box = {"cancelled": false}
	var box := _result_box
	var cbox := _cancel_box
	_task_id = WorkerThreadPool.add_task(func():
		box["result"] = job_fn.call(cbox)
	, false, description)
	return _task_id >= 0

func start(bot_id: int, snapshot: Dictionary, token: Dictionary) -> bool:
	if snapshot.is_empty():
		return false
	if not freeze_value_input(snapshot):
		return false
	var task_token := token.duplicate()
	task_token["bot_id"] = bot_id
	var budget: int = int(task_token.get("search_budget", 4096))
	var timeout_usec: int = int(task_token.get("search_timeout_usec", 15000000))
	return start_task(KIND_REGULAR, func(cbox: Dictionary):
		return Snapshot.run_search(snapshot, budget, timeout_usec, cbox)
	, task_token, "AI regular play search")

## Only owned scalar data may cross the worker boundary.
static func freeze_value_input(value: Variant) -> bool:
	match typeof(value):
		TYPE_ARRAY:
			for item in value:
				if not freeze_value_input(item): return false
			value.make_read_only()
		TYPE_DICTIONARY:
			for key in value:
				if typeof(key) not in [TYPE_STRING, TYPE_STRING_NAME, TYPE_INT] or not freeze_value_input(value[key]): return false
			value.make_read_only()
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME:
			pass
		_:
			return false
	return true

func start_callable(job_fn: Callable, token: Dictionary, description: String = "AI effect option plan") -> bool:
	if not job_fn.is_valid():
		return false
	var call_arity: int = job_fn.get_argument_count()
	return start_task(KIND_EFFECT_OPTION, func(cbox: Dictionary):
		return job_fn.call(cbox) if call_arity >= 1 else job_fn.call()
	, token, description)

func start_sliced(bot_id: int, search, token: Dictionary, slice_usec: int = 3500) -> bool:
	reap_retired()
	if is_busy() or search == null:
		return false
	_token = token.duplicate()
	_token["bot_id"] = bot_id
	_kind = KIND_SLICED
	_sliced_search = search
	_sliced_started_usec = Time.get_ticks_usec()
	_slice_usec = maxi(1000, slice_usec)
	return true

func poll(source_context: SessionContext) -> Dictionary:
	reap_retired()
	if not is_busy():
		return {"state": "idle"}
	if _kind == KIND_SLICED:
		return _poll_sliced(source_context)
	if not WorkerThreadPool.is_task_completed(_task_id):
		if not _token_valid(source_context):
			var stale_token := _retire_current()
			return {"state": "stale", "token": stale_token}
		return {"state": "running"}
	WorkerThreadPool.wait_for_task_completion(_task_id)
	_task_id = -1
	var token := _token
	var result: Dictionary = _result_box.get("result", {})
	var kind := _kind
	_clear_active()
	if not _is_token_current(token, source_context):
		return {"state": "stale", "token": token}
	return {"state": "done", "kind": kind, "result": result, "token": token}

func _poll_sliced(source_context: SessionContext) -> Dictionary:
	if not _token_valid(source_context):
		var stale_token := _token
		_clear_active()
		return {"state": "stale", "token": stale_token}
	if not _sliced_search.greedy_done and not _sliced_search.done:
		_sliced_search.greedy_advance(_slice_usec)
	elif not _sliced_search.done:
		_sliced_search.advance(_slice_usec)
	if not _sliced_search.done:
		return {"state": "running"}
	var raw: Dictionary = _sliced_search.result()
	var group: Dictionary = raw.get("group", {})
	var cards: Array = group.get("cards", [])
	var token := _token
	var candidates: Array = token.get("candidates", [])
	var indices: Array = []
	for c in cards:
		var found: int = -1
		for i in range(candidates.size()):
			if is_same(candidates[i], c):
				found = i
				break
		if found >= 0:
			indices.append(found)
	var result: Dictionary = {
		"indices": indices,
		"hidden": group.get("hidden", []),
		"score": float(raw.get("score", -INF)),
		"nodes": int(raw.get("nodes", 0)),
		"pruned": int(raw.get("pruned", 0)),
		"timed_out": bool(raw.get("timed_out", false)),
		"cancelled": bool(raw.get("cancelled", false)),
		"exhausted": bool(raw.get("exhausted", false)),
		"elapsed_usec": Time.get_ticks_usec() - _sliced_started_usec,
	}
	_clear_active()
	if not _is_token_current(token, source_context):
		return {"state": "stale", "token": token}
	return {"state": "done", "kind": KIND_SLICED, "result": result, "token": token}

func _retire_current() -> Dictionary:
	var stale_token := _token
	if not _cancel_box.is_empty():
		_cancel_box["cancelled"] = true
	if _task_id >= 0:
		_retired_ids.append(_task_id)
		_task_id = -1
	_clear_active()
	return stale_token

func reap_retired() -> void:
	var remaining: Array[int] = []
	for tid in _retired_ids:
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			remaining.append(tid)
	_retired_ids = remaining

## 取消即断开当前任务。只回收已完成任务，析构时兜底清空剩余句柄。
func cancel() -> void:
	_retire_current()
	reap_retired()

func _clear_active() -> void:
	_sliced_search = null
	_kind = KIND_NONE
	_token = {}
	_result_box = {}
	_cancel_box = {}

func _token_valid(source_context: SessionContext) -> bool:
	return _is_token_current(_token, source_context)

static func _is_token_current(token: Dictionary, source_context: SessionContext) -> bool:
	if token.is_empty() or not SessionGeneration.validate_context(source_context).ok:
		return false
	var bot_id: int = int(token.get("bot_id", -1))
	var data: Dictionary = GameDataManager.find_player_data(bot_id)
	if data.is_empty() or bool(data.get("is_out", false)) or GameProgress.is_game_over or EffectManager.runtime_guard_status().paused:
		return false
	if GameProgress.current_round != int(token.get("round", -1)) or GameProgress.current_phase_index != int(token.get("phase", -1)):
		return false
	var expected_effect: Variant = token.get("effect", null)
	if expected_effect != null:
		if not (expected_effect is BaseEffect) or not expected_effect.runtime_source_status().ok:
			return false
		if expected_effect._trigger_player_id != bot_id or not is_same(EffectManager.get_pending_active_effect(), expected_effect):
			return false
		if token.has("effect_sig"):
			var now_sig: Array = effect_signature(expected_effect)
			if now_sig != token.get("effect_sig"):
				return false
		if token.has("option_snapshot"):
			var original: Dictionary = token.option_snapshot
			if original.is_empty():
				return false
			var planner = preload("res://scripts/system/ai/effect_planner.gd")
			var fresh: Dictionary = planner.try_build_option_snapshot(expected_effect, bot_id, token.force, original.node_budget)
			return fresh == original
		return true
	if GameProgress.current_player_id != bot_id or EffectManager.is_waiting_for_choice() or RegularPlay.completed(bot_id):
		return false
	if GameProgress.current_phase_player_index != int(token.get("phase_player_index", -1)):
		return false
	if token.has("action_seq"):
		const MovePlanner = preload("res://scripts/system/ai/bot_move_planner.gd")
		if MovePlanner.action_opportunity_seq(bot_id) != int(token.get("action_seq", 0)):
			return false
	if not RegularPlay.payment_quote_is_current(bot_id, token.get("payment", {})):
		return false
	var expected_candidates: Array = token.get("candidates", [])
	var now_candidates: Array = Snapshot.visible_candidates(bot_id)
	if expected_candidates.size() != now_candidates.size():
		return false
	for i in range(expected_candidates.size()):
		if not is_same(expected_candidates[i], now_candidates[i]):
			return false
	var live_baseline: int = int(GetPlayerTotalPower.breakdown(bot_id).get("total", 0)) if (token.has("state_sig") or token.has("eval_input_sig") or token.has("eval_sig")) else 0
	if token.has("state_sig"):
		if Snapshot.state_signature(bot_id, data, now_candidates, live_baseline) != token.get("state_sig"):
			return false
	if token.has("eval_input_sig"):
		const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
		var now_eval_sig: Array = Evaluator.eval_input_signature(bot_id, data, GameProgress.current_round, live_baseline)
		if now_eval_sig != token.get("eval_input_sig"):
			return false
	elif token.has("eval_sig"):
		const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
		var now_eval: Dictionary = Evaluator.build_context(bot_id, data, GameProgress.current_round, live_baseline)
		if now_eval != token.get("eval_sig"):
			return false
	return true

static func effect_signature(effect: BaseEffect) -> Array:
	var opt_uses: Array = []
	for i in range(effect._options.size()):
		opt_uses.append(EffectManager.get_option_use_count(effect, i))
	return [
		EffectManager.get_total_use_count(effect),
		EffectManager.get_source_resource_level(effect),
		opt_uses,
	]
