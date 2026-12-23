extends RefCounted

const BROADCAST_MANAGEMENT_KIND := "broadcast_management"
const MATCH_ENV_META := &"_match_content_env"
const TerminalArchive = preload("res://scripts/net/authority/match_terminal_archive.gd")


static func _remember_match_env(host, token: Dictionary) -> void:
	if host != null:
		host.set_meta(MATCH_ENV_META, token.duplicate())


static func _restore_match_env(host) -> void:
	if host == null or not host.has_meta(MATCH_ENV_META):
		return
	var token = host.get_meta(MATCH_ENV_META)
	host.remove_meta(MATCH_ENV_META)
	if token is Dictionary and not token.is_empty():
		ContentEnvironment.restore(token)


static func _abort_unstarted_match(host, previous_environment: Dictionary) -> void:
	if host.recorder != null:
		host.recorder.close()
		host.recorder = null
	host._context = null
	GameStart.end_session()
	ContentEnvironment.restore(previous_environment)


static func start_match(host, selection, runtime_guard:Dictionary, archive_path:String, maintenance:Callable) -> bool:
	if not host.confirm_audit(): return false
	if host.restore_failed_closed or host.started or selection.rules == null or not selection.rules.is_complete():
		return host._reject("选人未完成或对局已启动")
	if selection.rules.selection_id.is_empty():
		return host._reject("选人结果缺少模式标识")
	if archive_path.is_empty():
		return host._reject("开局必须给出存档文件路径")
	if not runtime_guard.is_empty() and not preload("res://scripts/match/rule_budget.gd").new().configure(runtime_guard):
		return host._reject("规则执行保护配置无效")
	var random_stream = preload("res://scripts/match/rule_random.gd")
	var previous_random:Dictionary = random_stream.snapshot()
	if host._restart_seed == null:
		if previous_random.get("known", false):
			host._restart_seed = previous_random.seed.to_int()
		else:
			var generator := RandomNumberGenerator.new()
			generator.randomize()
			host._restart_seed = generator.seed
	random_stream.start_seed(host._restart_seed)
	var names:Dictionary = {}
	var selected:Dictionary = selection.rules.get_assignments()
	for pid in selected:
		var assignment:Dictionary = selected[pid]
		names[pid] = {"master":assignment.master._name, "servant":assignment.servant._name}
	var previous_environment:Dictionary = ContentEnvironment.capture()
	var candidate = preload("res://scripts/match/match_replay.gd").new()
	var kinds:Dictionary = {}
	for pid in selection.controllers: kinds[pid] = host.driver.seats.AI if selection.controllers[pid] == 0 else host.driver.seats.REMOTE
	if not candidate.begin(archive_path, selection.rules.player_ids, host._restart_seed, names, selection.rules.get_initial_order(), runtime_guard, kinds, maintenance, {}, selection.rules.selection_id):
		ContentEnvironment.restore(previous_environment)
		if previous_random.get("known", false): random_stream.restore(previous_random)
		else: random_stream.stop_tracking()
		return host._reject(candidate.error)
	host.recorder = candidate
	host.driver = host.recorder.driver
	host._context = host.driver.source_context
	if not SessionGeneration.validate_context(host._context).get("ok", false):
		_abort_unstarted_match(host, previous_environment)
		return host._reject("录制开局未建立可验证的规则来源")
	if not host.confirm_audit():
		_abort_unstarted_match(host, previous_environment)
		return host._reject("事务审计写入失败，启动未确认")
	host._configure_controllers(selection.controllers)
	if not host._apply_broadcast_declaration():
		_abort_unstarted_match(host, previous_environment)
		return false
	_remember_match_env(host, previous_environment)
	host._begin_notification_lifecycle()
	host.started = true
	TerminalArchive.reset(host)
	host._restart_selection = {"player_ids":selection.rules.player_ids.duplicate(), "assignments":names,
		"order":selection.rules.get_initial_order().duplicate(), "controllers":host.controllers.duplicate()}
	host._restart_guard = runtime_guard.duplicate(true)
	preload("res://scripts/net/authority/match_discard_executor.gd").claim(host, archive_path.get_base_dir())
	host._revision += 1
	return true


static func settle_terminal_archive(host) -> Dictionary:
	return TerminalArchive.settle(host)


static func finish_match_to_lobby(host, peer: int, sequence: int) -> Dictionary:
	host.error = ""
	if not host.started:
		return host._finish_rejected("not_started", "当前没有已启动对局")
	if not GameProgress.is_game_over:
		return host._finish_rejected("not_game_over", "对局尚未结束")
	if not host._issued.has(peer):
		return host._finish_rejected("missing_view", "连接没有当前对局视图")
	var issued:Dictionary = host._issued[peer]
	if sequence != issued.seq or issued.revision != host._revision:
		return host._finish_rejected("stale_view", "视图已过期")
	if issued.get("observer", -2) != host.observer_for(peer):
		return host._finish_rejected("observer_changed", "视图观察席位已变更")
	if host._archive_pulse_running:
		return host._finish_rejected("archive_busy", "正在结算回合，请等待最新视图")
	var settled:Dictionary = settle_terminal_archive(host)
	if not bool(settled.get("ok", false)):
		return host._finish_rejected(str(settled.get("code", "archive_error")), str(settled.get("reason", "终局档案关闭失败")))
	end_closed_match(host)
	return {"ok": true, "code": "finished", "reason": str(settled.get("reason", ""))}


## 记录器已关闭后的本局收尾：结束规则会话、恢复对局前内容环境、清空席位与视图签发。终局回大厅与作废共用。
static func end_closed_match(host) -> void:
	GameStart.end_session()
	_restore_match_env(host)
	host.driver = preload("res://scripts/match/match_driver.gd").new()
	host._context = null
	host.started = false
	host.controllers.clear()
	host._issued.clear()
	host._restart_selection.clear()
	host._restart_guard.clear()
	host._restart_seed = null
	host.recorder = null
	host.archive_claim = {}
	host.restored_source_claim = {}
	TerminalArchive.reset(host)
	host._revision += 1


static func absent_broadcast_candidates(host, batch_id: int) -> Array:
	var candidates: Array = []
	if not host.started or not host._broadcast_confirmation or not GameProgress.is_battle_broadcast_pending() or batch_id != GameProgress.battle_broadcast_batch_id():
		return candidates
	for seat in host.controllers:
		var controller = host.controllers[seat]
		if seat is int and controller is int and controller > 0 and GameProgress.can_confirm_battle_broadcast(seat, batch_id):
			candidates.append(seat)
	candidates.sort()
	return candidates


static func confirm_absent_broadcast(host, member: int, sequence: int, batch_id: int, seats: Array) -> Dictionary:
	host.error = ""
	var actor: int = host.observer_for(member)
	if not host.started or not host._broadcast_confirmation or not host._issued.has(member):
		return host._finish_rejected("not_started", "当前没有可确认的对局视图")
	var issued: Dictionary = host._issued[member]
	if sequence != issued.seq or issued.revision != host._revision:
		return host._finish_rejected("stale_view", "视图已过期")
	if issued.observer != actor:
		return host._finish_rejected("observer_changed", "视图观察席位已变更")
	if host._archive_pulse_running or EffectManager.runtime_guard_status().paused:
		return host._finish_rejected("paused", "规则正在结算或已暂停")
	if host.recorder != null and (not host.recorder._recording or not host.recorder.error.is_empty()):
		return host._finish_rejected("archive_error", "存档录制不可用，管理操作未确认")
	if seats.is_empty() or not GameProgress.is_battle_broadcast_pending() or batch_id != GameProgress.battle_broadcast_batch_id():
		return host._finish_rejected("stale_batch", "确认批次无效或已过期")
	var seen: Dictionary = {}
	for seat in seats:
		if not seat is int or seen.has(seat) or not host.controllers.get(seat) is int or host.controllers.get(seat, 0) <= 0 or not GameProgress.can_confirm_battle_broadcast(seat, batch_id):
			return host._finish_rejected("invalid_seats", "整批席位必须为未确认的离线真人")
		seen[seat] = true
	if not host.confirm_audit(): return host._finish_rejected("audit_error", host.error)
	var fact: Dictionary = {"action":"broadcast_confirm_absent", "actor":actor,
		"member":member, "seats":seats.duplicate(), "batch_id":batch_id, "view_seq":sequence}
	if not record_broadcast_management(host, fact, "intent"):
		return host._finish_rejected("audit_error", host.error)
	for seat in seats:
		host._run_command("confirm_battle_broadcast", [seat])
		if not host.error.is_empty():
			host._revision += 1
			return host._finish_rejected("audit_error", host.error)
		var seat_fact: Dictionary = fact.duplicate(true)
		seat_fact["seat"] = seat
		if not record_broadcast_management(host, seat_fact, "seat_confirmed"):
			host._revision += 1
			host._issued.clear()
			return host._finish_rejected("audit_error", host.error)
	host._revision += 1
	if not record_broadcast_management(host, fact, "completed") or not host.confirm_audit():
		host._issued.clear()
		return host._finish_rejected("audit_error", host.error)
	return {"ok":true, "code":"confirmed", "reason":""}


static func record_broadcast_management(host, fact: Dictionary, stage: String) -> bool:
	if host.recorder == null: return host._reject("对局未录制，战报确认无处记录")
	var record: Dictionary = fact.duplicate(true)
	record["stage"] = stage
	record["kind"] = BROADCAST_MANAGEMENT_KIND
	if not host.recorder.append_side_record(record) or not host.recorder.save.flush():
		return host._reject("战报确认写入存档失败：" + (host.recorder.error if not host.recorder.error.is_empty() else host.recorder.save.error))
	return true


static func guard_diagnostic(host) -> Dictionary:
	var effect = EffectManager.runtime_guard_effect()
	if effect == null:
		return {}
	var source = GetEffSourceCard.new().exec(effect)
	var origin = EffectManager.runtime_guard_root_effect()
	if source == null and origin != null and origin != effect:
		source = GetEffSourceCard.new().exec(origin)
	var pid:int = EffectManager.effect_fact_actor_id(effect)
	var data:Dictionary = GameData.player_data_library.get(pid, {})
	var source_name:String = source.get_shown_name() if source != null else EffectManager.effect_source_name(effect)
	return {"player":pid, "player_name":str(data.get("player_name", "未归属玩家")),
		"card":source_name if not source_name.is_empty() else "无来源卡牌",
		"effect":effect.get_shown_name(), "can_restart":not host._restart_selection.is_empty(),
		"can_skip":EffectManager.can_rollback_runtime_guard()}


static func restart_guarded_match(host) -> bool:
	host.error = ""
	if not host.confirm_audit(): return false
	if not host.started or host._restart_selection.is_empty() or not EffectManager.runtime_guard_status().paused:
		return false
	if resolve_restart_assignments(host).is_empty():
		return false
	if host.driver != null:
		host.driver.cancel_ai_work()
	GameStart.end_session()
	host.driver = preload("res://scripts/match/match_driver.gd").new()
	host._context = null
	host._issued.clear()
	host.started = false
	var assignments:Dictionary = resolve_restart_assignments(host)
	if assignments.is_empty():
		return false
	preload("res://scripts/match/rule_random.gd").start_seed(host._restart_seed)
	if not GameStart.game_start(host._restart_selection.player_ids, assignments, host._restart_selection.order, host._restart_guard):
		return host._reject("引擎拒绝重开对局")
	host._context = MatchDriver.capture_runtime_context()
	if not SessionGeneration.validate_context(host._context).get("ok", false):
		GameStart.end_session()
		return host._reject("重开未建立可验证的规则来源")
	host.driver = MatchDriver.new(null, host._context)
	if not host.confirm_audit():
		return host._reject("事务审计写入失败，重开未确认")
	host._configure_controllers(host._restart_selection.controllers)
	if not host._apply_broadcast_declaration(): return false
	host._begin_notification_lifecycle()
	host.started = true
	host._revision += 1
	return true


static func resolve_restart_assignments(host) -> Dictionary:
	var masters:Dictionary = {}
	var servants:Dictionary = {}
	for master in GameStart.get_masters_can_use(): masters[master._name] = master
	for servant in GameStart.get_servants_can_use(): servants[servant._name] = servant
	var assignments:Dictionary = {}
	for pid in host._restart_selection.assignments:
		var names:Dictionary = host._restart_selection.assignments[pid]
		if not masters.has(names.master) or not servants.has(names.servant):
			host._reject("批准数据无法恢复原阵容")
			return {}
		assignments[pid] = {"master":masters[names.master], "servant":servants[names.servant]}
	return assignments


static func continue_runtime_guard(host, peer: int, sequence: int, action:String) -> bool:
	host.error = ""
	if not host.started or not host._issued.has(peer):
		return host._reject("连接没有当前对局视图")
	if sequence != host._issued[peer].seq or host._issued[peer].revision != host._revision:
		return host._reject("视图已过期")
	var before:Dictionary = EffectManager.runtime_guard_status()
	if not before.paused:
		return host._reject("当前没有暂停的规则执行")
	var audit = preload("res://scripts/match/match_journal.gd")
	if not host.confirm_audit(): return host._reject("事务审计不可用，管理操作未确认")
	var actor:int = host.observer_for(peer)
	var accepted:bool = false
	if action == "guard_continue":
		accepted = EffectManager.resume_runtime_guard()
	elif action == "guard_skip":
		if not EffectManager.skip_runtime_guard():
			if not audit.audit_error.is_empty(): host._revision += 1
			return host._reject("事务审计写入失败，回滚未确认" if not audit.audit_error.is_empty() else "缺少完整回滚检查点，不能跳过效果")
		accepted = true
	elif action == "guard_restart":
		accepted = restart_guarded_match(host)
	elif action == "guard_lobby":
		if host.driver != null:
			host.driver.cancel_ai_work()
		if host.recorder != null:
			host.recorder.close()
			host.recorder = null
		GameStart.end_session()
		_restore_match_env(host)
		host.driver = preload("res://scripts/match/match_driver.gd").new()
		host._context = null
		host.started = false
		host.controllers.clear()
		host._issued.clear()
		host._restart_selection.clear()
		host._restart_guard.clear()
		host._restart_seed = null
		preload("res://scripts/match/rule_random.gd").stop_tracking()
		accepted = true
	if not accepted:
		if not audit.audit_error.is_empty():
			host._revision += 1
			return host._reject("事务审计写入失败，管理操作未确认")
		return host._reject(host.error if not host.error.is_empty() else "当前没有可继续的规则执行")
	if not host.confirm_audit():
		host._revision += 1
		return host._reject("事务审计写入失败，管理操作未确认")
	GameLog.record("room_management", actor, -1, "", null, [action],
		{"action": action, "peer": peer, "view_seq": sequence,
		"paused_before": before.paused, "paused_after": EffectManager.runtime_guard_status().paused})
	host._revision += 1
	return true


static func restore_archive(host, source:String, bindings:Dictionary, target:String, maintenance:Callable, crash_recovery := false) -> bool:
	host.error = ""
	if host.restore_failed_closed or host.started or host._archive_pulse_running or target.is_empty() or DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
		return host._reject("当前不能恢复，或续写目录已存在")
	var save_file = preload("res://scripts/match/save_file.gd")
	if GameStart._started or SessionGeneration.current_token().ok or save_file.is_path_open(target):
		return host._reject("全局规则或录制器仍活跃，拒绝覆盖原局")
	if not host.confirm_audit(): return false
	var parsed:Dictionary = save_file.read(source, maintenance)
	if not parsed.ok:
		return host._reject(str(parsed.error))
	var header:Dictionary = parsed.header
	var validation:Dictionary = preload("res://scripts/net/session/recovery_seat_bindings.gd").validate(header, bindings)
	if not validation.ok:
		return host._reject(validation.error)
	# 读源档期间维护回调可能改变前置条件；安装前再校验一次。
	if DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
		return host._reject("当前不能恢复，或续写目录已存在")
	if GameStart._started or SessionGeneration.current_token().ok or save_file.is_path_open(target):
		return host._reject("全局规则或录制器仍活跃，拒绝覆盖原局")
	var previous_environment:Dictionary = ContentEnvironment.capture()
	var candidate = preload("res://scripts/match/match_replay.gd").new()
	host._restore_stage("load_resume_begin")
	var accepted:bool = candidate.load_initial_and_resume(source, target, maintenance, crash_recovery, host._broadcast_confirmation)
	host._restore_stage("load_resume_end")
	if not accepted:
		# 加载器仍持维护锁时按本次会话身份清理，没有交接时不能释放全局。
		if not SessionGeneration.current_token().ok: ContentEnvironment.restore(previous_environment)
		host.restore_failed_closed = candidate.error != candidate.LoaderOps.GUARD_BROADCAST_MISMATCH
		return host._reject(candidate.error if not candidate.error.is_empty() else "事务审计写入失败，恢复未确认")
	var source_context:SessionContext = candidate.driver.source_context
	var guard_stop:bool = candidate.last_restore.has("guard_point")
	var refusal := ""
	if not SessionGeneration.validate_context(source_context).ok:
		refusal = "恢复未建立可验证的规则来源"
	elif not guard_stop and GameProgress.battle_broadcast_requires_confirm != host._broadcast_confirmation:
		# 普通停点沿用记录声明的规则动作；守卫停点不能额外执行会重新播种的动作。
		candidate.perform("set_broadcast_enabled", [host._broadcast_confirmation])
		if not candidate.error.is_empty() or GameProgress.battle_broadcast_requires_confirm != host._broadcast_confirmation:
			refusal = "播报能力声明审计失败，恢复未确认"
	if not refusal.is_empty():
		candidate._close_unchecked()
		host.restore_failed_closed = true
		if SessionGeneration.validate_original_context(source_context).ok:
			ContentEnvironment.restore(previous_environment)
			GameStart.end_session()
			if not SessionGeneration.current_token().ok:
				preload("res://scripts/match/match_journal.gd").reset_audit_memory()
		return host._reject(refusal)
	# 只有已恢复、来源有效且播报处理成功的候选才发布给宿主。
	host.recorder = candidate
	host.driver = candidate.driver
	host._context = source_context
	host.builder = preload("res://scripts/match/view_builder.gd").new()
	host.seat_query = preload("res://scripts/match/match_seat_query.gd").new(host.builder)
	host._configure_controllers(bindings)

	host._issued.clear()
	host._restart_selection = {"player_ids":header.players.duplicate(), "assignments":header.assignments.duplicate(true), "order":header.order.duplicate(), "controllers":bindings.duplicate()}
	host._restart_guard = header.get("runtime_guard", {}).duplicate(true)
	host._restart_seed = header.seed
	_remember_match_env(host, previous_environment)
	host._begin_notification_lifecycle()
	host.started = true
	TerminalArchive.reset(host)
	preload("res://scripts/net/authority/match_discard_executor.gd").claim(host, target.get_base_dir())
	if not guard_stop and GameProgress.current_player_id < 0 and not GameProgress.is_game_over:
		host._advance_archive_frames()
	host._revision += 1
	return true
