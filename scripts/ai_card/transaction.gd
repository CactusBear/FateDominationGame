extends RefCounted

const Paths = preload("res://scripts/ai_card/resource_paths.gd")
const Catalog = preload("res://scripts/ai_card/catalog.gd")
const Journal = preload("res://scripts/ai_card/transaction_journal.gd")

var _root := Paths.authoring_root()
var _lock := _root.path_join("publish.lock")
var _records := _root.path_join("transactions" if Catalog.isolated() else "transactions-live")

func _directory(request_id: String) -> String:
	return _records.path_join(request_id.sha256_text())

func result_for(request_id: String) -> Dictionary:
	return _query(request_id, "", false)

func lookup(request_id: String, fingerprint: String) -> Dictionary:
	return _query(request_id, fingerprint, true)

func _query(request_id: String, fingerprint: String, verify: bool) -> Dictionary:
	var dir := _directory(request_id)
	var path := dir.path_join("result.json")
	if not _safe(path): return _fail("unsafe_path", "发布记录路径异常")
	if not DirAccess.dir_exists_absolute(dir): return {}
	if FileAccess.file_exists(path):
		var record := _read_record(path)
		if _complete(record):
			if verify and record.get("fingerprint") != fingerprint: return _fail("request_conflict", "请求与已记录的内容不一致")
			return {"ok":record.result.ok, "code":record.result.code, "message":record.result.message}
	return _fail("pending", "发布尚未完成，请检查恢复记录")

func commit(request_id: String, fingerprint: String, recheck: Callable) -> Dictionary:
	if request_id.is_empty() or fingerprint.is_empty(): return _fail("invalid_request", "缺少发布标识或确认内容")
	var previous := lookup(request_id, fingerprint)
	if not previous.is_empty() and previous.code != "pending": return previous
	return _exclusive(request_id, fingerprint, recheck)

func recover() -> Dictionary:
	return _exclusive("", "", Callable())

func _exclusive(request_id: String, fingerprint: String, recheck: Callable) -> Dictionary:
	# 锁是目录。用其下的文件路径检查，已存在的锁交给 _acquire 判断持有者。
	if not _safe(_lock.path_join("probe")):
		var link := _first_link(_lock)
		if not link.is_empty():
			return _fail("unsafe_path", "发布锁路径经过目录联接/符号链接：%s。AI 制卡安全检查禁止写入经过链接的目录，请先改用真实目录。" % link)
		return _fail("unsafe_path", "发布锁路径安全检查未通过：%s" % _lock)
	var owner := _acquire()
	if owner.is_empty():
		return _fail("write_conflict", "卡库正在发布，请稍后重试")
	var result := _recover_all()
	if result.ok and request_id != "":
		result = _locked(request_id, fingerprint, recheck)
	DirAccess.remove_absolute(owner)
	DirAccess.remove_absolute(_lock)
	return result

## 先写好持有者再原子移入锁目录。回收时只删除观测到的失主文件，避免误删新锁。
func _acquire() -> String:
	if DirAccess.dir_exists_absolute(_lock):
		if not _safe(_lock.path_join("probe")): return ""
		var owners := DirAccess.get_files_at(_lock)
		if owners.size() > 1: return ""
		if not owners.is_empty():
			var name := owners[0]
			if name != "owner.json" and not name.ends_with(".owner"): return ""
			var previous := _lock.path_join(name)
			var record := _read_record(previous)
			if typeof(record.get("pid")) not in [TYPE_INT, TYPE_FLOAT]: return ""
			var pid := int(record.pid)
			if pid <= 0 or OS.is_process_running(pid) or DirAccess.remove_absolute(previous) != OK: return ""
		if DirAccess.remove_absolute(_lock) != OK: return ""
	var token := Crypto.new().generate_random_bytes(16).hex_encode()
	var candidate := _lock + "." + token
	var name := token + ".owner"
	var file := candidate.path_join(name)
	if not _write(file, JSON.stringify({"pid":OS.get_process_id()})): return ""
	if not DirAccess.dir_exists_absolute(_lock) and DirAccess.rename_absolute(candidate, _lock) == OK:
		return _lock.path_join(name)
	DirAccess.remove_absolute(file)
	DirAccess.remove_absolute(candidate)
	return ""

func _read_record(path: String) -> Dictionary:
	if not _safe(path) or not FileAccess.file_exists(path): return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}

func _complete(record: Dictionary) -> bool:
	if not record.get("fingerprint") is String or not record.get("result") is Dictionary: return false
	var result: Dictionary = record.result
	return result.get("ok") is bool and result.get("code") is String and result.get("message") is String

func _recover_all() -> Dictionary:
	var status := {"ok":true,"code":"recovered","message":"已核对发布记录","recovered":0}
	if not _safe(_records.path_join("probe")): return _conflict()
	if not DirAccess.dir_exists_absolute(_records): return status
	var records := DirAccess.open(_records)
	if records == null: return _conflict()
	for key in records.get_directories():
		if key.length() != 64 or not key.is_valid_hex_number(false): continue
		var dir := _records.path_join(key)
		var path := dir.path_join("result.json")
		if not _safe(path): return _conflict()
		if FileAccess.file_exists(path):
			if not _complete(_read_record(path)): return _conflict()
			continue
		var request := _read_record(dir.path_join("request.json"))
		if request.is_empty(): request = _read_record(dir.path_join("manifest.json"))
		if not request.get("fingerprint", "") is String: return _conflict()
		if not Journal.new().rollback(self, dir): return _conflict()
		var result := _fail("rolled_back", "上次发布中断，已撤回，请重新审阅")
		if not _finish(dir, request.get("fingerprint", ""), result): return _conflict()
		status.recovered += 1
	return status

func _locked(request_id: String, fingerprint: String, recheck: Callable) -> Dictionary:
	var previous := lookup(request_id, fingerprint)
	if not previous.is_empty(): return previous
	var dir := _directory(request_id)
	if not _prepare(dir) or DirAccess.make_dir_absolute(dir) != OK:
		return _fail("stage_failed", "无法建立发布记录")
	if not _write(dir.path_join("request.json"), JSON.stringify({"fingerprint":fingerprint})):
		return _fail("stage_failed", "无法记录请求")
	var plan: Dictionary = recheck.call()
	var result: Dictionary
	if not plan.ok:
		result = _fail(plan.code, plan.message)
	elif plan.fingerprint != fingerprint:
		result = _fail("stale_preview", "确认内容已改变，请重新预览")
	else:
		result = _publish(dir, plan)
	if result.ok and not _permitted(plan): result = _fail("cancelled", "发布已取消，已撤回本次写入")
	if result.ok and _finish(dir, fingerprint, result): return result
	if not Journal.new().rollback(self, dir): return _conflict()
	if result.code in ["write_failed", "readback_failed"]: result.message = "发布失败，已撤回本次写入，请重新审阅。"
	if result.ok: result = _fail("rolled_back", "发布结果无法保存，已撤回")
	if not _finish(dir, fingerprint, result): return _fail("pending", "无法记录发布结果，请检查恢复记录")
	return result

func _conflict() -> Dictionary:
	return _fail("recovery_conflict", "发布记录损坏、目标已被外部修改或无法还原，已停止写入。请人工核对卡库和恢复副本。")

func _finish(dir: String, fingerprint: String, result: Dictionary) -> bool:
	return _record(dir.path_join("result.json"), JSON.stringify({"fingerprint":fingerprint,"result":result}))

func _record(path: String, text: String) -> bool:
	var temp := path + Crypto.new().generate_random_bytes(8).hex_encode() + ".tmp"
	return _write(temp, text) and _safe(path) and DirAccess.rename_absolute(temp, path) == OK

func _permitted(plan: Dictionary) -> bool:
	return not plan.has("permitted") or plan.permitted.call()

func _publish(dir: String, plan: Dictionary) -> Dictionary:
	var preview: Dictionary = plan.preview
	var text: String = preview.text
	var original: String = preview.base.version if preview.mode == "modify" else ""
	if preview.mode not in ["create", "save_as", "modify"] or not JSON.parse_string(text) is Dictionary:
		return _fail("invalid_card", "发布内容无效")
	if not _safe(plan.target) or not _write(dir.path_join("card.new"), text):
		return _fail("stage_failed", "无法暂存卡牌")
	if preview.mode == "modify":
		if not _copy(plan.target, dir.path_join("card.old"), original):
			return _fail("stale_base", "原卡已变化或无法备份，请重新比较")
	elif FileAccess.file_exists(plan.target):
		return _fail("target_conflict", "新卡目标已存在，请重新预览")
	var files := []
	for asset in plan.assets:
		var name := str(files.size()) + ".new"
		if not _safe(asset.target) or not _copy(asset.source, dir.path_join(name), asset.hash):
			return _fail("stale_image", "图片来源或目标已变化，请重新选择")
		var exists := FileAccess.file_exists(asset.target)
		if exists and not _matches(asset.target, asset.hash):
			return _fail("image_conflict", "目标图片已变化，请重新预览")
		files.append(_entry(asset.target, name, asset.hash if exists else "", asset.hash))
	files.append(_entry(plan.target, "card.new", original, text.sha256_text()))
	if not Journal.new().valid(files): return _fail("unsafe_path", "发布目标不属于当前卡库")
	var manifest := JSON.stringify({"fingerprint":plan.fingerprint, "files":files, "version":2})
	if not _write(dir.path_join("manifest.json"), manifest):
		return _fail("stage_failed", "无法保存发布清单")
	for asset in plan.assets:
		if not _matches(asset.source, asset.hash): return _fail("stale_image", "源图片已变化，请重新预览")
	for item in files:
		if not _unchanged(item): return _fail("target_conflict", "目标已变化，请重新预览")
	if plan.has("ready") and not plan.ready.call(): return _fail("cancelled", "请求已取消或序号已变化，请重新审阅")
	for item in files:
		if item.before == item.after: continue
		var stage := dir.path_join(item.stage)
		if not _record(stage + ".started", manifest.sha256_text()): return _fail("write_failed", "无法记录写入阶段")
		if not _prepare(item.target) or not _copy(stage, item.temp, item.after):
			return _fail("write_failed", "无法准备发布文件")
		if not _permitted(plan): return _fail("cancelled", "发布已取消，已撤回本次写入")
		if not _unchanged(item) or not _record(stage + ".moving", manifest.sha256_text()):
			return _fail("write_failed", "目标已变化或无法记录移入阶段")
		# 独占移入失败时保留临时文件，作为恢复时辨认外部同内容文件的依据。
		if not _move(item):
			_record(stage + ".skipped", manifest.sha256_text())
			return _fail("write_failed", "文件写入失败，请检查恢复记录")
		if FileAccess.file_exists(item.temp):
			if not _record(stage + ".installed", manifest.sha256_text()) or not _matches(item.temp, item.after) or DirAccess.remove_absolute(item.temp) != OK:
				return _fail("write_failed", "无法清理移入临时文件")
	for item in files:
		if not _matches(item.target, item.after): return _fail("readback_failed", "发布文件回读不一致")
	return {"ok":true, "code":"published", "message":"发布成功"}

func _entry(target: String, stage: String, before: String, after: String) -> Dictionary:
	return {"target":target, "stage":stage, "before":before, "after":after,
		"temp":target + "." + Crypto.new().generate_random_bytes(12).hex_encode() + ".pending"}

func _unchanged(item: Dictionary) -> bool:
	if item.before == "": return _safe(item.target) and not FileAccess.file_exists(item.target)
	return _matches(item.target, item.before)

func _copy(source: String, dest: String, digest: String) -> bool:
	if not _matches(source, digest) or not _safe(dest) or FileAccess.file_exists(dest): return false
	return DirAccess.copy_absolute(source, dest) == OK and _matches(dest, digest)

func _safe(path: String) -> bool:
	return not path.is_empty() and Paths.resolve(path.get_base_dir(), path.get_file()) == path

func _first_link(path: String) -> String:
	var norm := path.replace("\\", "/")
	var drive := "/" if norm.begins_with("/") and not norm.begins_with("//") else (norm.left(3) if norm.length() >= 3 and norm.substr(1, 2) == ":/" else "")
	if drive.is_empty(): return ""
	var parent := drive
	for part in norm.trim_prefix(drive).split("/"):
		if part.is_empty(): continue
		var dir := DirAccess.open(parent)
		if dir == null: return ""
		parent = parent.path_join(part)
		if dir.is_link(part): return parent
		if not dir.dir_exists(part): return ""
	return ""

func _matches(path: String, digest: String) -> bool:
	return _safe(path) and not digest.is_empty() and FileAccess.file_exists(path) and FileAccess.get_sha256(path) == digest

func _prepare(path: String) -> bool:
	if not _safe(path): return false
	var dir := path.get_base_dir()
	return (DirAccess.make_dir_recursive_absolute(dir) == OK or DirAccess.dir_exists_absolute(dir)) and _safe(path)

func _write(path: String, text: String) -> bool:
	if not _prepare(path) or FileAccess.file_exists(path): return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	var written := file.store_string(text)
	file.close()
	return written and _matches(path, text.sha256_text())

func _install(stage: String, item: Dictionary) -> bool:
	if not _prepare(item.target) or not _copy(stage, item.temp, item.after): return false
	var installed := _unchanged(item) and _move(item)
	if _matches(item.temp, item.after): DirAccess.remove_absolute(item.temp)
	return installed

func _move(item: Dictionary) -> bool:
	# Godot 的 rename 可覆盖目标。用系统提供的独占创建，路径只作为数据传入。
	if OS.get_name() == "Windows":
		var command := "$ErrorActionPreference='Stop';$s=%s;$t=%s;" % [_argument(item.temp), _argument(item.target)]
		command += "$p=$s;while ($p){if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint){exit 1};$p=[IO.Path]::GetDirectoryName($p)};"
		command += "if ((Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash -ne %s){exit 1};" % _argument(item.after)
		if item.before == "":
			command += "[IO.File]::Move($s,$t)"
		else:
			# 在子进程启动之后复核原文，避免等待启动时覆盖其他编辑器保存的文件。
			command += "if ([IO.File]::GetAttributes($t) -band [IO.FileAttributes]::ReparsePoint){exit 1};"
			command += "if ((Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash -ne %s){exit 1};" % _argument(item.before)
			command += "[IO.File]::Replace($s,$t,[System.Management.Automation.Language.NullString]::Value)"
		var exe := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
		return OS.execute(exe, ["-NoProfile", "-NonInteractive", "-Command", command]) == 0
	if item.before == "": return OS.execute("/bin/ln", [item.temp, item.target]) == 0
	return DirAccess.rename_absolute(item.temp, item.target) == OK

func _argument(path: String) -> String:
	return "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))" % Marshalls.raw_to_base64(path.to_utf8_buffer())

func _fail(code: String, message: String) -> Dictionary:
	return {"ok":false, "code":code, "message":message}
