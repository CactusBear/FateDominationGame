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
	var initial:Dictionary = _reader.InitialLoad.load(pf.table, pf.engine, pf.data_version, attempt.begin.bind(_reader, parsed.header, input.directory))
	_context = attempt.context
	if not initial.get("ok", false): return _fail(str(initial.get("error", "无法装载录像初始局面")))
	var graph = _reader.InstallLifetime.publication_backing().get("result")
	if graph == null: return _fail("录像缺少初始对象表")
	var finish := func(born:Dictionary) -> String:
		var why:String = _reader.BirthOrigins.finish(born, _context)
		if why.is_empty(): graph.remember_restored_births(born)
		return why
	_cursor = Changes.prepare(records, graph.objects, graph.globals, true, finish)
	if not _cursor.error.is_empty(): return _fail(_cursor.error)
	length = _cursor.steps.size()
	if checkpoints.random.size() != length + 1: return _fail("录像步数与检查点不一致")
	return true

func advance() -> bool:
	if _cursor == null: return false
	if not SessionGeneration.validate_original_context(_context).ok: return _fail("录像会话已结束")
	if not _cursor.advance():
		if not _cursor.error.is_empty(): return _fail("第 %d 步：%s" % [_cursor.failed_step, _cursor.error])
		return false
	position = _cursor.applied
	return true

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
	position = 0
	length = 0

func _fail(reason:String) -> bool:
	error = reason
	close()
	return false
