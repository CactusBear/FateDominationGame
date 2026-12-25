extends RefCounted

const Modes = preload("res://scripts/system/match_mode_definition.gd")

# 最终采用时重验实际安装目录。缓存命中只省略后台模拟，不能绕过当前模式和文件检查。
static func prepare(s, task, config: Dictionary) -> Dictionary:
	s.error = ""
	if not s._host or s.room.phase != "lobby" or not task.complete:
		s.error = "校验结果或本机选人配置无效"
		return {}
	var revision: int = task.mode_revision if task is RoomValidationTask else 0
	if revision != s.room.mode_revision:
		s.error = "对局模式已改选，请重新校验"
		return {}
	var settings: Dictionary = s.room.settings
	var directory: String = task.directory.path_join("validation-data")
	var validator := RoomDataValidator.new()
	var count := maxi(settings.minimum, s.room._humans() + settings.ai_count)
	if not validator.validate(directory, task.approved_files, settings.get("game_mode", "standard"), count):
		s.error = "\n".join(validator.errors)
		return {}
	var selected: Dictionary = validator.selected_mode
	if selected.mode.selection != settings.selection_mode or config.get("id") != settings.selection_mode:
		s.error = "对局模式与选人声明不一致"
		return {}
	var rules = s._selection_rules(selected.selection)
	if rules == null: return {}
	var assets = preload("res://scripts/net/content/room_assets.gd").new()
	if not assets.install(task.approved_files, directory, s.blobs.cache.max_file_bytes):
		s.error = assets.error
		return {}
	var previous := ContentEnvironment.install(directory, task.directory.path_join("stored_jsons.dat"))
	GameStart.end_session()
	var masters := Modes.roster(selected, "master", GameStart.get_masters_can_use())
	var servants := Modes.roster(selected, "servant", GameStart.get_servants_can_use())
	var candidate = s._copy_room()
	var capacity := mini(int(selected.mode.players.max), rules.capacity(masters, servants, selected.selection))
	if not candidate.configure_rules({"minimum":int(selected.mode.players.min),"capacity":capacity}):
		s.error = candidate.error
		ContentEnvironment.restore(previous)
		GameStart.end_session()
		s._refresh_approved_roster()
		return {}
	return {"room":candidate,"assets":assets,"masters":masters,"servants":servants,"config":selected.selection,"previous_environment":previous}
