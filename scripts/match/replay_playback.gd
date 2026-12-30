extends RefCounted

const Loader = preload("res://scripts/match/match_replay_loader.gd")
const Changes = preload("res://scripts/match/replay_change_apply.gd")

var error := ""
var position := 0
var length := 0
var _reader := MatchReplay.new()
var _cursor: Changes.Cursor
var _context: SessionContext
var _view := MatchViewBuilder.new()
var _archive_path := ""
var _seq := 0

func open(path:String) -> bool:
	close()
	error = ""
	if SessionGeneration.current_token().reason != &"no_session" or MatchReplay._maintenance_busy:
		error = "请先退出当前对局再回看录像"
		return false
	_reader.error = ""
	var fallback := LoadHelper.get_data_dir()
	var input := Loader.read_archive(_reader, path, Callable(), true)
	if input.is_empty(): return _fail(_reader.error)
	var parsed:Dictionary = input.parsed
	if parsed.truncated or not parsed.incomplete.is_empty(): return _fail("录像文件未写完")
	var records:Array = [parsed.header]
	records.append_array(_reader.change_records(parsed.records))
	var checkpoints:Dictionary = _reader.PendingPoint.archive_points(records)
	if not checkpoints.error.is_empty(): return _fail(checkpoints.error)
	var attempt := Loader.LoadAttempt.new()
	attempt.image_fallback_root = fallback
	var pf:Dictionary = input.preflight
	var initial:Dictionary = _reader.InitialLoad.load(pf.table, pf.engine, pf.data_version, attempt.begin.bind(_reader, parsed.header, input.directory, pf.resources))
	_context = attempt.context
	if not initial.get("ok", false): return _fail(str(initial.get("error", "无法装载录像初始局面")))
	var graph = _reader.InstallLifetime.publication_backing().get("result")
	if graph == null: return _fail("录像缺少初始对象表")
	var finish := func(born:Dictionary, groups:Dictionary) -> String:
		var why:String = _reader.BirthOrigins.finish(born, groups, _context, graph.context_groups)
		if why.is_empty(): graph.remember_restored_births(born)
		return why
	_cursor = Changes.prepare(records, graph.objects, graph.globals, true, finish)
	if not _cursor.error.is_empty(): return _fail(_cursor.error)
	length = _cursor.steps.size()
	if checkpoints.random.size() != length + 1: return _fail("录像步数与检查点不一致")
	_archive_path = path
	return true

func advance() -> bool:
	if _cursor == null: return false
	if not SessionGeneration.validate_original_context(_context).ok: return _fail("录像会话已结束")
	if not _cursor.advance():
		if not _cursor.error.is_empty(): return _fail("第 %d 步：%s" % [_cursor.failed_step, _cursor.error])
		return false
	position = _cursor.applied
	# 部署等相对回合查询与普通读档使用相同的日志上下文。
	GameLog.set_context(GameProgress.current_round, str(GameProgress.get_current_phase().get("name", "")))
	return true

## 跳转到任意合法步数：前进直接步进，后退复用只读装载从初始表重放至目标步。
func seek(target_step: int) -> bool:
	if _cursor == null or _archive_path.is_empty(): return false
	var clamped: int = clampi(target_step, 0, length)
	if clamped == position:
		return true
	if clamped < position:
		var path := _archive_path
		if not open(path):
			return false
	while position < clamped:
		if not advance():
			return false
	return true

## 当前局玩家列表（供只读战板视角切换使用，不交出任何规则对象）。
func player_entries() -> Array:
	if _cursor == null or not SessionGeneration.validate_original_context(_context).ok: return []
	var result: Array = []
	for pid in EffectManager.get_player_order_ids():
		var row: Dictionary = GameData.player_data_library.get(pid, {})
		var master = row.get("master")
		var master_name: String = str(master.get_shown_name()) if master != null and master.has_method("get_shown_name") else ""
		result.append({
			"id": int(pid),
			"name": str(row.get("player_name", "玩家 %d" % (int(pid) + 1))),
			"master_name": master_name,
		})
	return result

## 只读战板完整视图快照：observer=-1 为公开观战，>=0 为对应玩家视角；强制关闭战报确认阻塞。
func board_frame(observer: int = -1) -> Dictionary:
	if _cursor == null or not SessionGeneration.validate_original_context(_context).ok: return {}
	var frame: Dictionary = _view.build(observer)
	_seq += 1
	frame["seq"] = _seq
	var bc = frame.get("battle_broadcast")
	if bc is Dictionary:
		bc["pending"] = false
	return frame

## 回看不请求行动预览，也不向界面交出档内对象或未公开事件。
func public_frame() -> Dictionary:
	if _cursor == null or not SessionGeneration.validate_original_context(_context).ok: return {}
	var players:Array = []
	for pid in EffectManager.get_player_order_ids():
		var row:Dictionary = GameData.player_data_library.get(pid,{})
		players.append({"id":pid, "name":str(row.get("player_name","")), "magic":MatchViewBuilder.number(row.get("magic")), "score":MatchViewBuilder.number(row.get("score")), "hand_count":row.get("hand_cards",[]).size()})
	return {"round":GameProgress.current_round, "phase":_view.public_phase(str(GameProgress.get_current_phase().get("name",""))), "current_player":GameProgress.current_player_id, "game_over":GameProgress.is_game_over, "players":players, "log":_view.public_log()}

func close() -> void:
	_cursor = null
	if _context != null and SessionGeneration.validate_original_context(_context).ok: _reader.release()
	_context = null
	_archive_path = ""
	position = 0
	length = 0

func _fail(reason:String) -> bool:
	error = reason
	close()
	return false
