extends RefCounted

const Files = preload('feedback_files.gd')
const Paths = preload('res://server/scripts/recovery_path_safety.gd')
const Protocol = preload('feedback_protocol.gd')
const MARKER = 'human-test-feedback.flag'
var directory := Files.private_root()
var instance := ''
var worker_session:WeakRef
var next_sample := 0
var base_dir := directory.get_base_dir()

static func enabled() -> bool:
	var base := OS.get_executable_path().get_base_dir()
	if OS.has_feature('editor') or OS.is_debug_build(): return true
	if OS.has_feature('fate_server'): return FileAccess.file_exists(base.path_join(MARKER))
	if OS.has_feature('macos'): return OS.has_feature('fate_playtest')
	return DirAccess.dir_exists_absolute(base.path_join(TestIdentitySlot.ROOT_NAME))

func bind_worker(session, root:String, instance_id:String) -> void:
	worker_session = weakref(session)
	instance = instance_id
	session.feedback_instance = instance.sha256_text().left(16)
	directory = Files.worker_root(root,instance_id)
	base_dir = root if Paths.contained(root,directory) else Files.private_root().get_base_dir()

func summary(session) -> Dictionary:
	var state := {'utc':Time.get_datetime_string_from_system(true),'ms':Time.get_ticks_msec(),
		'instance_id':instance,'pid':OS.get_process_id(),'mode':session.authority_host_mode,
		'local':session.local_solo,'data_revision':session.data_revision,'room_revision':session.room.revision,
		'phase':session.room.phase,'members':session.room.members.size(),'commands':session.feedback_commands}
	state.feedback_instance = session.feedback_instance
	if session.match_authority.started:
		state.revision = session.match_authority.current_revision()
		state.issued = []
		for issued in session.match_authority._issued.values():
			state.issued.append(preload('feedback_context.gd').fields(issued,['observer','seq','revision']))
		state.round = GameProgress.current_round
		state.match_phase = GameProgress.get_current_phase().get('name','')
		state.current_player = GameProgress.current_player_id
	return state

func sample(logger) -> void:
	if worker_session == null or Time.get_ticks_msec() < next_sample: return
	next_sample = Time.get_ticks_msec()+2000
	var session = worker_session.get_ref()
	if session == null or not Files.allowed(directory) or not Paths.checked(base_dir,directory,true) or DirAccess.make_dir_recursive_absolute(directory) != OK: return
	var state := summary(session)
	state.log_tail = logger.snapshot().right(16384)
	var path := directory.path_join('latest.json')
	if Paths.checked(base_dir,path+'.tmp',true) and Paths.checked(base_dir,path,true) and Files.write(path+'.tmp',JSON.stringify(state)):
		DirAccess.rename_absolute(path+'.tmp',path)

func save(session,id:String,logger) -> bool:
	if not Protocol.valid_id(id): return false
	if worker_session != null and worker_session.get_ref()!=session: return false
	var target := directory.path_join(id)
	if not Files.allowed(target) or not Paths.checked(base_dir,target,true) or DirAccess.dir_exists_absolute(target) or DirAccess.make_dir_recursive_absolute(target)!=OK: return false
	var state := summary(session)
	state.id = id
	state.program = session.program_version()
	# 大局采集可能跨过 ENet 超时。只维护原生连接，不取业务包或重入规则。
	var maintenance := Callable()
	if session.dedicated:
		var link = session.transport
		var next := [0]
		maintenance = func() -> bool:
			var now := Time.get_ticks_msec()
			if now >= next[0]:
				next[0] = now + 100
				link.keep_alive()
			return true
	state.reproduction = preload('reproduction.gd').capture(session.match_authority,target,id,maintenance)
	if session.match_authority.started:
		var snapshot = load('res://scripts/feedback/authority_snapshot.gd')
		if snapshot == null: return false
		state.match = snapshot.collect(session,maintenance)
		if not state.match is Dictionary or state.match.is_empty(): return false
	var logged := Files.write(target.path_join('console.log'),logger.snapshot())
	if maintenance.is_valid(): maintenance.call()
	return Files.write(target.path_join('authority.json'),JSON.stringify(state)) and logged and state.get('match',{}).get('available',true)
