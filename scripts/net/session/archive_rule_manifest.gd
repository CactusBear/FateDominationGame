extends RefCounted

## 恢复时规则必须与档内 JSON 完全相同；图片不在存档正文，继续遵守图片回落契约。
const Content = preload("res://scripts/match/save_content.gd")

static func matches_full_content(header:Dictionary, files:Array) -> bool:
	if files.is_empty() or not header.get("data") is Dictionary: return false
	var actual:Dictionary = {}
	for item in files:
		if not item is Dictionary or not item.get("path") is String or not item.get("hash") is String: return false
		if item.path.get_file() in Content.GENERATED_FILES: continue
		if actual.has(item.path): return false
		actual[item.path] = item.hash
	return not actual.is_empty() and actual == header.data

static func matches_header(header:Dictionary, files:Array, archive_files:Dictionary = {}) -> bool:
	if not header.get("data") is Dictionary: return false
	var expected:Dictionary = {}
	for path in header.data:
		if not path is String or not Content.safe_relative(path): return false
		if Content.is_json(path): expected[path] = header.data[path]
	var actual:Dictionary = {}
	for item in files:
		if not item is Dictionary or not item.get("path") is String or not item.get("hash") is String: return false
		if item.path.get_file() in Content.GENERATED_FILES: continue
		if Content.is_json(item.path):
			if actual.has(item.path): return false
			actual[item.path] = item.hash
	if expected.is_empty(): return false
	if expected == actual: return true
	# 批准目录可容纳多套卡池。仅忽略档内明确排除的卡，其他文件仍逐项核对。
	var choice = header.get("match_choice")
	if not choice is Dictionary or not choice.get("mode") is String: return false
	var mode = _document(archive_files, expected, "game_modes/%s.json" % choice.mode)
	if mode.get("id") != choice.mode or not mode.get("card_pool") is String or mode.card_pool == "all": return false
	var pool = _document(archive_files, expected, "card_pools/%s.json" % mode.card_pool)
	if pool.get("id") != mode.card_pool or not pool.get("cards") is Array: return false
	for path in actual.keys():
		if preload("res://scripts/system/map_card_references.gd").is_card(path) and path not in pool.cards: actual.erase(path)
	return expected == actual


static func _document(archive: Dictionary, hashes: Dictionary, path: String) -> Dictionary:
	var bytes = archive.get(MatchReplay.DATA_PREFIX + path)
	if not bytes is PackedByteArray or Content.digest_hex(bytes) != hashes.get(path): return {}
	var document = JSON.parse_string(bytes.get_string_from_utf8())
	return document if document is Dictionary else {}

