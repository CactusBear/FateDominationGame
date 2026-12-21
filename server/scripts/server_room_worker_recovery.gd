extends RefCounted

## 房间子进程主管失联安全收尾、崩溃/手动对局恢复协调，以及带保活与双向 SHA256 校验的存档快照复制。
## 单向辅助模块：不反向 preload server_room_worker.gd。

const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const ConsoleChannel = preload("res://server/scripts/server_console_channel.gd")

static func publish_lan_restore_refusal(worker) -> void:
	if worker._authority_host_mode != "lan" or worker._directory.is_empty(): return
	var path:String = worker._directory.path_join("control").path_join("restore-refused." + worker._control.instance_id + ".json")
	if not RecoveryPaths.checked(worker._directory, path, true) or not RecoveryPaths.checked(worker._directory, path + ".tmp", true): return
	var receipt:Dictionary = {"room":worker._room_id, "pid":OS.get_process_id(), "instance_id":worker._control.instance_id, "authority_host_mode":"lan", "kind":"lan_restore_refused"}
	if ConsoleChannel.write_json(path, receipt) != OK:
		push_error("无法发布 LAN 恢复失败回执；结果未知")

static func close_after_supervisor_loss(worker) -> void:
	# 与既有控制入口使用相同忙状态门禁；不能在恢复/开局/归档中截断保存。
	if not worker._supervisor_close_attempted:
		if worker.session._restore_in_progress or worker.session._begin_in_progress or worker.session.match_authority._archive_pulse_running or worker.session.room.phase == "restoring": return
		worker._supervisor_close_attempted = true
		print("SERVER_ROOM_SUPERVISOR_LOST ", worker._room_id)
		worker._supervisor_loss_result = worker._control.prepare_close(false)
		worker._supervisor_loss_result.merge({"room":worker._room_id,"pid":OS.get_process_id(),"instance":worker._control.instance_id,"authority_host_mode":worker._authority_host_mode,"reason":"supervisor_timeout"},true)
	# 原样发布真实保存结果；该诊断不是任何管理请求的成功回执。
	if worker._supervisor_loss_result.is_empty() or worker._supervisor_loss_published: return
	if ConsoleChannel.write_json(worker._directory.path_join("supervisor-loss.json"),worker._supervisor_loss_result) != OK: return
	worker._supervisor_loss_published = true
	if ConsoleChannel.saved_close_receipt(worker._supervisor_loss_result):
		worker.get_tree().quit(0)

static func authenticated_recovery_ready(worker) -> bool:
	return worker._lan_identity_bridge != null and worker.session.authenticated_crash_recovery_ready()

static func try_restore_match(worker) -> void:
	worker._recovery_attempted = true
	# 模式禁令由真实连接认证守卫替代，不信任恢复票据自报或 connected 标志。
	if worker._authority_host_mode in ["lan", "p2p"] and not worker._authenticated_recovery_ready():
		worker._recovery_attempted = false
		return
	for player_id in worker.session._recovery_bindings:
		var member_id:int = int(worker.session._recovery_bindings[player_id])
		if member_id > 0 and (not worker.session.room.members.has(member_id) or not worker.session.room.members[member_id].connected):
			worker._recovery_attempted = false
			return
	if not RecoveryPaths.same(worker.session.archive_root, worker._directory.path_join("matches")) or not RecoveryPaths.checked(worker._directory, worker.session.archive_root):
		push_error("恢复存档根越过房间边界或包含链接；原档保留")
		return
	# 同步准备也可能触发 transport 回调；复用业务守卫，不运行 session.poll。
	if worker.session._restore_in_progress or worker.session._restore_failed_closed: return
	worker.session._restore_in_progress = true
	var snapshot:String = worker._prepare_recovery_snapshot()
	worker.session._restore_in_progress = false
	if snapshot.is_empty(): return
	if OS.get_environment("FD_RECOVERY_DIAGNOSTICS") == "1": print("RECOVERY_STAGE replay_begin ", Time.get_ticks_msec())
	var origin:Dictionary = take_origin(worker, snapshot)
	var ok:bool = await worker.session.restore_crashed_match(snapshot)
	if ok: worker.session.match_authority.restored_source_claim = origin
	if OS.get_environment("FD_RECOVERY_DIAGNOSTICS") == "1": print("RECOVERY_STAGE replay_return ", Time.get_ticks_msec(), " ", ok)
	if not ok:
		if worker.session._restore_failed_closed:
			worker._fail("存档恢复失败关闭：" + worker.session.error)
		else:
			push_error("存档恢复失败：" + worker.session.error)

static func prepare_recovery_snapshot(worker) -> String:
	var files:Array = []
	maintain_copy_transport(worker)
	var maintain:Callable = func(): maintain_copy_transport(worker)
	if not RecoveryPaths.tree(worker._directory, worker.session.archive_root, [20000], 0, maintain):
		push_error("恢复存档包含不安全路径；原档保留")
		return ""
	for name in DirAccess.get_files_at(worker.session.archive_root):
		maintain_copy_transport(worker)
		if name.get_extension() != worker.ARCHIVE_EXTENSION: continue
		var candidate:String = worker.session.archive_root.path_join(name)
		if FileAccess.file_exists(candidate + ".restore-pending") or DirAccess.dir_exists_absolute(candidate + ".restore-pending"):
			continue
		if RecoveryPaths.component(name) and RecoveryPaths.checked(worker.session.archive_root, candidate):
			files.append(name)
	if files.is_empty():
		push_error("存档恢复缺少可读存档文件")
		return ""
	# 文件名以开局时间开头，排序取最新一份。
	files.sort()
	var source:String = worker.session.archive_root.path_join(files.back())
	# replay 的恢复/续写只接触本实例副本，不得截断或追加原始崩溃档。
	var snapshot:String = worker._directory.path_join("restore-" + worker._control.instance_id + "." + worker.ARCHIVE_EXTENSION)
	if OS.get_environment("FD_RECOVERY_DIAGNOSTICS") == "1": print("RECOVERY_STAGE copy_begin ", Time.get_ticks_msec())
	if not worker._copy_recovery_archive(source, snapshot):
		push_error("恢复副本建立失败；原档保留")
		return ""
	return snapshot

static func prepare_manual_restore_snapshot(worker, source:String, archive_id:String) -> String:
	if not worker.session._restore_in_progress or not ConsoleChannel.valid_id(archive_id): return ""
	if source.get_extension() != worker.ARCHIVE_EXTENSION or not RecoveryPaths.checked(source.get_base_dir(),source): return ""
	worker._copy_source_root = source.get_base_dir()
	var snapshot:String = worker._directory.path_join("restore-"+worker._control.instance_id+"-"+archive_id+"."+worker.ARCHIVE_EXTENSION)
	var ok:bool = worker._copy_recovery_archive(source,snapshot)
	worker._copy_source_root = ""
	return snapshot if ok else ""

static func restore_manual_match(worker, snapshot:String) -> bool:
	# 不关闭真人连接；事务审计只在内存，没有要让出的写入器（D90.19-25）。
	var origin:Dictionary = take_origin(worker, snapshot)
	var ok:bool = await preload("res://server/scripts/archive_restore_content.gd").restore(worker.session,snapshot,worker._directory)
	if ok: worker.session.match_authority.restored_source_claim = origin
	return ok

static func take_origin(worker, snapshot:String) -> Dictionary:
	var result:Dictionary = worker._copied_origin if RecoveryPaths.same(snapshot,worker._origin_snapshot) else {}
	worker._origin_snapshot = ""
	worker._copied_origin = {}
	return result

static func copy_source_checked(worker, path:String) -> bool:
	return RecoveryPaths.checked(worker._directory,path) if worker._copy_source_root.is_empty() else RecoveryPaths.checked(worker._copy_source_root,path)

static func maintain_copy_transport(worker) -> void:
	if not worker.session._restore_in_progress or worker.session._restore_failed_closed: return
	# 仅底层 ENet/传输保活；_send/_receive 的恢复守卫拒绝业务。
	worker.session.transport.poll()

## 存档是单个文件（D90.19-35）：复制一份到实例目录，复用逐块哈希校验的单文件复制；目标已存在不覆盖。
static func copy_recovery_archive(worker, source:String, destination:String) -> bool:
	worker._copied_origin = {}
	worker._origin_snapshot = ""
	maintain_copy_transport(worker)
	if not copy_source_checked(worker, source) or not FileAccess.file_exists(source) or not RecoveryPaths.checked(worker._directory, destination, true) or DirAccess.dir_exists_absolute(destination) or FileAccess.file_exists(destination): return false
	return copy_recovery_file(worker, source, destination, [1, 0]) and copy_source_checked(worker, source) and RecoveryPaths.checked(worker._directory, destination)

const ArchiveGuard = preload("res://scripts/io/archive_read_guard.gd")

static func copy_recovery_file(worker, original:String, target:String, budget:Array) -> bool:
	var lease := ArchiveGuard.new()
	var input = lease.stream(original)
	if input == null: return false
	var length:int = input.get_length()
	if length > worker.recovery_copy_max_file_bytes or length > worker.recovery_copy_max_bytes - budget[1]:
		input.close()
		return false
	if not RecoveryPaths.checked(worker._directory, target, true):
		input.close()
		return false
	var output := FileAccess.open(target, FileAccess.WRITE)
	if output == null:
		input.close()
		return false
	var hash := HashingContext.new()
	var ok:bool = hash.start(HashingContext.HASH_SHA256) == OK
	var copied:int = 0
	while ok and copied < length:
		maintain_copy_transport(worker)
		var requested:int = mini(worker.RECOVERY_COPY_CHUNK_BYTES, length - copied)
		var bytes:PackedByteArray = input.get_buffer(requested)
		ok = bytes.size() == requested and input.get_error() == OK and hash.update(bytes) == OK
		if not ok: break
		output.store_buffer(bytes)
		ok = output.get_error() == OK
		copied += bytes.size()
	ok = ok and input.get_length() == length and ArchiveGuard.verified(input)
	input.close()
	output.flush()
	ok = ok and output.get_error() == OK
	output.close()
	if not ok: return false
	var digest:String = hash.finish().hex_encode()
	# 独立重读源与目标，保持旧的双向 SHA256 校验；哈希阶段同样分块保活。
	if recovery_file_digest(worker, original, length, lease) != digest or recovery_file_digest(worker, target, length) != digest: return false
	var origin:Dictionary = preload("res://scripts/match/managed_archive_claim.gd").recognize(original,digest)
	if OS.get_name() == "macOS" and not lease.verify_read(): return false
	worker._copied_origin = origin
	worker._origin_snapshot = target
	budget[1] += length
	return true

static func recovery_file_digest(worker, path:String, length:int, lease = null) -> String:
	maintain_copy_transport(worker)
	if not RecoveryPaths.checked(worker._directory, path) and not copy_source_checked(worker, path): return ""
	if lease == null: lease = ArchiveGuard.new()
	var input = lease.stream(path)
	if input == null: return ""
	var hash := HashingContext.new()
	var ok:bool = input.get_length() == length and hash.start(HashingContext.HASH_SHA256) == OK
	var read:int = 0
	while ok and read < length:
		maintain_copy_transport(worker)
		var requested:int = mini(worker.RECOVERY_COPY_CHUNK_BYTES, length - read)
		var bytes:PackedByteArray = input.get_buffer(requested)
		ok = bytes.size() == requested and input.get_error() == OK and hash.update(bytes) == OK
		read += bytes.size()
	ok = ok and input.get_length() == length and ArchiveGuard.verified(input)
	input.close()
	if not ok or (not RecoveryPaths.checked(worker._directory, path) and not copy_source_checked(worker, path)): return ""
	return hash.finish().hex_encode()
