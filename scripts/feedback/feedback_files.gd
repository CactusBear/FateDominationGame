extends RefCounted

static func write(path:String, text:String) -> bool:
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file == null: return false
	var ok := file.store_string(text)
	file.flush()
	ok = ok and file.get_error() == OK
	file.close()
	return ok

static func save(folder:String, report:Dictionary, image:Image, logs:String) -> Array[String]:
	var failed:Array[String] = []
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		failed.append('目录创建失败')
		return failed
	if image == null or image.is_empty() or image.save_png(folder.path_join('screen.png')) != OK:
		failed.append('截图')
	if not write(folder.path_join('console.log'),logs): failed.append('日志')
	report.missing = failed
	if not write(folder.path_join('report.json'),JSON.stringify(report,'\t')): failed.append('状态')
	return failed
