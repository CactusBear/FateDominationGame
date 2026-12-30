extends RefCounted

const GUARD_BROADCAST_MISMATCH := "保护停点的播报能力声明与原局不一致"

const GuardPoint = preload("res://scripts/match/replay_guard_list_point.gd")
const ArchiveTail = preload("res://scripts/match/replay_archive_tail.gd")


static func preflight(r, header: Dictionary, files: Dictionary, maintenance: Callable) -> Dictionary:
	if not header.get("dictionaries") is Dictionary:
		return {"ok": false, "error": "存档缺少变化记录编号字典 dictionaries（拒绝读取）"}
	if not header.get("allocation") is Dictionary:
		return {"ok": false, "error": "存档缺少对象编号分配 allocation（拒绝读取）"}
	var initial_name: String = str(header.get("initial", {}).get("file", ""))
	if not files.has(initial_name):
		return {"ok": false, "error": "存档缺少初始表文件: " + initial_name}
	var bytes: PackedByteArray = files[initial_name]
	if bytes.is_empty():
		return {"ok": false, "error": "存档初始表为空: " + initial_name}
	var sha: String = r.SaveFile.digest_hex(bytes)
	var declared: String = str(header.get("initial", {}).get("sha256", ""))
	if sha != declared:
		return {"ok": false, "error": "存档初始表摘要不符：文件 %s，存档头记 %s" % [sha, declared]}
	var table = bytes_to_var(bytes)
	if not table is Dictionary or not table.get("header") is Dictionary:
		return {"ok": false, "error": "存档初始表内容不是表或缺少版本说明: " + initial_name}
	var read_format: String = str(table.header.get("format", ""))
	if read_format != r.InitialCapture.FORMAT:
		return {"ok": false, "error": "存档初始表版本不符：读到 %s，需要 %s" % [read_format, r.InitialCapture.FORMAT]}
	var manifest: Dictionary = header.get("data", {})
	var jsons: Dictionary = {}
	var names: Array = files.keys()
	names.sort()
	for name in names:
		if name == initial_name: continue
		if not str(name).begins_with(r.DATA_PREFIX):
			return {"ok": false, "error": "存档内含未知文件: " + str(name)}
		var relative: String = str(name).substr(r.DATA_PREFIX.length())
		if not r.SaveContent.is_json(relative) or not manifest.has(relative):
			return {"ok": false, "error": "存档内含未登记的数据文件: " + relative}
		jsons[relative] = files[name]
	for relative in manifest:
		if not r.SaveContent.is_json(str(relative)): continue
		if not jsons.has(relative):
			return {"ok": false, "error": "存档缺少规则数据文件: " + str(relative)}
		if r.SaveFile.digest_hex(jsons[relative]) != str(manifest[relative]):
			return {"ok": false, "error": "存档规则数据被修改: " + str(relative)}
	var engine: String = r._engine_hash(maintenance)
	if not r.error.is_empty():
		return {"ok": false, "error": "存档规则指纹计算失败: " + r.error}
	if str(header.get("engine", "")) != engine:
		return {"ok": false, "error": "存档规则指纹与本机不一致（存档由另一版程序录制）"}
	var selected := preload("res://scripts/match/match_archive_header.gd").resolve(header, jsons)
	if not selected.ok: return selected
	return {"ok": true, "error": "", "table": table, "engine": engine, "data_version": r.Journal._digest(var_to_bytes(manifest)).hex_encode(), "jsons": jsons, "match_choice":selected.value,
		"map_images":preload("res://scripts/system/map_images.gd").references(selected.get("definition", {}).get("map", {})),
		"resources":selected.get("definition", {}).get("resources")}


static func format_refusal(r, header: Dictionary) -> String:
	var format = header.get("format")
	if not format is int:
		return "存档头缺少格式号（拒绝读取）"
	if int(format) < r.LOG_FORMAT:
		return "旧版本存档不再支持（存档格式 %d，本程序需要 %d）" % [int(format), r.LOG_FORMAT]
	if int(format) > r.LOG_FORMAT:
		return "存档由更新版本的程序录制（存档格式 %d，本程序支持 %d）" % [int(format), r.LOG_FORMAT]
	var initial = header.get("initial")
	if initial is Dictionary and initial.has("format") and str(initial.get("format")) != r.InitialCapture.FORMAT:
		return "变化恢复初始表版本过旧：存档头读到 %s，需要 %s（旧版本存档拒绝读取，不转换）" % [str(initial.get("format")), r.InitialCapture.FORMAT]
	return ""


# 只存在于一次读档调用的栈上。回退重装时以最后一次真正建立的会话为准。
class LoadAttempt:
	var context:SessionContext
	var image_fallback_root:String

	func begin(r, header:Dictionary, archive:String, resources:RefCounted) -> Variant:
		var opened:SessionContext = r._begin_loaded_session(header, archive, resources)
		if opened != null:
			context = opened
			LoadHelper.image_fallback_root = image_fallback_root
			r.last_restore = {}
		return opened

	func discard_current(r) -> void:
		if context == null or not SessionGeneration.validate_original_context(context).ok: return
		# 打开续档的失败分支可能已关闭自己的记录器，不能靠 r._context 非空识别归属。
		if r._context != null and not is_same(r._context, context): return
		var error:String = r.error
		var error_index:int = r.error_index
		var report:Dictionary = {"loaded":false}
		for key in ["steps", "applied", "stopped_at", "error", "resume_error"]:
			if r.last_restore.has(key): report[key] = r.last_restore[key]
		DummyBot.clear_attempts()
		r._close_unchecked()
		r.last_restore = report
		r.initial = {}
		r._loaded_files = {}
		r.truncated = false
		LoadHelper.session_data_dir = ""
		LoadHelper.image_fallback_root = ""
		GameStart.end_session()
		r.error = error
		r.error_index = error_index

static func load_initial(r, path: String, maintenance: Callable = Callable(), crash_recovery := false) -> bool:
	return _run_load(r, path, maintenance, crash_recovery, false, "")

static func _run_load(r, path:String, maintenance:Callable, crash_recovery:bool, resume:bool, target:String, guard_broadcast_confirmation:Variant = null) -> bool:
	if r._maintenance_busy or not r._confirm_audit(): return false
	r._maintenance_busy = true
	var callback:Callable = r._maintenance_callback(maintenance)
	var attempt := LoadAttempt.new()
	var loaded:bool = _load_initial_owned(r, path, callback, crash_recovery, attempt, resume)
	if not r._confirm_audit(): loaded = false
	if loaded and resume:
		# 附属记录已按实际应用的完整根步选定，续档与守卫接管尚未开始。
		if not SessionGeneration.validate_context(r.driver.source_context).ok:
			r.error = "恢复未建立可验证的规则来源"
			loaded = false
		elif r.last_restore.has("guard_point") and GameProgress.battle_broadcast_requires_confirm \
				and guard_broadcast_confirmation is bool and not guard_broadcast_confirmation:
			r.error = GUARD_BROADCAST_MISMATCH
			loaded = false
	if loaded: GameProgress.renew_battle_broadcast_batch()
	if loaded and resume:
		loaded = r._confirm_audit() and preload("res://scripts/match/match_replay_resume.gd").resume_after_load(r, target, callback)
		if not r._confirm_audit(): loaded = false
	if not loaded: attempt.discard_current(r)
	r._maintenance_busy = false
	return loaded


static func _load_initial(r, path: String, maintenance: Callable, crash_recovery: bool) -> bool:
	var attempt := LoadAttempt.new()
	var loaded:bool = _load_initial_owned(r, path, maintenance, crash_recovery, attempt, false)
	if not loaded: attempt.discard_current(r)
	return loaded


static func read_archive(r, path:String, maintenance:Callable, for_playback:bool = false) -> Dictionary:
	var parsed:Dictionary = r.SaveFile.read(path, maintenance)
	if not parsed.ok:
		r.error = str(parsed.error)
		r.error_index = int(parsed.error_index)
		return {}
	var header:Dictionary = parsed.header
	if header.has(preload("res://scripts/match/finished_replay.gd").MARKER) and not for_playback:
		r.error = "这是已结束对局的录像，请从主菜单选择回看"
		return {}
	r.error = format_refusal(r, header)
	if not r.error.is_empty(): return {}
	if not r._valid_header(header):
		r.error = "初始表装载存档头无效"
		return {}
	var pf:Dictionary = preflight(r, header, parsed.files, maintenance)
	if not bool(pf.get("ok", false)):
		r.error = str(pf.get("error", ""))
		return {}
	var installed:Dictionary = r.SaveContent.install(pf.jsons, r.content_cache_root, maintenance)
	if not installed.ok:
		if r.error.is_empty(): r.error = "存档规则数据无法装进缓存: " + str(installed.error)
		return {}
	# 旧档仅在预检能唯一确定身份时补入内存，源档始终只读。
	if not header.has("match_choice"): header["match_choice"] = pf.match_choice
	return {"parsed":parsed, "preflight":pf, "directory":str(installed.dir)}

static func _load_initial_owned(r, path: String, maintenance: Callable, crash_recovery: bool, attempt:LoadAttempt, resume:bool) -> bool:
	r.error = ""
	r.error_index = -1
	attempt.image_fallback_root = r.image_root if not r.image_root.is_empty() else LoadHelper.get_data_dir()
	var input := read_archive(r, path, maintenance)
	if input.is_empty(): return false
	var parsed:Dictionary = input.parsed
	var header:Dictionary = parsed.header
	var pf:Dictionary = input.preflight
	var archive:String = input.directory
	var records:Array = [header]
	records.append_array(r.change_records(parsed.records))
	# 先验全流的检查点位置；即使尾步将被丢弃，也不能借它掩盖错位的随机/待答记录。
	var checkpoints:Dictionary = r.PendingPoint.archive_points(records)
	if not checkpoints.error.is_empty():
		r.error = checkpoints.error
		return false
	var trimmed := false
	if crash_recovery:
		if not parsed.incomplete.is_empty():
			r.error = "崩溃档含未写完的内嵌文件"
			return false
		var inspected:Dictionary = r.Fold.fold(records)
		if not inspected.ok:
			if not inspected.has("complete_prefix"):
				r.error = inspected.error
				return false
			records = records.slice(0, inspected.complete_prefix)
			trimmed = true
	var first:Dictionary = install_and_apply(r, records, header, pf, archive, attempt)
	if not bool(first.get("ok", false)):
		if r.error.is_empty(): r.error = str(first.get("error", ""))
		return false
	var applied:Dictionary = first.applied
	var stopped_at:int = int(applied.get("step_index", 0))
	var complete_steps:int = int(applied.get("applied", 0))
	var stop_error:String = str(applied.get("error", ""))
	if (stopped_at == 0 and (not stop_error.is_empty() or complete_steps + 1 != checkpoints.random.size())) or complete_steps >= checkpoints.random.size():
		r.error = stop_error if not stop_error.is_empty() else "完整根步与随机检查点不一致"
		return false
	var keep:int = r.Fold.records_through_step(records, complete_steps)
	if keep < 1:
		r.error = "无法换算停点前的完整根步（完整还原 %d 个）" % complete_steps
		return false
	if stopped_at > 0:
		if crash_recovery:
			r.error = "崩溃恢复不能跳过完整步的错误：" + stop_error
			return false
		records = records.slice(0, keep)
		var second:Dictionary = install_and_apply(r, records, header, pf, archive, attempt)
		if not bool(second.get("ok", false)):
			if r.error.is_empty(): r.error = "停点回退重装失败: " + str(second.get("error", ""))
			return false
		applied = second.applied
		if int(applied.get("step_index", 0)) != 0 or int(applied.get("applied", 0)) != complete_steps:
			r.error = "停点回退重装与第一遍不一致（完整 %d 步，第二遍还原 %d 步，停点 %d）" % [complete_steps, int(applied.get("applied", 0)), int(applied.get("step_index", 0))]
			return false
	var synced:Dictionary = sync_static_roots(r, applied.get("bindings", {}))
	if not bool(synced.ok):
		r.error = "读档同步静态根失败: " + str(synced.error)
		return false
	applied["bindings"] = synced.bindings
	if not r.AiPoint.install(checkpoints.ai[complete_steps], synced.bindings):
		r.error = "AI 尝试检查点引用不在已恢复效果表中"
		r.last_restore = {"loaded":false, "stopped_at":complete_steps, "error":r.error}
		return false
	GameLog.set_context(GameProgress.current_round, str(GameProgress.get_current_phase().get("name", "")))
	if not r.RandomCheckpoint.install(checkpoints.random[complete_steps], r._entropy):
		r.error = "无法恢复完整根步的随机状态"
		return false
	var resume_error := ""
	if complete_steps > 0:
		var desc:Dictionary = r.PendingPoint.decode(checkpoints.pending[complete_steps], synced.bindings)
		if desc.is_empty():
			push_warning("待答事务引用不在已恢复对象表中，步号 %d" % complete_steps)
			r.error = r.PendingPoint.MISMATCH
			r.last_restore = {"loaded":false,"stopped_at":complete_steps,"error":r.error}
			return false
		resume_error = r.PendingPoint.unsupported_reason(desc)
		if resume_error.is_empty():
			var failure:String = EffectManager.install_archive_pending(desc, r._context)
			if not failure.is_empty():
				push_warning("待答安装未完成，步号 %d：%s" % [complete_steps, failure])
				r.error = r.PendingPoint.MISMATCH
				r.last_restore = {"loaded":false,"stopped_at":complete_steps,"error":r.error}
				return false
	EffectManager.capture_restored_cleanup(synced.bindings, r._context)
	r.last_restore = {"loaded":true, "steps":int(first.applied.get("steps", 0)), "applied":int(applied.get("applied", 0)), "stopped_at":stopped_at, "error":stop_error,
		"deleted_slots":applied.get("deleted_slots", {}),
		"bindings":applied.get("bindings", {}), "deleted":applied.get("deleted", []), "dictionaries":applied.get("dictionaries", {}), "records":records, "header":header, "source":path}
	r._loaded_files = parsed.files
	r.last_restore["resume_error"] = resume_error
	r.truncated = bool(parsed.truncated) or trimmed
	r.initial = header.duplicate(true)
	var boundary:Dictionary = records[keep - 1] if complete_steps > 0 else {}
	var tail := ArchiveTail.select(parsed.records, boundary, trimmed)
	if tail.error.is_empty() and not tail.guard.is_empty():
		var row:Dictionary = tail.guard
		var guard := GuardPoint.prepare_loaded(r, row, boundary, pf.table, crash_recovery)
		tail.error = guard.error
		if tail.error.is_empty() and not resume:
			tail.error = EffectManager.install_archive_guard_list_read_only(guard.effect, row.next_index, row.applied, row.budget, r._context)
		if tail.error.is_empty(): r.last_restore["guard_point"] = row
	if not tail.error.is_empty():
		r.error = tail.error
		r.last_restore.loaded = false
		return false
	r.last_restore["side_tail"] = tail
	return true


static func sync_static_roots(r, bindings:Dictionary) -> Dictionary:
	if r.synced_roots.is_empty(): return {"ok":true, "error":"", "bindings":bindings}
	var installed = r.InstallLifetime.publication_backing().get("result")
	var live_roots:Dictionary = r.Schema.roots(r._context)
	if installed == null or live_roots.is_empty(): return {"ok":false, "error":"读档结果或当前局根不可用", "bindings":bindings}
	var checked:Dictionary = r.RootsSync.check(r.synced_roots, live_roots, installed.roots, bindings)
	if not bool(checked.ok): return {"ok":false, "error":str(checked.error), "bindings":bindings}
	return {"ok":true, "error":"", "bindings":r.RootsSync.apply(checked.items, bindings)}


static func install_and_apply(r, records:Array, header:Dictionary, pf:Dictionary, archive:String, attempt:LoadAttempt = null) -> Dictionary:
	var begin:Callable = Callable(r, "_begin_loaded_session").bind(header, archive, pf.resources) if attempt == null else attempt.begin.bind(r, header, archive, pf.resources)
	var loaded:Dictionary = r.InitialLoad.load(pf.table, str(pf.engine), str(pf.data_version), begin)
	if not bool(loaded.get("ok", false)):
		return {"ok":false, "error":str(loaded.get("error", "")), "applied":{}}
	MapData.map_images = pf.map_images
	var result = r.InstallLifetime.publication_backing().get("result")
	if result == null:
		return {"ok":true, "error":"", "applied":{"steps":0, "applied":0, "step_index":0, "error":"", "bindings":{}, "dictionaries":{}}}
	var finish := func(born:Dictionary, groups:Dictionary) -> String:
		var error:String = r.BirthOrigins.finish(born, groups, r._context, result.context_groups)
		if error.is_empty(): result.remember_restored_births(born)
		return error
	return {"ok":true, "error":"", "applied":r.ChangeApply.apply_all(records, result.objects, result.globals, true, finish)}


static func load_initial_and_resume(r, path: String, target: String, maintenance: Callable = Callable(), crash_recovery := false, guard_broadcast_confirmation:Variant = null) -> bool:
	return _run_load(r, path, maintenance, crash_recovery, true, target, guard_broadcast_confirmation)
