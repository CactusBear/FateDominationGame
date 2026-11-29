class_name NetworkMatchAuthority
extends RefCounted

var driver = preload("res://scripts/match/match_driver.gd").new()
var builder = preload("res://scripts/match/view_builder.gd").new()
var seat_query = preload("res://scripts/match/match_seat_query.gd").new(builder)
var commands = preload("res://scripts/match/match_commands.gd").new()
var controllers: Dictionary = {}
var error: String = ""
var started: bool = false
var restore_failed_closed:bool = false
var _issued: Dictionary = {}
var _visibility_known: Dictionary = {}
var _revision: int = 0
var _restart_selection:Dictionary = {}
var _restart_guard:Dictionary = {}
var _restart_seed = null
var _context: SessionContext = null
var recorder
## 本局记录文件的运行期身份登记（卷+文件号）；只在内存，不写存档。作废据此删除，见 match_discard_executor.gd。
var archive_claim:Dictionary = {}
var restored_source_claim:Dictionary = {}
var last_finished_replay_path:String = ""
var _terminal_archive_settled:bool = false
var _terminal_archive_result:Dictionary = {}
var _archive_pulse_running:bool = false
var _archive_changed:bool = false
var _archive_serial:int = 0
static var _start_busy:bool = false
var _restoring_archive:bool = false
var _notification_instance: String = MatchViewBuilder.new_notification_epoch()
var _notification_generation: int = 0
var _notification_boundaries: Dictionary = {}
var _broadcast_confirmation: bool = false
var _broadcast_batch: int = 0
var _broadcast_ai_elapsed: float = 0.0
## 推进暂停令牌：令牌名 -> 剩余秒数（<0 表示不限时）。只存运行期，不入存档、不进回放。
var _advance_holds: Dictionary = {}
## 游戏内退出投票独立于展示暂停和管理员暂停；同时阻止真人和自动规则推进。
var _exit_vote_paused:bool = false

func set_exit_vote_paused(value:bool) -> void:
	if value == _exit_vote_paused: return
	_exit_vote_paused = value
	_revision += 1

## 战报确认在存档里的附属记录类别。
const BROADCAST_MANAGEMENT_KIND := "broadcast_management"
const BROADCAST_AI_CONFIRM_STEP: float = 0.28
const Lifecycle = preload("res://scripts/net/authority/match_authority_lifecycle.gd")

## 只读权威修订水位；中止对局不归零，不签发视图或推进规则。
func current_revision() -> int:
	return _revision

## 调用方在 start 前声明消费/确认能力；不以 AI/headless 或有连接推测。
## session/worker 共享文件由其所有者显式调用，未调用保持非阻塞默认。
func declare_broadcast_confirmation(enabled: bool) -> bool:
	if started or _restoring_archive: return false
	_broadcast_confirmation = enabled
	return true

## 仅由认证绑定/恢复提交调用；不是首 view，也不是普通 changed。
## 不回滚的分配器水位涵盖已经移出队列的旧记录。
func bind_notification_boundary(peer: int) -> void:
	var cutoff: int = EffectManager.latest_allocated_message_serial()
	_notification_boundaries[peer] = {"generation": _notification_generation,
		"observer": observer_for(peer), "serial": cutoff}
	_issued.erase(peer)

## 只在成功接纳新的规则生命周期后推进；不使用规则协程号或 view.seq。
func _begin_notification_lifecycle() -> void:
	_notification_boundaries.clear()
	_notification_generation += 1
	builder.set_notification_epoch("%s-%d" % [_notification_instance, _notification_generation])

## 权威提交闸：审计故障不可转换为动作/管理成功，也不可退回无录制推进。
func confirm_audit() -> bool:
	if preload("res://scripts/match/match_journal.gd").flush_audit(): return true
	EffectManager.mark_guard_audit_failed(EffectManager.runtime_guard_effect())
	_issued.clear()
	return _reject("事务审计不可用，操作未确认")

## 四模式强制录制（D90.19-45/53）：archive_path 是新存档文件路径（.fatesave），必须给出，不再有不录制开局。
func start(selection, runtime_guard:Dictionary = {}, archive_path:String = "", maintenance:Callable = Callable()) -> bool:
	if _start_busy or preload("res://scripts/match/match_replay.gd")._maintenance_busy: return false # 不覆盖正在启动实例的 error。
	_start_busy = true
	var accepted:bool = _start(selection, runtime_guard, archive_path, maintenance)
	_start_busy = false
	return accepted

func _start(selection, runtime_guard:Dictionary, archive_path:String, maintenance:Callable) -> bool:
	return Lifecycle.start_match(self, selection, runtime_guard, archive_path, maintenance)

func observer_for(peer: int) -> int:
	if peer <= 0:
		return -1
	for seat in controllers:
		if controllers[seat] == peer:
			return seat
	return -1

func _configure_controllers(seats:Dictionary) -> void:
	controllers = seats.duplicate()
	_broadcast_batch = 0
	_broadcast_ai_elapsed = 0.0
	# 报价在构造时按来源捕获；每次开局/重开/恢复后用本局来源重建，旧局或建权威时的空报价不得沿用。
	seat_query = preload("res://scripts/match/match_seat_query.gd").new(builder, _context)
	driver.seats.default_kind = driver.seats.VACANT
	for seat in controllers:
		driver.seats.set_kind(seat, driver.seats.AI if controllers[seat] == 0 else driver.seats.REMOTE)

## 声明变化是规则写入；录制与审计失败不得冒充启动成功。
func _apply_broadcast_declaration() -> bool:
	if recorder != null and recorder._recording:
		_run_recorded_driver("set_broadcast_enabled", [_broadcast_confirmation])
		if not recorder.error.is_empty(): return false
	else:
		GameProgress.battle_broadcast_requires_confirm = _broadcast_confirmation
	return confirm_audit()

func view_for(peer: int) -> Dictionary:
	if not started or not SessionGeneration.validate_context(_context).get("ok", false):
		return {}
	var boundary: Dictionary = _notification_boundaries.get(peer, {})
	var cutoff: int = -1
	if not boundary.is_empty() and boundary.generation == _notification_generation:
		if boundary.observer != observer_for(peer):
			_reject("通知观察席位已变更，须重新绑定")
			return {}
		cutoff = boundary.serial
	var view: Dictionary = builder.build(observer_for(peer), cutoff)
	if view.is_empty():
		_reject(builder.notification_error)
		return {}
	_issued[peer] = {"seq": view.seq, "revision": _revision, "observer": observer_for(peer), "context": _context,
		"guard_paused": EffectManager.runtime_guard_status().paused}
	return view

## 只接收已经生成的正式视图；首次视图建立已知基线，不制造虚假的亮出节点。
func note_visibility_published(peer: int, view: Dictionary) -> bool:
	if not view.get("seq") is int or not view.get("observer", observer_for(peer)) is int:
		return false
	var observer: int = observer_for(peer)
	var visible_ids: Array = []
	_collect_visible_ids(view, visible_ids, {})
	var known: Dictionary = _visibility_known.get(observer, {})
	if not _visibility_known.has(observer):
		for view_id in visible_ids: known[view_id] = true
		_visibility_known[observer] = known
		return true
	var newly_visible: Array = []
	for view_id in visible_ids:
		if not known.has(view_id): newly_visible.append(view_id)
	if newly_visible.is_empty(): return true
	var objects: Array = []
	for view_id in newly_visible:
		if int(view_id) <= 0: return false
		objects.append(int(view_id))
	if recorder != null and recorder._recording:
		if not recorder.record_visibility_node(observer, int(view.seq), objects):
			error = recorder.error
			return false
	for view_id in newly_visible: known[view_id] = true
	_visibility_known[observer] = known
	return true

func clear_visibility_history() -> void:
	_visibility_known.clear()

func _collect_visible_ids(value, result: Array, seen: Dictionary) -> void:
	if value is Dictionary:
		if value.get("visible", false) == true and value.get("id") is int and int(value.id) > 0:
			var view_id: int = int(value.id)
			if not seen.has(view_id):
				seen[view_id] = true
				result.append(view_id)
		for key in value: _collect_visible_ids(value[key], result, seen)
	elif value is Array:
		for item in value: _collect_visible_ids(item, result, seen)

func finish_match_to_lobby(peer: int, sequence: int) -> Dictionary:
	return Lifecycle.finish_match_to_lobby(self, peer, sequence)

func settle_terminal_archive() -> Dictionary:
	return Lifecycle.settle_terminal_archive(self)

func _finish_rejected(code:String, reason:String) -> Dictionary:
	_reject(reason)
	return {"ok": false, "code": code, "reason": reason}

func absent_broadcast_candidates(batch_id: int) -> Array:
	return Lifecycle.absent_broadcast_candidates(self, batch_id)

func confirm_absent_broadcast(member: int, sequence: int, batch_id: int, seats: Array) -> Dictionary:
	return Lifecycle.confirm_absent_broadcast(self, member, sequence, batch_id, seats)

func _record_broadcast_management(fact: Dictionary, stage: String) -> bool:
	return Lifecycle.record_broadcast_management(self, fact, stage)

func submit(peer: int, sequence: int, kind: String, args: Dictionary) -> bool:
	error = ""
	var audit = preload("res://scripts/match/match_journal.gd")
	if not confirm_audit(): return _reject("事务审计不可用，操作未确认")
	var accepted:bool = _submit(peer, sequence, kind, args)
	if not confirm_audit():
		# 规则可能已变更，拒绝成功回执同时使旧视图失效，不重做动作。
		_revision += 1
		return _reject("事务审计写入失败，操作未确认")
	return accepted and error.is_empty()

func _submit(peer: int, sequence: int, kind: String, args: Dictionary) -> bool:
	error = ""
	if _exit_vote_paused: return _reject("保存退出投票期间对局已暂停")
	if not SessionGeneration.validate_context(_context).get("ok", false):
		return _reject("对局来源已失效")
	var seat := observer_for(peer)
	if not started or seat < 0 or not _issued.has(peer):
		return _reject("连接没有可操作座位")
	if sequence != _issued[peer].seq or _issued[peer].revision != _revision:
		return _reject("视图已过期")
	if not is_same(_issued[peer].get("context"), _context):
		return _reject("请求来源已变更")
	if _issued[peer].get("observer", -2) != seat:
		return _reject("视图观察席位已变更")
	if _archive_pulse_running:
		return _reject("正在结算回合，请等待最新视图")
	if EffectManager.runtime_guard_status().paused:
		return _reject("规则执行已暂停，等待房主处理")
	# 连接与版本闸属于权威端；业务校验与执行仅分派一次。
	var dispatcher = preload("res://scripts/match/match_command_dispatcher.gd").new(
		EffectManager.is_card_selection_valid, EffectManager.location_option_origin_allowed)
	var result: Dictionary = dispatcher.dispatch(seat, kind, args, builder.ids, _run_command, _context)
	_revision += int(result.revision_delta)
	# 执行路径的审计/录制错误优先，不以业务拒绝覆盖故障原因。
	if error.is_empty():
		error = str(result.reason)
	return bool(result.ok)

func guard_diagnostic() -> Dictionary:
	return Lifecycle.guard_diagnostic(self)

func restart_guarded_match() -> bool:
	return Lifecycle.restart_guarded_match(self)

func _resolve_restart_assignments() -> Dictionary:
	return Lifecycle.resolve_restart_assignments(self)

func continue_runtime_guard(peer: int, sequence: int, action:String = "guard_continue") -> bool:
	if _exit_vote_paused: return _reject("保存退出投票期间对局已暂停")
	return Lifecycle.continue_runtime_guard(self, peer, sequence, action)

## 登记或撤销一枚「推进暂停」令牌：有任何令牌在手时 step 不推进 AI、不自动结束阶段；真人命令不受影响。
## owner 为空串时忽略。max_seconds >= 0 时令牌到时自动作废（按 step 传入的 delta 累减，不读真实时钟，
## 持有者卡死也不会锁死对局）；< 0 表示不限时，由持有者负责撤销。同一 owner 重复登记会刷新剩余时间。
func hold_advance(owner: String, held: bool, max_seconds: float = -1.0) -> void:
	if owner.is_empty():
		return
	if held:
		_advance_holds[owner] = max_seconds
	else:
		_advance_holds.erase(owner)

func advance_held() -> bool:
	return not _advance_holds.is_empty()

func _tick_advance_holds(delta: float) -> void:
	for owner in _advance_holds.keys():
		var left: float = float(_advance_holds[owner])
		if left < 0.0:
			continue
		left -= maxf(0.0, delta)
		if left <= 0.0:
			_advance_holds.erase(owner)
		else:
			_advance_holds[owner] = left

func step(delta: float) -> bool:
	if not confirm_audit(): return false
	var changed:bool = _step(delta)
	if not confirm_audit():
		_revision += 1
		return false
	return changed

func _step(delta: float) -> bool:
	if _exit_vote_paused: return false
	if _archive_pulse_running:
		return false
	if advance_held():
		_tick_advance_holds(delta)
		return false
	if _archive_changed:
		_archive_changed = false
		return true
	if not started:
		return false
	if EffectManager.runtime_guard_status().paused:
		# 帧间也可能暂停。让当前版本的未暂停视图失效一次，不依赖房主的连接号。
		for issued:Dictionary in _issued.values():
			if issued.revision == _revision and not issued.guard_paused:
				_revision += 1
				return true
		return false
	if GameProgress.is_battle_broadcast_pending():
		return _step_broadcast_confirmation(delta)
	var changed:bool = false
	if recorder == null or not recorder._recording:
		changed = driver.answer_pending_for_bots()
		changed = driver.step(delta) or changed
	else:
		# 每个答复重新读取下一份等待，不把跨答复失效的对象带入日志。
		var effect = EffectManager.get_pending_active_effect()
		if effect != null and driver.seats.is_ai(effect._trigger_player_id):
			changed = bool(_run_recorded_driver("answer_effect")) or changed
		for kind in ["card", "player", "location"]:
			if _archive_pulse_running: break
			var pending:Dictionary = EffectManager.call("get_pending_" + kind + "_selection")
			if driver._bot_owns_request(pending):
				changed = bool(_run_recorded_driver("answer_" + kind)) or changed
		if not _archive_pulse_running:
			var action:String = driver.prepare_step(delta)
			if action == "end_current_player_action":
				changed = bool(_run_command(action, [true])) or changed
			elif action == "ai_turn":
				_run_recorded_driver(action, [GameProgress.current_player_id])
				changed = true
	if changed:
		_revision += 1
	return changed

## 屏障期间只处理显式 AI 控制席；真人、断线真人、未知控制声明均不托管。
func _step_broadcast_confirmation(delta: float) -> bool:
	if not _broadcast_confirmation: return false
	var batch: int = GameProgress.battle_broadcast_batch_id()
	if batch != _broadcast_batch:
		_broadcast_batch = batch
		_broadcast_ai_elapsed = 0.0
	_broadcast_ai_elapsed += maxf(0.0, delta)
	if _broadcast_ai_elapsed < BROADCAST_AI_CONFIRM_STEP: return false
	for seat in GameProgress.battle_broadcast_confirmers():
		if not controllers.has(seat) or not controllers[seat] is int or controllers[seat] != 0: continue
		if not GameProgress.can_confirm_battle_broadcast(seat, batch): continue
		_broadcast_ai_elapsed = 0.0
		_run_command("confirm_battle_broadcast", [seat])
		_revision += 1
		return true
	return false

func _run_command(kind:String, args:Array, requested_context:Variant = null):
	var audit = preload("res://scripts/match/match_journal.gd")
	var source: SessionContext = requested_context as SessionContext if requested_context != null else _context
	if not SessionGeneration.validate_context(source).get("ok", false):
		return _reject("对局来源已失效")
	if not confirm_audit(): return _reject("事务审计不可用，操作未确认")
	var result
	if recorder == null or not recorder._recording:
		if kind == "end_current_player_action":
			result = GameProgress.end_current_player_action(source, args[0] if not args.is_empty() else false)
		else:
			var forwarded: Array = args.duplicate()
			if kind in ["submit_group", "request_manual_activation", "set_card_concealed", "deploy", "move", "deploy_to_area", "submit_option_choice", "submit_active_choice", "cancel_pending_choice", "submit_card_selection", "submit_player_selection", "submit_location_selection"]:
				forwarded.append(source)
			result = commands.callv(kind, forwarded)
	else:
		result = _run_recorded_driver(kind, args)
	if not confirm_audit():
		_revision += 1
		return _reject("事务审计写入失败，操作未确认")
	return result

func _run_recorded_driver(kind:String, args:Array = []):
	if not confirm_audit():
		return _reject("事务审计不可用，录制动作未确认")
	var result = recorder.perform(kind, args)
	if not recorder.error.is_empty():
		# 保留最后可信日志，不重做可能已经生效的动作；停止录制后仍使用原引擎。
		error = "存档录制已停止：" + recorder.error
		recorder.close()
		_revision += 1
		return false
	if not confirm_audit():
		_revision += 1
		return _reject("事务审计写入失败，录制动作未确认")
	if GameProgress.current_player_id < 0 and not GameProgress.is_game_over:
		_advance_archive_frames()
	return result

func _advance_archive_frames() -> void:
	var serial:int = _archive_serial
	_archive_pulse_running = true
	await recorder.pulse()
	if serial != _archive_serial: return
	_archive_pulse_running = false
	if not recorder.error.is_empty(): recorder.close()
	if not confirm_audit():
		_revision += 1
		return
	_revision += 1
	_archive_changed = true

## 记录器已关闭后结束本局（终局回大厅与作废共用）。
func end_closed_match() -> void:
	Lifecycle.end_closed_match(self)

func close_archive() -> bool:
	var confirmed:bool = confirm_audit()
	_archive_serial += 1
	if recorder != null and not recorder.close(): confirmed = false
	_archive_pulse_running = false
	_archive_changed = false
	return confirmed

func restore_archive(source:String, bindings:Dictionary, target:String, maintenance:Callable = Callable(), crash_recovery := false) -> bool:
	if _start_busy or preload("res://scripts/match/match_replay.gd")._maintenance_busy: return false
	_start_busy = true
	_restoring_archive = true
	var accepted:bool = Lifecycle.restore_archive(self, source, bindings, target, maintenance, crash_recovery)
	_restoring_archive = false
	_start_busy = false
	return accepted

func _restore_stage(stage:String) -> void:
	if OS.get_environment("FD_RESTORE_STAGE_TIMING") != "1": return
	print("RESTORE_SEGMENT pid=", OS.get_process_id(), " ticks_usec=", Time.get_ticks_usec(), " stage=", stage)

func pending_for(peer: int) -> Dictionary:
	var seat := observer_for(peer)
	if not started or seat < 0:
		return {}
	return seat_query.pending(seat)

## 提示仅用于呈现；所有提交仍执行当前时刻的规则校验。
func preview_group(peer: int, sequence: int, card_ids: Array, hidden: Array) -> Dictionary:
	var seat := observer_for(peer)
	if not started or seat < 0 or not _issued.has(peer):
		return {"ok": false}
	if sequence != _issued[peer].seq or _issued[peer].revision != _revision:
		return {"ok": false}
	if card_ids.size() != hidden.size():
		return {"ok": false}
	var cards: Array = []
	var flags: Array = []
	for index in range(card_ids.size()):
		if not card_ids[index] is int or not hidden[index] is bool:
			return {"ok": false}
		var card = builder.ids.object_for(card_ids[index])
		cards.append(card)
		flags.append(hidden[index])
	var result:Dictionary = seat_query.preview(seat, cards, flags)
	if result.get("ok", false): result.view_seq = sequence
	return result

func actions_for(peer: int) -> Dictionary:
	var seat := observer_for(peer)
	if not started or seat < 0:
		return {}
	return seat_query.actions(seat)

func _reject(reason: String) -> bool:
	error = reason
	return false
