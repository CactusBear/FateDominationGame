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

static func matches_header(header:Dictionary, files:Array) -> bool:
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
	return not expected.is_empty() and expected == actual


