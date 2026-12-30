extends RefCounted

## 单次行动机会的短计划状态（纯值实例对象，由 MatchDriver 持有，绝不进全局静态表）。
## 只保存目标步骤、必要条件与已完成标记；不持有规则对象或卡牌引用。

var _session_token: Variant = null
var _scope_key: Array = []
var _goal: String = ""
var _pending_steps: Array = []
var _completed_steps: Dictionary = {}
var _base_magic: float = 0.0
var _invalid_reason: String = ""


func clear() -> void:
	_session_token = null
	_scope_key = []
	_goal = ""
	_pending_steps.clear()
	_completed_steps.clear()
	_base_magic = 0.0
	_invalid_reason = ""


func invalidate(reason: String) -> void:
	_pending_steps.clear()
	_invalid_reason = reason


func is_active() -> bool:
	return not _scope_key.is_empty() and not _pending_steps.is_empty() and _invalid_reason.is_empty()


func invalid_reason() -> String:
	return _invalid_reason


func has_completed(step_kind: String) -> bool:
	return bool(_completed_steps.get(step_kind, false))


func next_step() -> Dictionary:
	if not is_active():
		return {}
	return (_pending_steps[0] as Dictionary).duplicate(true)


func base_magic() -> float:
	return _base_magic


const MovePlanner = preload("res://scripts/system/ai/bot_move_planner.gd")

## 同步当前行动机会；换会话、换回合/阶段/顺位/额外行动序号/座位时立即作废旧计划并重绑。
func sync_opportunity(bot_id: int, source_context: SessionContext, current_magic: float, area_id: String, round_id: int, phase_index: int, phase_player_index: int, action_seq: int = 0) -> bool:
	if source_context == null or not SessionGeneration.validate_context(source_context).ok:
		clear()
		return false
	var token: Variant = source_context.token()
	var next_scope := [bot_id, round_id, phase_index, phase_player_index, action_seq]
	if _session_token == null or not is_same(_session_token, token) or _scope_key != next_scope:
		clear()
		_session_token = token
		_scope_key = next_scope
		_base_magic = current_magic
		_goal = area_id
		return true
	# 魔力等已支付资源直接采用最新真实基准，不二次扣算
	_base_magic = current_magic
	if _goal != area_id and not _pending_steps.is_empty():
		_goal = area_id
		_invalid_reason = "area_changed"
		_pending_steps.clear()
	return true


## 便捷同步：直接从当前对局状态读取座位魔力与区域，绑定或失效重绑当前行动机会。
func sync_for_player(bot_id: int, source_context: SessionContext) -> bool:
	var data: Dictionary = GameDataManager.find_player_data(bot_id)
	if data.is_empty():
		clear()
		return false
	var magic: float = float(data.magic.number) if data.get("magic") is BaseNumber else 0.0
	var area := AreaActionRules.current_area(data)
	var area_id := str(area._area_id) if area != null else ""
	return sync_opportunity(bot_id, source_context, magic, area_id, GameProgress.current_round, GameProgress.current_phase_index, GameProgress.current_phase_player_index, MovePlanner.action_opportunity_seq(bot_id))


static func _current_magic(data: Dictionary) -> float:
	return float(data.magic.number) if data.get("magic") is BaseNumber else 0.0


func check_step(step_kind: String, data: Dictionary, source_context: SessionContext) -> bool:
	return can_execute(step_kind, source_context, _current_magic(data), EffectManager.is_waiting_for_choice())


func record_done(step_kind: String, data: Dictionary) -> void:
	mark_step_done(step_kind, _current_magic(data))


func record_failed(step_kind: String, reason: String, data: Dictionary) -> void:
	mark_step_failed(step_kind, reason, _current_magic(data))


## 登记本次机会拟执行的纯值步骤（例如 ["charge", "move", "play"]），仅存步骤种类和目标元数据。
func set_plan(steps: Array, goal_area: String = "") -> void:
	_pending_steps.clear()
	_invalid_reason = ""
	if not goal_area.is_empty():
		_goal = goal_area
	for raw in steps:
		if not raw is Dictionary:
			continue
		var kind := str(raw.get("kind", ""))
		if kind.is_empty() or has_completed(kind):
			continue
		_pending_steps.append({
			"kind": kind,
			"target_area": str(raw.get("target_area", "")),
			"min_magic": float(raw.get("min_magic", 0.0)),
		})


## 执行某一步前复核：会话有效性、无待答阻塞、资源下限满足且未重复执行。
func can_execute(step_kind: String, source_context: SessionContext, current_magic: float, waiting_for_choice: bool) -> bool:
	if source_context == null or _session_token == null or not is_same(_session_token, source_context.token()):
		invalidate("session_changed")
		return false
	if not SessionGeneration.validate_context(source_context).ok:
		invalidate("source_invalid")
		return false
	if waiting_for_choice:
		invalidate("waiting_for_choice")
		return false
	if has_completed(step_kind):
		return false
	_base_magic = current_magic
	if not _pending_steps.is_empty() and str(_pending_steps[0].get("kind", "")) == step_kind:
		if current_magic < float(_pending_steps[0].get("min_magic", 0.0)):
			invalidate("insufficient_magic")
			return false
	return true


## 记录一步已完成（或已尝试且不可重试），并更新真实剩余魔力基准。
func mark_step_done(step_kind: String, remaining_magic: float) -> void:
	_completed_steps[step_kind] = true
	_base_magic = remaining_magic
	var kept: Array = []
	for s in _pending_steps:
		if str(s.get("kind", "")) != step_kind:
			kept.append(s)
	_pending_steps = kept
	if not _pending_steps.is_empty():
		_invalid_reason = ""


## 记录某一步失败（例如移动失败）：标记不可重复重试，但允许后续留在原地继续出牌。
func mark_step_failed(step_kind: String, reason: String, remaining_magic: float) -> void:
	_base_magic = remaining_magic
	if step_kind == "move":
		_completed_steps["move"] = true
		var kept: Array = []
		for s in _pending_steps:
			if str(s.get("kind", "")) != "move":
				kept.append(s)
		_pending_steps = kept
		_invalid_reason = ""
	else:
		invalidate(reason)


func snapshot() -> Dictionary:
	return {
		"scope": _scope_key.duplicate(),
		"goal": _goal,
		"base_magic": _base_magic,
		"completed": _completed_steps.duplicate(true),
		"pending": _pending_steps.duplicate(true),
		"invalid_reason": _invalid_reason,
	}
