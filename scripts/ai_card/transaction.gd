extends RefCounted

const Paths = preload("res://scripts/ai_card/resource_paths.gd")

const ROOT := "user://ai_card_authoring"
var _lock := ProjectSettings.globalize_path(ROOT + "/publish.lock")

func _directory(request_id: String) -> String:
	return ProjectSettings.globalize_path(ROOT + "/transactions").path_join(request_id.sha256_text())

func lookup(request_id: String, fingerprint: String) -> Dictionary:
	var dir := _directory(request_id)
	var path := dir.path_join("result.json")
	if not _safe(path): return _fail("unsafe_path", "发布记录路径异常")
	if not DirAccess.dir_exists_absolute(dir): return {}
	if FileAccess.file_exists(path):
		var record = JSON.parse_string(FileAccess.get_file_as_string(path))
		if record is Dictionary and record.get("result") is Dictionary and record.result.get("ok") is bool and record.result.get("code") is String and record.result.get("message") is String:
			if record.get("fingerprint") != fingerprint: return _fail("request_conflict", "请求与已记录的内容不一致")
			return {"ok":record.result.ok, "code":record.result.code, "message":record.result.message}
	return _fail("pending", "发布尚未完成，请检查恢复记录")

func commit(request_id: String, fingerprint: String, recheck: Callable) -> Dictionary:
	if request_id.is_empty() or fingerprint.is_empty(): return _fail("invalid_request", "缺少发布标识或确认内容")
	var previous := lookup(request_id, fingerprint)
	if not previous.is_empty(): return previous
	var owner := _lock.path_join("owner.json")
	if not _prepare(_lock) or DirAccess.make_dir_absolute(_lock) != OK:
		return _fail("write_conflict", "卡库正在发布，请稍后重试")
	var result := _fail("lock_failed", "无法记录发布锁")
	if _write(owner, JSON.stringify({"pid":OS.get_process_id()})):
		result = _locked(request_id, fingerprint, recheck)
		DirAccess.remove_absolute(owner)
	DirAccess.remove_absolute(_lock)
	return result

func _locked(request_id: String, fingerprint: String, recheck: Callable) -> Dictionary:
	var previous := lookup(request_id, fingerprint)
	if not previous.is_empty(): return previous
	var dir := _directory(request_id)
	if not _prepare(dir) or DirAccess.make_dir_absolute(dir) != OK:
		return _fail("stage_failed", "无法建立发布记录")
	var plan: Dictionary = recheck.call()
	var result: Dictionary
	if not plan.ok:
		result = _fail(plan.code, plan.message)
	elif plan.fingerprint != fingerprint:
		result = _fail("stale_preview", "确认内容已改变，请重新预览")
	else:
		result = _publish(dir, plan)
	var path := dir.path_join("result.json")
	if not _write(path + ".tmp", JSON.stringify({"fingerprint":fingerprint,"result":result})) or DirAccess.rename_absolute(path + ".tmp", path) != OK:
		return _fail("pending", "无法记录发布结果，请检查恢复记录")
	return result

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
	var manifest := {"fingerprint":plan.fingerprint, "files":files}
	if not _write(dir.path_join("manifest.json"), JSON.stringify(manifest)):
		return _fail("stage_failed", "无法保存发布清单")
	for asset in plan.assets:
		if not _matches(asset.source, asset.hash): return _fail("stale_image", "源图片已变化，请重新预览")
	for item in files:
		if not _unchanged(item): return _fail("target_conflict", "目标已变化，请重新预览")
	if plan.has("ready") and not plan.ready.call(): return _fail("cancelled", "请求已取消或序号已变化，请重新审阅")
	for item in files:
		if item.before == item.after: continue
		var stage := dir.path_join(item.stage)
		if not _matches(stage, item.after) or not _install(stage, item):
			return _fail("write_failed", "文件写入失败，请检查恢复记录")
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
