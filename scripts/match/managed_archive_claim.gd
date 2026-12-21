extends RefCounted

## 私有凭据只证明本机创建过这个路径和文件号；从不从存档或标记中读取删除路径。
const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const Owned = preload("res://scripts/io/archive_delete.gd")
const Guard = preload("res://scripts/io/archive_read_guard.gd")
const DIRECTORY := "user://managed_archive_claims"
const STAMP := "FateManagedArchive/1"

static func _stamp(path:String, identity:String) -> String:
	var canonical := Paths.absolute(path)
	if canonical.is_empty() or identity.is_empty() or canonical.get_extension() != "fatesave": return ""
	if OS.get_name() == "Windows": canonical = canonical.to_lower()
	return DIRECTORY.path_join((canonical+"\n"+identity).sha256_text()+".claim")

static func remember(claim:Dictionary) -> bool:
	var path:String = claim.get("path", "")
	var identity:String = claim.get("identity", "")
	var stamp := _stamp(path,identity)
	if stamp.is_empty() or not Paths.checked(claim.root,path) or Owned.new().identify(claim.root,path) != identity: return false
	if not Paths.checked("user://",DIRECTORY,true) or DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK or not Paths.checked(DIRECTORY,stamp,true): return false
	if FileAccess.file_exists(stamp): return _registered(stamp)
	var file := FileAccess.open(stamp,FileAccess.WRITE)
	if file == null: return false
	file.store_string(STAMP)
	file.flush()
	var written := file.get_error() == OK
	file.close()
	return written and _registered(stamp)

static func _registered(stamp:String) -> bool:
	if stamp.is_empty() or not Paths.checked(DIRECTORY,stamp): return false
	var file := FileAccess.open(stamp,FileAccess.READ)
	return file != null and file.get_length() == STAMP.length() and file.get_buffer(STAMP.length()).get_string_from_ascii() == STAMP

## digest 来自工作进程对原件和恢复快照逐块复核的同一摘要，不接受网络声明。
static func recognize(source:String, digest:String) -> Dictionary:
	var path := Paths.absolute(source)
	var root := path.get_base_dir()
	if path.is_empty() or digest.length()!=64 or not Paths.checked(root,path): return {}
	var identity := Owned.new().identify(root,path)
	if not _registered(_stamp(path,identity)): return {}
	return {"root":root,"path":path,"identity":identity,"sha256":digest}

static func remove_restored_source(claim:Dictionary) -> bool:
	if claim.is_empty(): return true
	var stamp := _stamp(claim.path,claim.identity)
	if not _registered(stamp): return false
	var guard := Guard.new()
	if not guard.open_owned(claim.root,claim.path,claim.identity): return false
	var unchanged:bool = claim.sha256.length() == 64 and guard.sha256(claim.path) == claim.sha256
	guard.close_read()
	if not unchanged or not Owned.new().delete_owned(claim.root,claim.path,claim.identity).ok: return false
	forget(claim)
	return true

## 只有已提交的玩家对局登记写入进程；只读回看、模拟局与静态保留副本不登记。
static var _writer_leases:Dictionary = {}

static func begin_recording(claim:Dictionary) -> void:
	if not remember(claim): return
	var stamp := _stamp(claim.path,claim.identity)
	var mark := stamp+".writer"
	var guard := Guard.new()
	if not Paths.checked(DIRECTORY,mark,true) or not guard.open_read(DIRECTORY,stamp): return
	_writer_leases[stamp] = guard
	_write_pid(mark,OS.get_process_id())

static func retire_recording(claim:Dictionary, normal:bool) -> void:
	var stamp := _stamp(claim.get("path",""),claim.get("identity",""))
	if not _writer_leases.has(stamp): return
	var lease = _writer_leases[stamp]
	if lease != null: lease.close_read()
	var mark := stamp+".writer"
	if Paths.checked(DIRECTORY,mark):
		if normal: DirAccess.remove_absolute(mark)
		else: _write_pid(mark,0)
	_writer_leases.erase(stamp)

static func interrupted(path:String) -> bool:
	var file := Paths.absolute(path)
	if file.is_empty() or not Paths.checked(file.get_base_dir(),file): return false
	var identity := Owned.new().identify(file.get_base_dir(),file)
	var stamp := _stamp(file,identity)
	if not _registered(stamp) or _writer_leases.has(stamp): return false
	var mark := stamp+".writer"
	var pid := _read_pid(mark)
	if pid <= 0: return pid == 0
	# READ_WRITE 不创建、不截断。能打开才证明写入者的只读租约已经释放。
	var probe := FileAccess.open(stamp,FileAccess.READ_WRITE)
	if probe == null: return false
	probe.close()
	return _read_pid(mark) == pid

static func _write_pid(mark:String, pid:int) -> void:
	var output := FileAccess.open(mark,FileAccess.WRITE)
	if output != null: output.store_string(str(pid))

static func _read_pid(mark:String) -> int:
	if not Paths.checked(DIRECTORY,mark): return -1
	var input := FileAccess.open(mark,FileAccess.READ)
	if input == null or input.get_length() < 1 or input.get_length() > 10: return -1
	var text := input.get_buffer(input.get_length()).get_string_from_ascii()
	var pid := text.to_int()
	return pid if pid >= 0 and pid <= 4294967295 and str(pid) == text else -1

static func forget(claim:Dictionary) -> void:
	var stamp := _stamp(claim.get("path",""),claim.get("identity",""))
	var lease = _writer_leases.get(stamp)
	if lease != null: lease.close_read()
	_writer_leases.erase(stamp)
	if not _registered(stamp): return
	if Paths.checked(DIRECTORY,stamp+".writer"): DirAccess.remove_absolute(stamp+".writer")
	DirAccess.remove_absolute(stamp)
