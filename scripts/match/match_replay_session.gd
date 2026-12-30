extends RefCounted

## 录制会话的建立与恢复：从存档头还原会话数据、驱动与规则来源；只做编排，不改录制行为。
const Driver = preload("res://scripts/match/match_driver.gd")
const Ids = preload("res://scripts/match/net_ids.gd")
const UndoWiring = preload("res://scripts/match/replay_undo_wiring.gd")
const HashOps = preload("res://scripts/match/match_replay_hash.gd")
const RuleRandom = preload("res://scripts/match/rule_random.gd")


static func prepare(r, header: Dictionary, archive: String):
	LoadHelper.session_data_dir = archive
	GameStart.end_session()
	GameData.player_id = int(header.local_id)
	GameData.default_master = str(header.default_master)
	GameData.default_servant = str(header.default_servant)
	DummyBot.clear_attempts()
	r.driver = Driver.new()
	if header.has("seat_kinds"):
		r.driver.seats.default_kind = r.driver.seats.VACANT
		for pid in header.seat_kinds: r.driver.seats.set_kind(pid, header.seat_kinds[pid])
	r.ids = Ids.new()
	r.ids.data_root = archive
	var assignments: Dictionary = {}
	for id in header.assignments:
		var declared: Dictionary = header.assignments[id]
		var master = HashOps.template(GameData.loaded_masters, str(declared.get("master", "")))
		var servant = HashOps.template(GameData.loaded_servants, str(declared.get("servant", "")))
		if master == null or servant == null:
			r.error = "存档阵容模板不存在"
			return null
		assignments[id] = {"master": master, "servant": servant}
	r._entropy.seed = int(header.seed)
	RuleRandom.start_seed(int(header.seed))
	return assignments


static func start(r, built: Dictionary, archive: String, initial_state_capture, maintenance:Callable, initial_random:Dictionary) -> bool:
	var header: Dictionary = built.value
	var assignments = prepare(r, header, archive)
	if assignments == null: return false
	if not initial_random.is_empty() and not RuleRandom.restore(initial_random):
		r.error = "无法恢复选人后的随机流"
		return false
	var start_guard: Dictionary = header.get("runtime_guard", {}) if initial_state_capture != null else {}
	if not GameStart.game_start(header.players, assignments, header.order, start_guard, initial_state_capture, maintenance, {}, header.match_choice.mode, built.definition):
		r.error = "存档开局参数无效"
		return false
	return bind_driver(r, Driver.capture_runtime_context())


static func bind_driver(r, context:SessionContext) -> bool:
	r._context = context
	if not SessionGeneration.validate_context(r._context).get("ok", false):
		r.error = "存档开局未建立可验证的规则来源"
		GameStart.end_session()
		return false
	UndoWiring.attach_context(r._undo, r._context)
	r.driver = Driver.new(r.driver.seats, r._context)
	return true
