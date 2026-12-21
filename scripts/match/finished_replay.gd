extends RefCounted

const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const Guard = preload("res://scripts/io/archive_read_guard.gd")
const Owned = preload("res://scripts/io/archive_delete.gd")
const Fold = preload("res://scripts/match/replay_change_fold.gd")
const MARKER := "finished_replay"

## Called only after the terminal writer has closed successfully. Never derives deletion rights from a filename.
static func publish(recorder, claim:Dictionary) -> Dictionary:
	if recorder == null or recorder.save == null: return _failed("没有可核对的终局记录")
	var source := Paths.absolute(recorder.save.path)
	var root := source.get_base_dir()
	if recorder.save.is_open() or not Paths.checked(root,source): return _failed("工作档未关闭或目录无效")
	var lease := Guard.new()
	if not claim.get("identity", "").is_empty():
		if not Paths.same(source,claim.path) or not lease.open_owned(claim.root,source,claim.identity): return _failed("工作档身份已变化或正被使用")
	var input := MatchSaveFile.read(source,Callable(),lease)
	if not input.ok or input.truncated or not input.incomplete.is_empty(): return _failed("终局记录不完整")
	var header:Dictionary = input.header.duplicate(true)
	header[MARKER] = true
	var rows:Array = recorder.change_records(input.records)
	var stream:Array = [header]+rows
	if not recorder._valid_header(header) or not recorder.LoaderOps.preflight(recorder,header,input.files,Callable()).ok: return _failed("终局记录头、初始表或规则数据校验失败")
	var folded := Fold.fold(stream)
	if not folded.ok: return _failed("终局记录有未闭合的步骤")
	var checkpoints:Dictionary = recorder.PendingPoint.archive_points(stream)
	if not checkpoints.error.is_empty() or checkpoints.random.size()!=folded.steps.size()+1: return _failed("终局录像步数与检查点不一致")
	var dest := root.path_join(source.get_file().get_basename()+"-"+Crypto.new().generate_random_bytes(12).hex_encode()+".fatereplay")
	var part := dest+".part"
	if not Paths.checked(root,part,true) or not Paths.checked(root,dest,true) or FileAccess.file_exists(dest): return _failed("录像文件名不可用")
	var writer := MatchSaveFile.new()
	if not writer.create(part,header): return _failed(writer.error)
	for name in input.files:
		if not writer.append_file(name,input.files[name]): break
	if writer.error.is_empty():
		for row in rows:
			if not writer.append(row): break
	var flushed := writer.flush()
	writer.close()
	var own := Owned.new()
	var identity:String = own.identify(root,part)
	if flushed and not FileAccess.file_exists(dest) and DirAccess.rename_absolute(part,dest)==OK:
		var published := Guard.new()
		var pinned := not identity.is_empty() and published.open_owned(root,dest,identity)
		var verified := MatchSaveFile.read(dest,Callable(),published)
		if verified.ok and not verified.truncated and verified.incomplete.is_empty() and verified.header==header and verified.files==input.files and verified.records==rows:
			var may_clean:bool = pinned and not claim.get("identity", "").is_empty() and lease.verify_read() and published.verify_read()
			lease.close_read()
			return {"ok":true,"path":dest,"may_clean":may_clean,"lease":published}
		published.close_read()
		if not identity.is_empty(): own.delete_owned(root,dest,identity)
	elif not identity.is_empty(): own.delete_owned(root,part,identity)
	return _failed("录像写入或读回核对失败")

static func _failed(reason:String) -> Dictionary:
	return {"ok":false,"error":reason+"；原存档保留"}
