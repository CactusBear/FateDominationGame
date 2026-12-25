extends RefCounted

## 只读时间观测；消费者不能借进度批准数据或改变规则预算。
signal progress(budget_seconds:float, remaining_seconds:float)

static func room_options(settings:Dictionary, humans:int) -> Dictionary:
	var count:int = maxi(int(settings.minimum), humans + int(settings.ai_count))
	var seconds:float = settings.get("random_sim_budget_sec", 0.0)
	var guard:Dictionary = settings.get("runtime_guard", {}).duplicate(true)
	if not guard.get("enabled", false): guard = {"enabled":true,"steps":0,"seconds":seconds}
	return {"enabled":settings.get("random_sim_enabled", false), "seconds":seconds, "guard":guard,
		"game_mode":settings.get("game_mode", "standard"), "selection_mode":settings.selection_mode,
		"minimum":settings.minimum, "capacity":settings.capacity, "ai_count":settings.ai_count, "player_ids":Array(range(count))}

## 模拟局临时存档的目录；只放本模块写的模拟存档。
const SIMULATION_SAVE_ROOT := "user://validation_saves"

## 只删本模块写的那一份模拟存档；不存在算成功。
static func _remove_simulation_save(archive:String) -> bool:
	if not FileAccess.file_exists(archive): return true
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(archive)) == OK

## 只能在独立预检进程使用；复用正式选人和权威规则，不接管真人会话。
func run(tree:SceneTree, mode_config:Dictionary, player_ids:Array, enabled:bool, seconds:float, guard:Dictionary, seeds:Array = [], selected:Dictionary = {}) -> Dictionary:
	var report:Dictionary = {"ok":false, "enabled":enabled, "budget_seconds":seconds, "cases":[], "effects":[], "warnings":[], "errors":[]}
	if not is_finite(seconds) or seconds < 0:
		report.errors.append("随机模拟时间预算无效")
		return report
	if not enabled or seconds == 0:
		report.ok = true
		return report
	if tree == null or GameStart._started or player_ids.is_empty() or not guard.get("enabled", false) or not preload("res://scripts/match/rule_budget.gd").new().configure(guard):
		report.errors.append("随机模拟需要独立规则会话、显式席位及已启用的保护配置")
		return report
	var mode_id:String = "standard"
	if not selected.is_empty():
		mode_id = selected.mode.id
		mode_config = selected.selection
	var script = preload("res://scripts/selection/selection_catalog.gd").registered_script(mode_config.get("script"))
	if not script is Script or not script.can_instantiate() or not is_instance_of(script.new(), preload("res://scripts/selection/selection_mode.gd")):
		report.errors.append("随机模拟选人模式类型无效")
		return report
	var seats:Dictionary = {}
	for id in player_ids:
		if not id is int or id < 0 or seats.has(id):
			report.errors.append("随机模拟席位无效或重复")
			return report
		seats[id] = 0
	for value in seeds:
		if not value is int:
			report.errors.append("复现种子必须为整数")
			return report
	# 载入器隔离入口不会自动重建地图；沿既有完整会话复位重建批准数据。
	GameStart.end_session()
	var started_msec:int = Time.get_ticks_msec()
	var deadline:int = started_msec + int(seconds * 1000.0)
	progress.emit(seconds, seconds)
	var stream = preload("res://scripts/match/rule_random.gd")
	while Time.get_ticks_msec() < deadline and (seeds.is_empty() or report.cases.size() < seeds.size()):
		var match_seed:int = Crypto.new().generate_random_bytes(8).decode_s64(0) if seeds.is_empty() else seeds[report.cases.size()]
		stream.start_seed(match_seed)
		var selection = preload("res://scripts/net/authority/selection_authority.gd").new()
		var masters := GameStart.get_masters_can_use()
		var servants := GameStart.get_servants_can_use()
		if not selected.is_empty():
			const Modes = preload("res://scripts/system/match_mode_definition.gd")
			masters = Modes.roster(selected, "master", masters)
			servants = Modes.roster(selected, "servant", servants)
		if not selection.setup(script.new(), seats, masters, servants, mode_config):
			report.errors.append(selection.error)
			break
		var authority = preload("res://scripts/net/authority/match_authority.gd").new()
		var entry:Dictionary = {"seed":str(match_seed), "assignments":{}, "rounds":0, "steps":0, "completed":false, "status":"running", "effects":[]}
		for id in selection.rules.get_assignments():
			var assignment:Dictionary = selection.rules.get_assignments()[id]
			entry.assignments[str(id)] = {"master":assignment.master._name, "servant":assignment.servant._name}
		# 四模式强制录制（D90.19-45/53）：模拟局也录制，存档写进本次校验自己的临时目录，本局结束即删。
		var archive:String = SIMULATION_SAVE_ROOT.path_join("sim_%d_%s.fatesave" % [report.cases.size(), Crypto.new().generate_random_bytes(8).hex_encode()])
		if not authority.start(selection, guard, archive, Callable(), mode_id):
			report.errors.append(authority.error)
			_remove_simulation_save(archive)
			break
		var creation:Dictionary = authority.recorder.inspect_initial_creation()
		if not creation.ok:
			entry.status = "creation_failed"
			report.errors.append(str(creation.error))
			report["creation_diagnostic"] = creation.get("diagnostic", {})
		authority.driver.step_interval = 0.0
		authority.driver.ai_fast_mode = true
		authority.driver.ai_search_budget = 16
		authority.driver.ai_search_timeout_usec = 8000
		var last_yield_msec:int = Time.get_ticks_msec()
		while creation.ok and Time.get_ticks_msec() < deadline and not GameProgress.is_game_over and not EffectManager.runtime_guard_status().paused:
			authority.step(1.0 / 60.0)
			entry.steps += 1
			var now_msec:int = Time.get_ticks_msec()
			if entry.steps % 12 == 0 or now_msec - last_yield_msec >= 40:
				last_yield_msec = now_msec
				await tree.process_frame
				progress.emit(seconds, maxf(0.0, float(deadline - Time.get_ticks_msec()) / 1000.0))
		for fact in GameLog.query({"type":"effect"}, null):
			var name:String = str(fact.get("data", {}).get("effect_name", ""))
			if not name.is_empty() and not entry.effects.has(name): entry.effects.append(name)
			if not name.is_empty() and not report.effects.has(name): report.effects.append(name)
		entry.rounds = GameProgress.current_round
		entry.completed = GameProgress.is_game_over
		var completed_before:int = report.cases.filter(func(c): return bool(c.get("completed", false))).size()
		if not creation.ok:
			entry.completed = false
		elif EffectManager.runtime_guard_status().paused:
			entry.status = "guard_paused"
			entry.diagnostic = authority.guard_diagnostic()
			report.warnings.append("模拟规则达到协作预算，疑似异常；不能据此确定死循环：%s / %s / %s" % [entry.diagnostic.get("player_name", "未知玩家"), entry.diagnostic.get("card", "未知来源"), entry.diagnostic.get("effect", "未知效果")])
		elif entry.completed:
			entry.status = "completed"
		elif completed_before > 0:
			entry.status = "budget_reached_after_complete"
		elif entry.steps > 0:
			entry.status = "time_budget"
			report.warnings.append("已在 %.1f 秒预算内安全模拟 %d 回合 / %d 步（触发 %d 个效果，0 异常）；如需模拟到终局，可在高级设置延长试运行时间" % [seconds, entry.rounds, entry.steps, entry.effects.size()])
		else:
			entry.status = "time_budget"
			report.warnings.append("随机模拟时间已用尽，未能推进对局步骤")
		report.cases.append(entry)
		if not authority.close_archive(): report.errors.append("模拟局存档关闭失败：" + authority.error)
		GameStart.end_session()
		if not _remove_simulation_save(archive): report.warnings.append("模拟局临时存档未能删除：" + ProjectSettings.globalize_path(archive))
		await tree.process_frame
		if not creation.ok or entry.status == "guard_paused": break
	stream.stop_tracking()
	var completed_cases:int = 0
	var total_rounds:int = 0
	var total_steps:int = 0
	for c in report.cases:
		if bool(c.get("completed", false)): completed_cases += 1
		total_rounds += int(c.get("rounds", 0))
		total_steps += int(c.get("steps", 0))
	report.completed_cases = completed_cases
	report.total_rounds = total_rounds
	report.total_steps = total_steps
	report.elapsed_seconds = float(Time.get_ticks_msec() - started_msec) / 1000.0
	report.ok = report.errors.is_empty()
	return report
