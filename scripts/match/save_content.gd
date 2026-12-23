class_name MatchSaveContent
extends RefCounted

## 卡牌数据快照（D90.19-12/-18/-19）：列清单、取 json 全文、按内容哈希装进缓存目录、与本地数据比对。
## 只管目录与字节，不认识存档文件排布，也不决定缓存何时删除（由缓存登记负责）。
## 枚举口径与 MatchReplay 原 _files 一致：跳过点号开头的目录与文件、*.import、tag_list.json（加载器运行时生成）。
const SaveFile = preload("res://scripts/match/save_file.gd")
const GENERATED_FILES:Array = ["tag_list.json"]

## 仅新局检查即将封存的字节，旧档仍按既有准入规则恢复。
static func for_match(root:String, maintenance:Callable) -> Dictionary:
	var result := collect(root, maintenance)
	if result.ok:
		result.error = preload("res://scripts/system/map_card_references.gd").check_snapshot(result.jsons)
		result.ok = result.error.is_empty()
	return result

## 列出数据根下全部文件：manifest＝{相对路径: sha256}（存档头 data 同形），jsons＝{相对路径: 字节}（仅 .json）。
## 数据根不存在或读不了任何一个文件都算失败，并点名该文件（D90.19-24）。
static func collect(root:String, maintenance:Callable = Callable()) -> Dictionary:
	var result:Dictionary = {"ok":false, "error":"", "manifest":{}, "jsons":{}}
	if not DirAccess.dir_exists_absolute(root):
		result.error = "数据目录不存在: " + root
		return result
	var listing:Dictionary = list_files(root, maintenance)
	if not listing.ok:
		result.error = listing.error
		return result
	for relative in listing.files:
		if maintenance.is_valid() and maintenance.call() == false:
			result.error = "维护回调取消数据收集"
			return result
		var bytes:PackedByteArray = FileAccess.get_file_as_bytes(root.path_join(relative))
		var open_error:Error = FileAccess.get_open_error()
		if open_error != OK:
			result.error = "无法读取数据文件: " + relative
			return result
		result.manifest[relative] = digest_hex(bytes)
		if is_json(relative): result.jsons[relative] = bytes
	result.ok = true
	return result

## 只列文件，不读内容；排序后返回相对路径。
static func list_files(root:String, maintenance:Callable = Callable()) -> Dictionary:
	var result:Dictionary = {"ok":true, "error":"", "files":[]}
	_walk(root, "", result, maintenance)
	if result.ok: result.files.sort()
	return result

static func _walk(root:String, relative:String, result:Dictionary, maintenance:Callable) -> void:
	if maintenance.is_valid() and maintenance.call() == false:
		result.ok = false
		result.error = "维护回调取消数据枚举"
		return
	var dir := DirAccess.open(root.path_join(relative) if not relative.is_empty() else root)
	if dir == null:
		result.ok = false
		result.error = "无法枚举数据目录: " + (relative if not relative.is_empty() else root)
		return
	dir.include_hidden = false
	for folder in dir.get_directories():
		if folder.begins_with("."): continue
		_walk(root, relative.path_join(folder) if not relative.is_empty() else folder, result, maintenance)
		if not result.ok: return
	for file in dir.get_files():
		if file.begins_with(".") or file.ends_with(".import") or file in GENERATED_FILES: continue
		result.files.append(relative.path_join(file) if not relative.is_empty() else file)

## 一组 json 的内容身份：按相对路径排序后，把「路径 + 字节哈希」逐项串起来求哈希。
## 路径参与计算：同样内容放在不同文件夹算不同数据（D90.19-13 重名按路径判）。
static func content_id(jsons:Dictionary) -> String:
	var names:Array = jsons.keys()
	names.sort()
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	for name in names:
		context.update((str(name) + "\n" + digest_hex(jsons[name]) + "\n").to_utf8_buffer())
	# 空表也能得到确定的身份（不 update 直接 finish）。
	return context.finish().hex_encode()

## 把 json 装进 cache_root/<内容身份>/；已存在则逐个核对后复用，被改过就拒绝（不覆盖、不修复）。
## 先写到同级临时目录、读回核对，再整体改名发布，半成品不会被当成可用缓存。
static func install(jsons:Dictionary, cache_root:String, maintenance:Callable = Callable()) -> Dictionary:
	var result:Dictionary = {"ok":false, "error":"", "dir":"", "id":"", "reused":false}
	if cache_root.is_empty():
		result.error = "缓存根目录为空"
		return result
	for name in jsons:
		if not name is String or not safe_relative(name) or not is_json(name):
			result.error = "缓存文件名无效: " + str(name)
			return result
		if not jsons[name] is PackedByteArray:
			result.error = "缓存文件内容类型无效: " + name
			return result
	var id:String = content_id(jsons)
	var target:String = cache_root.path_join(id)
	result.id = id
	result.dir = target
	if DirAccess.dir_exists_absolute(target):
		var reason:String = verify(jsons, target, maintenance)
		if not reason.is_empty():
			result.error = "缓存目录内容被改动，拒绝复用: " + reason
			return result
		result.reused = true
		result.ok = true
		return result
	if FileAccess.file_exists(target):
		result.error = "缓存目标被同名文件占用: " + target
		return result
	var staging:String = target + ".building-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if DirAccess.make_dir_recursive_absolute(staging) != OK:
		result.error = "无法建立缓存临时目录"
		return result
	for name in jsons:
		if maintenance.is_valid() and maintenance.call() == false:
			result.error = "维护回调取消缓存写入"
			return result
		var destination:String = staging.path_join(name)
		if DirAccess.make_dir_recursive_absolute(destination.get_base_dir()) != OK:
			result.error = "无法建立缓存子目录: " + name
			return result
		var file := FileAccess.open(destination, FileAccess.WRITE)
		if file == null:
			result.error = "无法写入缓存文件: " + name
			return result
		file.store_buffer(jsons[name])
		var write_error:Error = file.get_error()
		file.close()
		if write_error != OK:
			result.error = "缓存文件写入失败: " + name
			return result
	var staged_reason:String = verify(jsons, staging, maintenance)
	if not staged_reason.is_empty():
		result.error = "缓存读回核对失败: " + staged_reason
		return result
	if DirAccess.rename_absolute(staging, target) != OK:
		# 并发安装同一内容时对方可能先发布；按已存在路径重新核对，不覆盖。
		if DirAccess.dir_exists_absolute(target) and verify(jsons, target, maintenance).is_empty():
			result.reused = true
			result.ok = true
			return result
		result.error = "无法发布缓存目录: " + target
		return result
	result.ok = true
	return result

## 核对目录里的 json 与给定字节完全一致，且没有多出来的数据文件；一致返回空串，否则返回原因。
## 只核对 json 与额外文件，不要求有图片（D90.19-28：图片在取图入口回落）。
static func verify(jsons:Dictionary, dir:String, maintenance:Callable = Callable()) -> String:
	var listing:Dictionary = list_files(dir, maintenance)
	if not listing.ok: return listing.error
	var expected:Array = jsons.keys()
	expected.sort()
	if listing.files != expected:
		for name in listing.files:
			if not jsons.has(name): return "多出文件 " + name
		for name in expected:
			if name not in listing.files: return "缺少文件 " + name
		return "文件列表不一致"
	for name in expected:
		if maintenance.is_valid() and maintenance.call() == false: return "维护回调取消缓存核对"
		var bytes:PackedByteArray = FileAccess.get_file_as_bytes(dir.path_join(name))
		if FileAccess.get_open_error() != OK: return "无法读取 " + name
		if bytes != jsons[name]: return "内容不同 " + name
	return ""

## 把清单与某个本地数据根比对：missing＝本地没有，different＝本地有但哈希不同。只读，不改本地。
static func compare(manifest:Dictionary, root:String, maintenance:Callable = Callable()) -> Dictionary:
	var result:Dictionary = {"ok":false, "error":"", "missing":[], "different":[]}
	var names:Array = manifest.keys()
	names.sort()
	for name in names:
		if maintenance.is_valid() and maintenance.call() == false:
			result.error = "维护回调取消数据比对"
			return result
		if not name is String or not safe_relative(name):
			result.error = "清单文件名无效: " + str(name)
			return result
		var path:String = root.path_join(name)
		if not FileAccess.file_exists(path):
			result.missing.append(name)
			continue
		var bytes:PackedByteArray = FileAccess.get_file_as_bytes(path)
		if FileAccess.get_open_error() != OK:
			result.error = "无法读取本地数据: " + name
			return result
		if digest_hex(bytes) != str(manifest[name]): result.different.append(name)
	result.ok = true
	return result

static func is_json(relative:String) -> bool:
	return relative.get_extension().to_lower() == "json"

## 相对路径安全检查：不能是绝对路径、不能含 . / .. / 空段 / 反斜杠 / 冒号。
## 与存档内文件名同一口径，复用 MatchSaveFile 的纯函数，不另写一份。
static func safe_relative(name:String) -> bool:
	return SaveFile.valid_name(name)

static func digest_hex(bytes:PackedByteArray) -> String:
	return SaveFile.digest_hex(bytes)
