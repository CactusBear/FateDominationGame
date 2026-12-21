extends Node

const Package = preload('res://scripts/feedback/reproduction.gd')
const Refs = preload('res://scripts/match/replay_action_refs.gd')
const Diff = preload('reproduction_diff.gd')
const Files = preload('res://scripts/feedback/feedback_files.gd')
var work:String
var parsed:Dictionary
var info:Dictionary
var report := {'ok':false}

func _ready() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=3 or DisplayServer.get_name()!='headless' or not Files.allowed(args[0]) or not OS.is_debug_build():
		get_tree().quit(1)
		return
	work = args[0]
	var reason := process_request(args[1],args[2].to_int())
	report.ok = reason.is_empty()
	if not report.ok: report.error = reason
	var target := work.path_join('result.json')
	var written := not FileAccess.file_exists(target) and Files.write(target,JSON.stringify(report))
	get_tree().quit(0 if written and report.ok else 1)

func process_request(mode:String, n:int) -> String:
	if SessionGeneration.current_token().reason != &"no_session": return '离线工具需要独立进程'
	parsed = MatchSaveFile.read(work.path_join('input.fatesave'))
	info = Package.inspect_archive(parsed)
	if not info.ok: return info.error
	if not info.gap.is_empty() or parsed.records.size()!=info.records.size()-1: return '输入不是完整的独立复现副本'
	report.mode = mode
	report.steps = info.index.steps
	if mode=='list':
		report.merge(info.index)
		return ''
	if mode not in ['retry','restore']: return '未知模式'
	if n==-1:
		n = report.steps
		if mode=='retry':
			while n>0 and not info.index.operations[n-1].retryable: n -= 1
	if n<0 or n>report.steps: return '指定步骤超出范围'
	report.step = n
	if mode=='retry':
		if n==0: return '没有可重试的操作'
		report.operation = info.index.operations[n-1]
		if not report.operation.retryable: return report.operation.reason
	var reader := MatchReplay.new()
	reader.content_cache_root = work.path_join('cache')
	var why := restore(reader,n,mode=='restore')
	if not why.is_empty():
		reader.release()
		return why
	var expected := Diff.capture(reader)
	reader.release()
	if expected.is_empty(): return '无法建立原记录的席位视图'
	report.recorded = Diff.summary(expected)
	if mode=='restore': return ''
	reader = MatchReplay.new()
	reader.content_cache_root = work.path_join('cache')
	why = restore(reader,n-1,true)
	if why.is_empty(): why = retry(reader,n,expected)
	reader.release()
	return why

func restore(reader:MatchReplay, n:int, resume:bool) -> String:
	var keep := Package.Fold.records_through_step(info.records,n)
	if keep<1: return '无法确认步骤边界'
	var prefix := work.path_join('prefix-%d.fatesave'%n)
	var why := Package.publish(parsed,info.records.slice(0,keep),prefix)
	if not why.is_empty(): return why
	var success := reader.load_initial_and_resume(prefix,work.path_join('branch.fatesave')) if resume else reader.load_initial(prefix)
	var status := reader.last_restore
	report.restored_steps = status.get('applied',0)
	if not success or reader.truncated or status.get('stopped_at',0)!=0 or report.restored_steps!=n:
		return '未能准确恢复到第 %d 步：%s %s' % [n,reader.error,status.get('error','')]
	if not status.get('resume_error','').is_empty(): return status.resume_error
	if resume and GameProgress.is_game_over: return '已结束的对局只能回看'
	return ''

func retry(reader:MatchReplay, n:int, expected:Dictionary) -> String:
	var start := Package.Fold.records_through_step(info.records,n-1)
	while start<info.records.size() and info.records[start].kind=='visibility_node': start+=1
	if start>=info.records.size(): return '未找到操作'
	var row:Dictionary = info.records[start]
	if row.kind!='step_begin' or row.parent!=-1 or row.get('action')!=report.operation.action: return '动作索引不符'
	var decoded := Refs.new().unpack(row,reader.last_restore.bindings)
	if not decoded.ok: return decoded.error
	if not reader._allowed(row.action) or not reader._valid_args(row.action,decoded.args): return '动作或参数无效'
	var test_rng := RandomNumberGenerator.new()
	test_rng.seed = reader._entropy.seed
	test_rng.state = reader._entropy.state
	if test_rng.randi()!=row.seed: return '动作随机种子与操作前检查点不一致'
	test_rng.seed = row.seed
	if row.random.get('seed')!=str(test_rng.seed) or row.random.get('state')!=str(test_rng.state): return '操作起始随机状态不一致'
	var before := Diff.capture(reader)
	if before.is_empty(): return '操作前视图不可用'
	report.before = Diff.summary(before)
	var result = reader.perform(row.action,decoded.args)
	if not reader.error.is_empty(): return reader.error
	if not reader.save_ready(): return '重试后仍有未结束步骤'
	var actual := Diff.capture(reader)
	if actual.is_empty(): return '重试后视图不可用'
	expected.ai_checkpoint = info.points.ai[n]
	expected.pending_checkpoint = info.points.pending[n]
	actual.ai_checkpoint = reader.AiPoint.capture(reader._changes._known_id)
	actual.pending_checkpoint = reader.PendingPoint.encode(EffectManager.archive_pending_description(),reader._changes._known_id)
	if actual.ai_checkpoint.is_empty() or actual.pending_checkpoint.is_empty(): return '重试后检查点无法编码'
	if result is bool: report.action_result = result
	report.actual = Diff.summary(actual)
	report.merge(Diff.compare(expected,actual))
	return '' if report.equal else '重试结果与原记录存在差异'
