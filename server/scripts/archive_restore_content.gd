extends RefCounted

## 手选恢复的数据适配：先验证档内规则，再装入内容寻址目录；不覆盖玩家 data/。
const Content = preload("res://scripts/match/save_content.gd")
const SaveFile = preload("res://scripts/match/save_file.gd")
const Scope = preload("res://scripts/system/global/content_environment.gd")

static func root_for_files(directory:String, files:Array) -> String:
	return preload("res://server/scripts/archive_content_snapshot.gd").root_for_files(directory,files)

static func restore(session, source:String, directory:String) -> bool:
	if session._restore_in_progress or session._restore_failed_closed or session.match_authority.started: return false
	var parsed:Dictionary = SaveFile.read(source)
	if not parsed.ok:
		session.error = parsed.error
		return false
	var replay = preload("res://scripts/match/match_replay.gd").new()
	var loader = preload("res://scripts/match/match_replay_loader.gd")
	var refusal:String = loader.format_refusal(replay,parsed.header)
	if not refusal.is_empty():
		session.error = refusal
		return false
	var prepared:Dictionary = loader.preflight(replay,parsed.header,parsed.files,Callable())
	if not prepared.ok:
		session.error = prepared.error
		return false
	# 当前房间已有完整固定副本时，不把清单缩成仅含规则的副本。
	if preload("res://scripts/net/session/archive_rule_manifest.gd").matches_full_content(parsed.header,session.room_files):
		return await session.restore_local_match(source)
	var installed:Dictionary = preload("res://server/scripts/archive_content_snapshot.gd").install(prepared.jsons,parsed.header.data,session.room_files,LoadHelper.get_data_dir(),directory,session.blobs.cache)
	if not installed.ok:
		session.error = installed.error
		return false
	var files:Array = installed.files
	var validator = preload("res://scripts/net/validation/room_data_validator.gd").new()
	if not validator.validate(installed.dir, files, prepared.match_choice.mode, parsed.header.players.size(), prepared.match_choice):
		session.error = "档内规则数据验证失败："+"\n".join(validator.errors)
		return false
	var before_files:Array = session.room_files
	var previous:Dictionary = Scope.install(installed.dir,directory.path_join("stored_jsons.dat"))
	# 这是未发布的事务输入；恢复提交后才广播新清单及要求 ACK。
	session.room_files = files
	var accepted:bool = await session.restore_local_match(source)
	if not accepted:
		if not session._restore_failed_closed: session.room_files = before_files
		Scope.restore(previous)
	return accepted
