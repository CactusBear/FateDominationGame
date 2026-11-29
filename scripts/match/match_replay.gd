class_name MatchReplay
extends RefCounted

## 录制会话。读档装初始表并写回变化，不反序列化 Object/Callable，不接收远端存档。
const Journal = preload("res://scripts/match/match_journal.gd")
const SaveFile = preload("res://scripts/match/save_file.gd")
const SaveContent = preload("res://scripts/match/save_content.gd")
const Ids = preload("res://scripts/match/net_ids.gd")
const Driver = preload("res://scripts/match/match_driver.gd")
const Commands = preload("res://scripts/match/match_commands.gd")
const RuleRandom = preload("res://scripts/match/rule_random.gd")
const RandomCheckpoint = preload("res://scripts/match/replay_random_checkpoint.gd")
const PendingPoint = preload("res://scripts/match/replay_pending_point.gd")
const RuleState = preload("res://scripts/match/rule_state.gd")
const ChangeRecorder = preload("res://scripts/match/change_recorder.gd")
const UndoSlot = preload("res://scripts/match/replay_undo_slot.gd")
const UndoWiring = preload("res://scripts/match/replay_undo_wiring.gd")
const InitialCapture = preload("res://scripts/match/replay_initial_state.gd")
const InitialLoad = preload("res://scripts/match/replay_initial_load.gd")
const ObjectBinding = preload("res://scripts/match/replay_object_binding.gd")
const ChangePlan = preload("res://scripts/match/replay_change_plan.gd")
const ChangeApplier = preload("res://scripts/match/replay_change_applier.gd")
const ChangeApply = preload("res://scripts/match/replay_change_apply.gd")
const BirthOrigins = preload("res://scripts/match/replay_birth_origins.gd")
const InstallLifetime = preload("res://scripts/match/replay_install_lifetime.gd")
const Fold = preload("res://scripts/match/replay_change_fold.gd")
const Numbers = preload("res://scripts/match/replay_loaded_numbers.gd")
const FieldHandlers = preload("res://scripts/match/replay_field_handlers.gd")
const RootsSync = preload("res://scripts/match/replay_static_roots_sync.gd")
const Schema = preload("res://scripts/match/replay_state_schema.gd")
const HashOps = preload("res://scripts/match/match_replay_hash.gd")
const LoaderOps = preload("res://scripts/match/match_replay_loader.gd")
const CommandOps = preload("res://scripts/match/match_replay_commands.gd")
const COMMANDS: Array = ["submit_group", "request_manual_activation", "set_card_concealed", "deploy", "deploy_to_area", "move", "submit_option_choice", "submit_active_choice", "cancel_pending_choice", "submit_card_selection", "submit_player_selection", "submit_location_selection", "confirm_battle_broadcast", "end_current_player_action"]
# 单文件存档 format 7（D90.19-35、D90.19-70）：撤回步骤（kind=undo）入档、事实收回条目；format 6 及更早拒读。
# 原 format 6 说明：存档头、文件块（data/ 下的 json 全文与初始表）、逐条变化都在一个文件里。
# 5 及更早的目录式存档一律拒绝，不转换。
const AiPoint = preload("res://scripts/match/replay_ai_point.gd")
const LOG_FORMAT:int = 11 # 根步保存 AI 尝试记忆；初始表版本独立。
const INITIAL_FILE := "initial.var"
const DATA_PREFIX := "data/"
## 变化流的记录类别；其余类别都是附属记录（恢复身份、战报确认等，由写它的调用方定义），读档写回与续录另存都不经过它们（D90.19-47）。
const CHANGE_KINDS:Array = ["step_begin", "change", "step_end", "visibility_node"]
## 读档后要从重建结果同步进活表的静态根（D90.19-79）：名字取自 Schema.roots，调用方可改写。
var synced_roots:Array = ["restrictions", "attributes"]
## 规则 json 缓存根（D90.19-36）：按内容身份分目录；调用方可改写。何时删除由缓存登记决定（不在录制器里）。
var content_cache_root:String = "user://save_content"
## 缺图回落目录（D90.19-48）：空串＝录制开局或读档前生效的数据目录；调用方可显式指定。
var image_root:String = ""
var error: String = ""
var error_index: int = -1
## 最近一次 load_initial 的变化流写回结果（D81/D82）：{loaded, steps, applied, stopped_at, error}。
## loaded＝初始表是否装上；stopped_at＝0 表示完整还原，N>0 表示在第 N 个根步的第一个不一致处停止（已写回部分保留）。
var last_restore: Dictionary = {}
var truncated: bool = false
var driver = Driver.new()
var commands = Commands.new()
var ids = Ids.new()
var save = SaveFile.new()
var _entropy := RandomNumberGenerator.new()
var _last_hash: String = ""
var _recording: bool = false
var _source_data: String = ""
var _context: SessionContext = null
var initial:Dictionary = {}
var _recording_serial:int = 0
# 读档读到的文件块，只在续录另存时使用，续录完成或释放后清空。
var _loaded_files:Dictionary = {}
var _changes = ChangeRecorder.new()
## 撤回模块：与录制器同生同灭，出牌取消等通过 ReplayUndoSlot.active() 取用。
var _undo = null
## 容器补丁阈值（D77.3/D80）：交给变化记录器；0 = 不产生补丁。生产缺省 8（实测同局日志少约 12%），调用方可显式改写。
var patch_min_items:int = 8
var retained_copy_claim:Dictionary = {}
var _initial_capture = null
var _initial_error: String = ""
var _change_step:int = 0
var _change_known_objects:Array = []
# 主线程协作维护，不启动线程、不增加规则等待点。跨实例锁覆盖原有 frames await。
static var _maintenance_busy:bool = false
const MAINTENANCE_CHUNK_BYTES:int = 256 * 1024

func _confirm_audit() -> bool:
	if Journal.flush_audit(): return true
	if error.is_empty(): error = Journal.audit_error
	EffectManager.mark_guard_audit_failed(EffectManager.runtime_guard_effect())
	return false

func _checkpoint(maintenance:Callable) -> bool:
	if not Journal.audit_error.is_empty(): return _confirm_audit()
	if not error.is_empty(): return false
	if not maintenance.is_valid(): return true
	var random_entry:Dictionary = RuleRandom.snapshot()
	var entropy_seed:int = _entropy.seed
	var entropy_state:int = _entropy.state
	var revision:int = Journal.audit_revision
	var count:int = Journal.audit_records.size()
	var audit_error:String = Journal.audit_error
	var audit_namespace:String = Journal._audit_namespace
	var audit_identity:int = Journal._audit_identity
	# 回调必须同步，仅做网络/看门狗维护，不得执行规则、重置审计或 await。
	var accepted = maintenance.call()
	_entropy.seed = entropy_seed
	_entropy.state = entropy_state
	if not RandomCheckpoint.restore_rule(random_entry):
		error = "维护后无法还原规则随机流"
		return false
	var audit_changed:bool = Journal.audit_revision != revision or Journal.audit_records.size() != count or Journal.audit_error != audit_error
	audit_changed = audit_changed or Journal._audit_namespace != audit_namespace or Journal._audit_identity != audit_identity
	if audit_changed:
		error = "维护回调修改了事务审计，拒绝继续恢复"
	elif accepted is bool and not accepted:
		error = "维护回调取消了存档操作"
	return error.is_empty()

func _maintenance_callback(maintenance:Callable) -> Callable:
	return _checkpoint.bind(maintenance) if maintenance.is_valid() else Callable()

func begin(path: String, players: Array, match_seed: int, assignments: Dictionary = {}, order: Array = [], runtime_guard:Dictionary = {}, seat_kinds:Dictionary = {}, maintenance:Callable = Callable(), initial_random:Dictionary = {}) -> bool:
	if _maintenance_busy or not _confirm_audit(): return false
	_maintenance_busy = true
	var serial:int = _recording_serial
	_begin_stage("begin_enter")
	# GAME_START 的续行可能晚于 begin 返回；只在本次开局内调用外部维护。
	var startup_maintenance: Array[Callable] = [maintenance]
	var checkpoint := Callable()
	if maintenance.is_valid():
		checkpoint = func() -> bool: return _checkpoint(startup_maintenance[0])
	var accepted:bool = _begin(path, players, match_seed, assignments, order, runtime_guard, seat_kinds, checkpoint, initial_random)
	startup_maintenance[0] = Callable()
	if not _confirm_audit(): accepted = false
	if not accepted and _recording_serial != serial: _close_unchecked()
	_begin_stage("begin_ok" if accepted else "begin_failed")
	_maintenance_busy = false
	return accepted

# 与读档共用跨实例锁、随机流/审计检查；维护回调不得 await 或运行规则。
# 开局先把当前数据收进内存并装进缓存（规则从缓存加载），拍下初始表的同一同步点写存档头、json 全文与初始表。
func _begin(path: String, players: Array, match_seed: int, assignments: Dictionary, order: Array, runtime_guard:Dictionary, seat_kinds:Dictionary, maintenance:Callable, initial_random:Dictionary) -> bool:
	error = ""
	if not initial_random.is_empty() and not RuleRandom._valid_record(initial_random):
		error = "选人后的随机流无效"
		return false
	if not runtime_guard.is_empty() and not preload("res://scripts/match/rule_budget.gd").new().configure(runtime_guard):
		error = "存档保护配置无效"
		return false
	if path.is_empty() or FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		error = "存档已存在，不覆盖"
		return false
	if not _close_confirmed(): return false
	_source_data = LoadHelper.get_data_dir()
	_begin_stage("collect_enter")
	# D90.19-24：任何一个数据文件读不了就不开局，并点名该文件。
	var collected:Dictionary = SaveContent.collect(_source_data, maintenance)
	if not collected.ok:
		if error.is_empty(): error = "开局数据无法存进存档，未开局: " + str(collected.error)
		return false
	_begin_stage("collect_exit")
	if not _tick(maintenance): return false
	_begin_stage("cache_enter")
	var installed:Dictionary = SaveContent.install(collected.jsons, content_cache_root, maintenance)
	if not installed.ok:
		if error.is_empty(): error = "开局数据无法装进缓存，未开局: " + str(installed.error)
		return false
	_begin_stage("cache_exit")
	var archive:String = str(installed.dir)
	_begin_stage("engine_hash_enter")
	var engine:String = _engine_hash(maintenance)
	if not error.is_empty() or engine.is_empty():
		if error.is_empty(): error = "规则指纹为空，拒绝录制"
		return false
	_begin_stage("engine_hash_exit")
	var data:Dictionary = collected.manifest
	if not _tick(maintenance): return false
	var header := {"format": LOG_FORMAT, "engine": engine, "data": data, "players": players, "assignments": assignments, "order": order, "seed": match_seed, "local_id": GameData.player_id, "default_master": GameData.default_master, "default_servant": GameData.default_servant,
		"match_id": Journal._digest(var_to_bytes([path, match_seed, engine])).hex_encode()}
	header["runtime_guard"] = runtime_guard.duplicate(true)
	if not seat_kinds.is_empty(): header["seat_kinds"] = seat_kinds.duplicate(true)
	_begin_stage("rules_enter")
	# 录制开局在开局边界拍一张初始表：记录器的类型/字段/操作/值号与对象号全部取自它（D52.1）。
	_initial_capture = InitialCapture.new(InitialCapture.recording_header(engine, Journal._digest(var_to_bytes(data)).hex_encode(), str(header.match_id)))
	_initial_error = ""
	# 捕获成功的同一个同步点写存档、装记录器，然后才允许派发 GAME_START。
	_initial_capture.on_captured = Callable(self, "_on_initial_captured").bind(path, header, collected.jsons)
	LoadHelper.image_fallback_root = image_root if not image_root.is_empty() else _source_data
	if not _start(header, archive, _initial_capture, maintenance, initial_random):
		_close_unchecked()
		return false
	_begin_stage("rules_exit")
	if not _tick(maintenance): return false
	# 捕获失败不会触发 on_captured；把捕获器自己的具名错误带到录制入口，避免只报“文件缺失”。
	if _initial_error.is_empty() and not _initial_capture.error.is_empty():
		_initial_error = _initial_capture.error
	if not _initial_error.is_empty():
		error = _initial_error
		_close_unchecked()
		return false
	if not save.is_open() or not _recording:
		error = "录制开局未完成存档落盘"
		_close_unchecked()
		return false
	initial = header.duplicate(true)
	return true

## 在独立预检进程中检查已冻结的同一初始表；不读模拟已推进的局面。
func inspect_initial_creation() -> Dictionary:
	if _initial_capture == null or not _recording:
		return {"ok":false,"error":"模拟局尚未录制初始表"}
	var snapshot:Dictionary = _initial_capture.result()
	if not snapshot.ok: return {"ok":false,"error":snapshot.error}
	var table:Dictionary = snapshot.table
	return InitialLoad.inspect_creation(table, table.header.rules_version, table.header.data_version)

## 捕获成功后、GAME_START 派发前：存档头、json 全文、初始表一次写进存档，记录器从这一点开始逐条写。
func _on_initial_captured(captured: Dictionary, path: String, header: Dictionary, jsons: Dictionary) -> bool:
	if not bool(captured.get("ok", false)):
		_initial_error = "录制开局拍初始表失败: " + str(captured.get("error", ""))
		return false
	var table: Dictionary = captured.get("table", {})
	var checked: Dictionary = InitialCapture.validate(table)
	if not checked.ok:
		_initial_error = "初始表校验失败: " + str(checked.get("error", "")) + " @ " + str(checked.get("path", "$"))
		return false
	var bytes: PackedByteArray = var_to_bytes(table)
	header["format"] = LOG_FORMAT
	header[AiPoint.KEY] = AiPoint.capture(_initial_capture.number_for)
	if header[AiPoint.KEY].is_empty():
		_initial_error = "开局 AI 尝试记忆无法编码"
		return false
	header[RandomCheckpoint.KEY] = RandomCheckpoint.capture(_entropy)
	header["dictionaries"] = table.dictionaries
	header["allocation"] = table.allocation
	header["initial"] = {"file": INITIAL_FILE, "sha256": SaveFile.digest_hex(bytes), "format": InitialCapture.FORMAT}
	if not save.create(path, header):
		_initial_error = save.error
		return false
	var names:Array = jsons.keys()
	names.sort()
	for name in names:
		if not save.append_file(DATA_PREFIX + str(name), jsons[name]):
			_initial_error = save.error
			return false
	if not save.append_file(INITIAL_FILE, bytes):
		_initial_error = save.error
		return false
	_changes = ChangeRecorder.new()
	_changes.patch_min_items = patch_min_items
	_changes.start(table.dictionaries, table.allocation, _initial_capture, Callable(self, "_write_change_record"))
	if not _changes.error.is_empty():
		_initial_error = _changes.error
		return false
	# 开局已编号的容器都要有「上次内容」基线，否则窗口内第一次改它会被撤回当成首次上报而退不回；
	# 事实日志根有自己的 record_fact 通道，由此处显式排除（与续录路径同一入口）。
	if not _seed_open_baselines():
		_initial_error = _changes.error
		return false
	_change_known_objects.clear()
	for object_id in range(1, int(table.allocation.next_id)):
		_change_known_objects.append(int(object_id))
	_recording = true
	ChangeRecorder.install(_changes)
	_undo = UndoWiring.build(_context)
	UndoSlot.install(_undo)
	EffectManager.seed_execution_scene()
	GameLog.add_record_hook(_on_fact_recorded)
	return true

func _seed_open_baselines() -> bool:
	var containers: Array = []
	var live: Dictionary = _initial_capture.live_bindings()
	for id in live:
		var value = live[id]
		if value is Array or value is Dictionary:
			containers.append(value)
	return _changes.seed_container_baselines(containers, [GameLog._journal.entries])

## 记录器每条记录都走这里：append 内部逐帧 flush，失败停录、不回滚已执行规则。
func _write_change_record(record: Dictionary) -> bool:
	if record.kind == "step_end" and _changes.is_open_root(record.step):
		record[RandomCheckpoint.KEY] = RandomCheckpoint.capture(_entropy)
		var pending:Dictionary = PendingPoint.encode(EffectManager.archive_pending_description(), _changes._known_id)
		if pending.is_empty():
			error = "待答事务无法编码为已有的存档对象号"
			return false
		record[PendingPoint.KEY] = pending
		record[AiPoint.KEY] = AiPoint.capture(_changes._known_id)
		if record[AiPoint.KEY].is_empty():
			error = "根步 AI 尝试记忆无法编码"
			return false
	if not save.append(record):
		if error.is_empty():
			error = save.error
		return false
	return true

## 每条变化已由 writer 立即 append；这里只释放已写的内存根步，写失败时保留供诊断。
func _release_written_steps() -> void:
	if not _recording or _changes == null or not _changes.error.is_empty():
		return
	# take_steps 自带系统步收尾；不再先 steps() 复制一份再丢弃。
	_changes.take_steps()

func _prepare_session(header: Dictionary, archive: String):
	LoadHelper.session_data_dir = archive
	GameStart.end_session()
	GameData.player_id = int(header.local_id)
	GameData.default_master = str(header.default_master)
	GameData.default_servant = str(header.default_servant)
	DummyBot.clear_attempts()
	driver = Driver.new()
	if header.has("seat_kinds"):
		driver.seats.default_kind = driver.seats.VACANT
		for pid in header.seat_kinds: driver.seats.set_kind(pid, header.seat_kinds[pid])
	ids = Ids.new()
	ids.data_root = archive
	var assignments: Dictionary = {}
	for id in header.assignments:
		var declared: Dictionary = header.assignments[id]
		var master = _template(GameData.loaded_masters, str(declared.get("master", "")))
		var servant = _template(GameData.loaded_servants, str(declared.get("servant", "")))
		if master == null or servant == null:
			error = "存档阵容模板不存在"
			return null
		assignments[id] = {"master": master, "servant": servant}
	_entropy.seed = int(header.seed)
	RuleRandom.start_seed(int(header.seed))
	return assignments

func _start(header: Dictionary, archive: String, initial_state_capture, maintenance:Callable, initial_random:Dictionary) -> bool:
	var assignments = _prepare_session(header, archive)
	if assignments == null: return false
	if not initial_random.is_empty() and not RuleRandom.restore(initial_random):
		error = "无法恢复选人后的随机流"
		return false
	var start_guard: Dictionary = header.get("runtime_guard", {}) if initial_state_capture != null else {}
	if not GameStart.game_start(header.players, assignments, header.order, start_guard, initial_state_capture, maintenance):
		error = "存档开局参数无效"
		return false
	return _bind_driver(Driver.capture_runtime_context())

func _bind_driver(context:SessionContext) -> bool:
	_context = context
	if not SessionGeneration.validate_context(_context).get("ok", false):
		error = "存档开局未建立可验证的规则来源"
		GameStart.end_session()
		return false
	UndoWiring.attach_context(_undo, _context)
	driver = Driver.new(driver.seats, _context)
	return true

## 变化账本的单对象根域：录制登记与恢复绑定共用这一份表，避免两边不一致。
static func _change_roots() -> Array:
	return [["GameProgress", GameProgress], ["GameData", GameData], ["EffectManager", EffectManager], ["TimePointChecker", TimePointChecker]]

## 变化账本的数组图根域：按路径登记全图，录制与绑定共用。
static func _change_graphs() -> Array:
	return [["GameData.objects", GameData.objects], ["GameData.effects", GameData.effects], ["MapData.areas", MapData.areas],
		["GameData.player_data_library", GameData.player_data_library]]

static func _change_root_map() -> Dictionary:
	var roots:Dictionary = {}
	for graph in _change_graphs():
		roots[graph[0]] = graph[1]
	for root in _change_roots():
		roots[root[0]] = root[1]
	return roots

func _on_fact_recorded(fact: Dictionary) -> void:
	if _changes == null or not _changes.enabled or fact.is_empty():
		return
	if not _changes.record_fact(fact):
		error = _changes.error

func perform(kind: String, args: Array = []):
	return CommandOps.perform(self, kind, args)

func perform_async(kind:String, args:Array, tree:SceneTree):
	return await CommandOps.perform_async(self, kind, args, tree)

func _begin_perform(kind:String, args:Array) -> bool:
	return CommandOps.begin_perform(self, kind, args)

func _finish_perform(serial:int) -> void:
	CommandOps.finish_perform(self, serial)

func _execute_async(kind:String, args:Array, tree:SceneTree):
	return await CommandOps.execute_async(self, kind, args, tree)

## 只保留变化流记录，按原顺序；附属记录（类别不在 CHANGE_KINDS 里）全部略过。只读，不改入参。
static func change_records(records:Array) -> Array:
	var out:Array = []
	for record in records:
		if record is Dictionary and str(record.get("kind", "")) in CHANGE_KINDS: out.append(record)
	return out

## 追加一条附属记录：类别由调用方给，不能冒充变化流或存档头；不影响规则状态与录制步。
func append_side_record(record:Dictionary) -> bool:
	if not _recording or not error.is_empty(): return false
	var kind = record.get("kind")
	if not kind is String or kind.is_empty() or kind in CHANGE_KINDS:
		error = "附属记录类别无效: " + str(kind)
		return false
	if not save.append(record):
		error = save.error
		return false
	return true

## 亮出节点是已发布视图的元记录，不改变规则状态或状态哈希。
func record_visibility_node(observer: int, view_seq: int, objects: Array) -> bool:
	if not _recording:
		return true
	if observer < -1 or view_seq < 0:
		error = "亮出节点身份无效"
		return false
	var object_ids: Array = []
	for object_id in objects:
		if not object_id is int or int(object_id) <= 0:
			error = "亮出节点含无效投影对象编号"
			return false
		if not object_ids.has(int(object_id)):
			object_ids.append(int(object_id))
	object_ids.sort()
	if not save.append({"kind":"visibility_node", "observer":observer, "view_seq":view_seq, "objects":object_ids}):
		error = save.error
		return false
	return true

func pulse() -> void:
	await CommandOps.pulse(self)

func _preflight(header: Dictionary, files: Dictionary, maintenance: Callable) -> Dictionary:
	return LoaderOps.preflight(self, header, files, maintenance)

func _format_refusal(header: Dictionary) -> String:
	return LoaderOps.format_refusal(self, header)

func load_initial(path: String, maintenance: Callable = Callable()) -> bool:
	return LoaderOps.load_initial(self, path, maintenance)

func _load_initial(path: String, maintenance: Callable) -> bool:
	return LoaderOps._load_initial(self, path, maintenance, false)

func _sync_static_roots(bindings:Dictionary) -> Dictionary:
	return LoaderOps.sync_static_roots(self, bindings)

func _install_and_apply(records:Array, header:Dictionary, preflight:Dictionary, archive:String) -> Dictionary:
	return LoaderOps.install_and_apply(self, records, header, preflight, archive)

## 只有权威传入声明；直接读档/续录不推测宿主的播报能力。
func load_initial_and_resume(path: String, target: String, maintenance: Callable = Callable(), crash_recovery := false, guard_broadcast_confirmation: Variant = null) -> bool:
	return LoaderOps.load_initial_and_resume(self, path, target, maintenance, crash_recovery, guard_broadcast_confirmation)

func _resume_after_load(target: String, maintenance: Callable) -> bool:
	return preload("res://scripts/match/match_replay_resume.gd").resume_after_load(self, target, maintenance)

func initial_allocation_next_id(restore: Dictionary) -> int:
	return HashOps.initial_allocation_next_id(restore)

func _save_truncated(target: String, records: Array, maintenance: Callable) -> bool:
	return preload("res://scripts/match/match_replay_resume.gd").save_truncated(self, target, records, maintenance)

func _open_resumed(target: String, numbers, dictionaries: Dictionary, maintenance: Callable, prefix_change_entries: int) -> bool:
	return preload("res://scripts/match/match_replay_resume.gd").open_resumed(self, target, numbers, dictionaries, maintenance, prefix_change_entries)

# 只在表校验与私有重建通过后调用：关旧局、按文件头建新局；新局凭据交给来源恢复与统一安装。
func _begin_loaded_session(header: Dictionary, archive: String) -> Variant:
	_close_unchecked()
	if not Journal.reset_audit_memory(): return null
	var assignments = _prepare_session(header, archive)
	if assignments == null: return null
	var context:SessionContext = GameStart.begin_restore_session(header.players, assignments, header.order)
	if context == null:
		error = "存档未能建立恢复会话"
		return null
	if not _bind_driver(context): return null
	return _context

func close() -> bool:
	if _maintenance_busy: return false
	return _close_confirmed()

func _close_confirmed() -> bool:
	# 故障仍释放句柄/租约，但绝不将清理完成作为提交成功。
	var confirmed:bool = _confirm_audit()
	if _recording:
		# 未闭合的动作/帧步不补写 step_end：保留最后已落盘前缀，不虚构完整结尾。
		if _change_step > 0:
			if error.is_empty(): error = "变化步骤未闭合，拒绝声明完整结束"
			confirmed = false
		else:
			EffectManager.report_execution_scene()
			_changes.steps()
			if not _changes.error.is_empty() and error.is_empty(): error = _changes.error
			if not save.flush():
				if error.is_empty(): error = save.error
				confirmed = false
			if error.is_empty() and _changes.error.is_empty():
				_changes.take_steps()
			else:
				confirmed = false
	_close_unchecked()
	return confirmed and error.is_empty()

func _close_unchecked() -> void:
	_recording_serial += 1
	GameLog.remove_record_hook(_on_fact_recorded)
	ChangeRecorder.uninstall(_changes)
	UndoSlot.uninstall(_undo)
	_undo = null
	_changes.stop()
	_change_step = 0
	save.close()
	_recording = false
	_context = null

func release() -> void:
	if _maintenance_busy: return
	close()
	_loaded_files.clear()
	initial.clear()
	LoadHelper.session_data_dir = ""
	LoadHelper.image_fallback_root = ""
	GameStart.end_session()

func _allowed(kind: String) -> bool:
	return CommandOps.allowed(self, kind)

static func _subject_source(args: Array, source: SessionContext) -> SessionContext:
	return CommandOps.subject_source(args, source)

func _execute(kind: String, args: Array, source_context: SessionContext = null):
	return CommandOps.execute(self, kind, args, source_context)

func _valid_args(kind: String, args: Array) -> bool:
	return CommandOps.valid_args(self, kind, args)

## save 判据：每条变化已由 writer 逐条落盘，缺的只是未结束系统步的 step_end 标记，
## 这里先收尾再把「仍有未结束的根步」当作尚未记入存档的状态。不拍整局快照：一次 state_hash 约 0.5-1s。
func save_ready() -> bool:
	if _changes != null and _changes.enabled and _changes._writer.is_valid():
		_release_written_steps()
		return _changes.error.is_empty() and _changes._open.is_empty() and _changes._stack.is_empty() and _changes._steps.is_empty()
	return state_hash() == _last_hash

## save 成功后登记本次存档摘要：回执与基线比较共用这一份，保存侧不直写私有字段。
func mark_saved(value: String) -> void:
	_last_hash = value

func state_hash() -> String:
	var snapshot: Dictionary = RuleState.capture(ids)
	if not ids.error.is_empty():
		error = ids.error
	return Journal._digest(var_to_bytes(snapshot)).hex_encode()

func _valid_header(header: Dictionary) -> bool:
	return HashOps.valid_header(self, header)

func _template(pool: Array, name: String):
	return HashOps.template(pool, name)

func _tick(maintenance:Callable) -> bool:
	if not Journal.audit_error.is_empty(): return _confirm_audit()
	if not error.is_empty(): return false
	if maintenance.is_valid() and maintenance.call() == false:
		if error.is_empty(): error = "维护回调取消了存档操作"
		return false
	return error.is_empty()

func _file_hash(path:String, maintenance:Callable = Callable()) -> String:
	return HashOps.file_hash(self, path, maintenance)

func _engine_script_files(root:String, maintenance:Callable = Callable()) -> Array:
	return HashOps.engine_script_files(self, root, maintenance)

func _engine_script_payload(path:String, maintenance:Callable = Callable()) -> Dictionary:
	return HashOps.engine_script_payload(self, path, maintenance)

func _engine_hash(maintenance:Callable = Callable()) -> String:
	return HashOps.engine_hash(self, maintenance)

# 默认关闭；不输出路径、玩家、房间、密钥或数据内容，不改变规则指纹算法。
func _begin_stage(stage:String) -> void:
	if OS.get_environment("FD_RECOVERY_DIAGNOSTICS") == "1":
		print("RECORDING_BEGIN_STAGE ", stage, " ", Time.get_ticks_msec())
