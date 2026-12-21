extends RefCounted

const Paths = preload('res://server/scripts/recovery_path_safety.gd')

static func _base() -> String:
	return OS.get_user_data_dir() if OS.has_feature('macos') else OS.get_executable_path().get_base_dir()

static func client_root() -> String:
	return _base().path_join('bug_reports')

static func private_root() -> String:
	return _base().path_join('bug_reports_private')

static func worker_root(room:String, instance:String) -> String:
	var absolute := Paths.absolute(room)
	if OS.has_feature('fate_server') and allowed(absolute):
		return absolute.path_join('feedback').path_join(instance)
	return private_root().path_join(instance)

static func allowed(path:String) -> bool:
	if path.begins_with('user://') or path.begins_with('res://'): return false
	var absolute := Paths.absolute(path)
	if absolute.is_empty() or (OS.get_name() == 'Windows' and absolute.to_lower().begins_with('c:/')): return false
	var drive := absolute.left(3) if OS.get_name() == 'Windows' else '/'
	return Paths.checked(drive,absolute,true)

static func write(path:String, text:String) -> bool:
	if not allowed(path): return false
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file == null: return false
	var ok := file.store_string(text)
	file.flush()
	ok = ok and file.get_error() == OK
	file.close()
	return ok

static func save_note(folder:String, text:String) -> bool:
	var path := folder.path_join('feedback.txt')
	var temporary := path+'.tmp'
	if not allowed(path) or not allowed(temporary) or not DirAccess.dir_exists_absolute(folder): return false
	if FileAccess.file_exists(temporary) and DirAccess.remove_absolute(temporary) != OK: return false
	if text.is_empty():
		return not FileAccess.file_exists(path) or DirAccess.remove_absolute(path) == OK
	if write(temporary,text) and DirAccess.rename_absolute(temporary,path) == OK: return true
	if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	return false

static func save(folder:String, report:Dictionary, image:Image, logs:String) -> Array[String]:
	var failed:Array[String] = []
	if not allowed(folder):
		failed.append('反馈不能写入 C 盘或链接目录，请将游戏移到其他可写位置')
		return failed
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		failed.append('目录创建失败')
		return failed
	if image == null or image.is_empty() or not allowed(folder.path_join('screen.png')) or image.save_png(folder.path_join('screen.png')) != OK:
		failed.append('截图')
	if not write(folder.path_join('console.log'),logs): failed.append('日志')
	report.missing = failed
	if not write(folder.path_join('report.json'),JSON.stringify(report,'\t')): failed.append('状态')
	return failed
