extends RefCounted

## 只处理一次已刷新停点的副本。目标名由本机生成，不接受客户端路径。
const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const Owned = preload("res://scripts/io/archive_delete.gd")

static func capture(writer:MatchSaveFile) -> Dictionary:
	if writer == null or not writer.is_open(): return _failed("当前记录未打开")
	var source := Paths.absolute(writer.path)
	var root := source.get_base_dir()
	if source.is_empty() or not Paths.checked(root, source): return _failed("不能确认当前记录目录")
	var nonce := Crypto.new().generate_random_bytes(16).hex_encode()
	var target := root.path_join(source.get_file().get_basename()+"-saved-"+nonce+".fatesave")
	var part := target+".part"
	if not _available(root, part) or not _available(root, target): return _failed("保留副本路径不可用")
	var lease := preload("res://scripts/io/archive_read_guard.gd").new()
	var expected := lease.sha256(source)
	if expected.is_empty() or not _copy(lease,source,part): return _failed("写入保留副本失败，旧存档未变")
	var owned = Owned.new()
	var identity:String = owned.identify(root, part)
	var parsed := MatchSaveFile.read(part)
	if not parsed.ok or parsed.truncated or not parsed.incomplete.is_empty() or FileAccess.get_sha256(part) != expected or lease.sha256(source) != expected:
		return _abandon(root, part, identity, "副本读回不一致，旧存档未变")
	if not _available(root, target) or DirAccess.rename_absolute(part, target) != OK:
		return _abandon(root, part, identity, "保留副本发布失败，旧存档未变")
	return {"ok":true,"error":"","claim":{"path":target,"root":root,"identity":identity}}

static func _copy(lease, source:String, part:String) -> bool:
	if OS.get_name() != "macOS": return DirAccess.copy_absolute(source, part) == OK
	var input = lease.stream(source)
	if input == null: return false
	var output := FileAccess.open(part,FileAccess.WRITE)
	if output == null: return false
	while input.get_position() < input.get_length():
		var bytes:PackedByteArray = input.get_buffer(mini(input.get_length() - input.get_position(), 256 * 1024))
		if bytes.is_empty() or not output.store_buffer(bytes): return false
	output.flush()
	return output.get_error() == OK and lease.verify_read()

static func _available(root:String, path:String) -> bool:
	return Paths.checked(root,path,true) and not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path)

static func _abandon(root:String, path:String, identity:String, reason:String) -> Dictionary:
	if identity.is_empty() or not Owned.new().delete_owned(root,path,identity).ok:
		reason += "；临时副本未确认清理"
	return _failed(reason)

static func _failed(reason:String) -> Dictionary:
	return {"ok":false,"error":reason}
