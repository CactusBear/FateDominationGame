extends RefCounted

## 本机成功报告，不接受网络提供的报告、目录或缓存键。
const ROOT := "user://room_validation_reports"
const Paths = preload("res://scripts/net/server/recovery_path_safety.gd")
const MAX_REPORT := 16 * 1024 * 1024

static func identity(files:Array, version:String, simulation:Dictionary) -> String:
	if version.is_empty(): return ""
	var rows:Array = []
	for file in files: rows.append([file.path, file.hash, int(file.size)])
	rows.sort_custom(func(a,b): return a[0] < b[0])
	return preload("res://scripts/net/content/content_cache.gd").digest(var_to_bytes([3, version, rows, simulation]))

static func read_result(key:String) -> Dictionary:
	if key.is_empty(): return {}
	var root:String = Paths.absolute(ROOT)
	var path := root.path_join(key+".json")
	if not FileAccess.file_exists(path) or not Paths.checked(root,path): return {}
	var f := FileAccess.open(path,FileAccess.READ)
	if f == null or f.get_length() > MAX_REPORT: return {}
	var record = JSON.parse_string(f.get_as_text())
	if not record is Dictionary or record.get("key") != key or not record.get("payload") is String: return {}
	if record.get("checksum") != (key+record.payload).sha256_text(): return {}
	var report = JSON.parse_string(record.payload)
	if not report is Dictionary or report.get("ok") != true or report.get("errors") != [] or not report.get("loop_analysis") is Dictionary: return {}
	return report

static func remember(key:String, report:Dictionary) -> void:
	if key.is_empty() or report.get("ok") != true or report.get("errors") != []: return
	if report.get("random_simulation",{}).get("status","") in ["running","hard_timeout"]: return
	var root:String = Paths.absolute(ROOT)
	var path := root.path_join(key+".json")
	if not Paths.checked(Paths.absolute("user://"),root,true) or DirAccess.make_dir_recursive_absolute(root)!=OK or not Paths.checked(root,path,true): return
	var payload := JSON.stringify(report)
	var text := JSON.stringify({"key":key,"payload":payload,"checksum":(key+payload).sha256_text()})
	if text.to_utf8_buffer().size() > MAX_REPORT: return
	var tmp := path+"."+Crypto.new().generate_random_bytes(12).hex_encode()+".tmp"
	if not Paths.checked(root,tmp,true): return
	var f := FileAccess.open(tmp,FileAccess.WRITE)
	if f == null: return
	f.store_string(text); f.flush()
	var written := f.get_error()==OK
	f.close()
	if not written or DirAccess.rename_absolute(tmp,path)!=OK: DirAccess.remove_absolute(tmp)
