extends RefCounted

const Catalog = preload("res://scripts/ai_card/catalog.gd")
const Paths = preload("res://scripts/ai_card/resource_paths.gd")

## 日志可能来自旧版本或其他库。只根据当前 JsonMaker 配置决定可恢复的范围。
func valid(files: Array) -> bool:
	if files.is_empty() or not files.back() is Dictionary: return false
	var card = files.back().get("target")
	if not card is String or card.get_extension().to_lower() != "json": return false
	var maker = Catalog.Maker.new()
	Catalog.configure_library(maker)
	var belongs := false
	for kind in Catalog.Definitions.KINDS:
		if card == Catalog.Definitions.target(Catalog.data_root(), kind, card.get_file().get_basename()):
			return _valid_entries(files, card) and files.all(func(item): return item.stage == "card.new" or (kind == "map" and item.before == item.after))
	for kind in maker.file_kinds():
		var folder := ProjectSettings.globalize_path(LoadHelper.resolve_path(maker.schema.export_spec(kind.id).root)).trim_suffix("/")
		if card.begins_with(folder + "/") and Paths.resolve(folder, card.trim_prefix(folder + "/")) == card:
			belongs = true
			break
	if not belongs: return false
	return _valid_entries(files, card)

func _valid_entries(files:Array, card:String) -> bool:
	var seen := {}
	for i in files.size():
		var item = files[i]
		if not item is Dictionary: return false
		for field in ["target", "stage", "temp", "before", "after"]:
			if not item.get(field) is String: return false
		if not _hex(item.after, 64) or (item.before != "" and not _hex(item.before, 64)): return false
		var key: String = item.target.to_lower() if OS.get_name() == "Windows" else item.target
		if seen.has(key): return false
		seen[key] = true
		var token: String = item.temp.trim_prefix(item.target + ".").trim_suffix(".pending")
		if not _hex(token, 24) or item.temp != item.target + "." + token + ".pending": return false
		if i == files.size() - 1:
			if item.stage != "card.new": return false
			continue
		var ext: String = item.target.get_extension().to_lower()
		if ext == "json" or ext not in MatchDataCatalog.EXTENSIONS: return false
		if item.stage != str(i) + ".new" or item.before not in ["", item.after]: return false
		var base: String = card.get_base_dir()
		if not item.target.begins_with(base + "/") or Paths.resolve(base, item.target.trim_prefix(base + "/")) != item.target: return false
	return true

func _hex(value: String, length: int) -> bool:
	return value.length() == length and value.is_valid_hex_number(false) and not value.begins_with("-") and not value.begins_with("+")

## 每个 .started 标记在写入前持久化。先核对整批，再按逆序恢复，重启可重复执行。
func rollback(tx, dir: String) -> bool:
	var directory := DirAccess.open(dir)
	if directory == null: return false
	var markers := Array(directory.get_files()).filter(func(name): return name.ends_with(".started"))
	var path := dir.path_join("manifest.json")
	# 旧版隔离库无逐文件标记，只在没有请求记录且已经有清单时按旧版处理。
	var legacy := Catalog.isolated() and not FileAccess.file_exists(dir.path_join("request.json")) and FileAccess.file_exists(path)
	if markers.is_empty() and not legacy: return true
	if not tx._safe(path) or not FileAccess.file_exists(path): return false
	var text := FileAccess.get_file_as_string(path)
	var manifest = JSON.parse_string(text)
	if not manifest is Dictionary or not manifest.get("files") is Array or not valid(manifest.files): return false
	var undo := []
	var marker_digest := text.sha256_text().sha256_text()
	for item in manifest.files:
		var marker: String = item.stage + ".started"
		if not markers.has(marker):
			if not legacy or item.before == item.after: continue
		else:
			markers.erase(marker)
			if not tx._matches(dir.path_join(marker), marker_digest): return false
		if item.before == item.after or not tx._safe(item.temp): return false
		if manifest.get("version") == 2:
			var stage: String = dir.path_join(item.stage)
			var moving := FileAccess.file_exists(stage + ".moving")
			var skipped := FileAccess.file_exists(stage + ".skipped")
			var installed := FileAccess.file_exists(stage + ".installed")
			for suffix in [".moving", ".skipped", ".installed"]:
				if FileAccess.file_exists(stage + suffix) and not tx._matches(stage + suffix, marker_digest): return false
			# 先记录跳过再清除临时文件，防止恢复中断后误认已移入。
			if not moving or skipped or (FileAccess.file_exists(item.temp) and not installed and not FileAccess.file_exists(stage + ".undo")):
				if moving and not skipped and not tx._record(stage + ".skipped", text.sha256_text()): return false
				if not _quarantine(tx, dir, item): return false
				continue
		if not tx._unchanged(item) and not tx._matches(item.target, item.after): return false
		if item.before != "" and not tx._matches(dir.path_join("card.old"), item.before): return false
		undo.push_front(item)
	if not markers.is_empty(): return false
	for item in undo:
		if not _restore(tx, dir, item): return false
	return true

func _quarantine(tx, dir: String, item: Dictionary) -> bool:
	if FileAccess.file_exists(item.temp):
		# 拷贝失败可能只留下部分字节。移入事务目录保留现场，不覆盖已有文件。
		var partial := dir.path_join(item.stage + ".partial." + Crypto.new().generate_random_bytes(8).hex_encode())
		if not tx._safe(item.temp) or not tx._safe(partial): return false
		var digest := FileAccess.get_sha256(item.temp)
		if not tx._copy(item.temp, partial, digest) or not tx._matches(item.temp, digest): return false
		if DirAccess.remove_absolute(item.temp) != OK: return false
	return true

func _restore(tx, dir: String, item: Dictionary) -> bool:
	if not _quarantine(tx, dir, item): return false
	if tx._unchanged(item): return true
	if not tx._matches(item.target, item.after): return false
	if item.before == "":
		if DirAccess.remove_absolute(item.target) != OK: return false
	else:
		var undo := dir.path_join("card.new.undo")
		if not FileAccess.file_exists(undo) and not tx._record(undo, item.before): return false
		var reverse := item.duplicate()
		reverse.before = item.after
		reverse.after = item.before
		if not tx._install(dir.path_join("card.old"), reverse): return false
	return tx._unchanged(item)
