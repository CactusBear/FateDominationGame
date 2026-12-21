extends RefCounted

const Files = preload('feedback_files.gd')
const Fold = preload('res://scripts/match/replay_change_fold.gd')
const Points = preload('res://scripts/match/replay_pending_point.gd')
const ARCHIVE = 'reproduction.fatesave'
const MANIFEST = 'reproduction.json'

static func capture(authority, directory:String, id:String, maintenance:Callable = Callable()) -> Dictionary:
	var report := {'schema':1,'id':id,'available':false,'reason':'当前没有录制中的对局'}
	var recorder = authority.recorder
	if authority.started and recorder != null and recorder.save != null:
		var source:String = recorder.save.path
		# 写入器逐帧刷新。只读，不调用会收尾系统步的 save_ready，不改变玩家工作档。
		var parsed := MatchSaveFile.read(source,maintenance)
		var info := inspect_archive(parsed,maintenance)
		if info.ok:
			var target := directory.path_join(ARCHIVE)
			var why := publish(parsed,info.records,target,maintenance)
			if why.is_empty():
				report.merge(info.index,true)
				report.available = true
				report.archive = ARCHIVE
				report.sha256 = FileAccess.get_sha256(target)
				report.reason = info.gap
				if not recorder.save.is_open() or not recorder.error.is_empty():
					report.reason += ' 录制已停止，副本可能早于现场。'
			else: report.reason = why
		else: report.reason = info.error
	if not Files.write(directory.path_join(MANIFEST),JSON.stringify(report,'\t')):
		return {'available':false,'reason':'复现清单写入失败'}
	return {'available':report.available,'reason':report.reason,'steps':report.get('steps',0)}

static func inspect_archive(parsed:Dictionary, maintenance:Callable = Callable()) -> Dictionary:
	if not parsed.ok: return failure(parsed.error)
	# 存档预检和写入的 _tick 会向当前对局报告审计故障，反馈不能触发该路径。
	if not MatchReplay.Journal.audit_error.is_empty(): return failure('事务审计故障，未生成复现副本')
	if not parsed.incomplete.is_empty(): return failure('内嵌规则文件未完整写入')
	var reader := MatchReplay.new()
	var refusal := reader._format_refusal(parsed.header)
	if not refusal.is_empty(): return failure(refusal)
	if not reader._valid_header(parsed.header): return failure('初始表装载存档头无效')
	var preflight := reader._preflight(parsed.header,parsed.files,maintenance)
	if not preflight.ok: return failure(preflight.error)
	# 只允许变化流，不复制联机身份、重连哈希或管理附录。
	var records:Array = [parsed.header]+MatchReplay.change_records(parsed.records)
	var points := Points.archive_points(records)
	if maintenance.is_valid(): maintenance.call()
	if not points.error.is_empty(): return failure(points.error)
	var folded := Fold.fold(records)
	if maintenance.is_valid(): maintenance.call()
	var gap := '末帧不完整，只保留此前完整步骤。' if parsed.truncated else ''
	if not folded.ok:
		if not folded.has('complete_prefix') or folded.complete_prefix < 1: return failure(folded.error)
		gap += '未闭合的尾步已排除：'+str(folded.error)
		records = records.slice(0,folded.complete_prefix)
		folded = Fold.fold(records)
		if not folded.ok: return failure(folded.error)
	if points.random.size()!=folded.steps.size()+1: return failure('随机检查点数量不匹配')
	var operations := []
	for i in range(1,records.size()):
		var row:Dictionary = records[i]
		if row.kind!='step_begin' or row.parent!=-1: continue
		var n := operations.size()
		var reason := Points.unsupported_reason(points.pending[n])
		var action:String = row.get('action','')
		if not reader._allowed(action) or action in ['guard_continue','guard_skip']:
			reason = '系统步或保护操作，不能单独重试'
		elif not row.get('seed') is int or not row.get('random') is Dictionary or not reader.RuleRandom._valid_record(row.random):
			reason = '缺少动作随机资料'
		elif not preload('res://scripts/match/replay_action_refs.gd').new().unpack(row).ok:
			reason = '缺少可解析的参数或存档对象编号'
		operations.append({'step':n+1,'record_id':row.step,'origin':row.get('origin',{}),'action':row.get('action',row.get('step_kind','')),
			'retryable':reason.is_empty(),'reason':reason,'pending_after':points.pending[n+1].get('kind','')})
	var reason := Points.unsupported_reason(points.pending.back())
	var index := {'steps':operations.size(),'operations':operations,'engine':parsed.header.engine,
		'format':parsed.header.format,'resume_candidate':reason.is_empty(),'resume_reason':reason}
	return {'ok':true,'index':index,'records':records,'gap':gap,'points':points}

static func publish(parsed:Dictionary, records:Array, target:String, maintenance:Callable = Callable()) -> String:
	var part := target+'.part'
	if not Files.allowed(target) or not Files.allowed(part) or FileAccess.file_exists(target) or FileAccess.file_exists(part):
		return '复现目标不可用或已存在'
	var writer := MatchReplay.new()
	writer._loaded_files = parsed.files
	if not writer._save_truncated(part,records,maintenance):
		if FileAccess.file_exists(part): DirAccess.remove_absolute(part)
		return '副本写入或回读校验失败：'+writer.error
	if DirAccess.rename_absolute(part,target)!=OK:
		DirAccess.remove_absolute(part)
		return '副本发布失败'
	return ''

static func failure(reason:String) -> Dictionary:
	return {'ok':false,'error':reason}
