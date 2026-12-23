class_name AiCardBaseline
extends Node

## AI 制卡 01 的无界面只读基线。
## 只读取 JsonMaker 现有目录、校验器和编解码器，不调用 LoadGame。

const Maker := preload("res://json_maker/json_maker.gd")
const Codec := preload("res://json_maker/json_codec.gd")
const Cache := preload("res://scripts/net/content/content_cache.gd")

const ARGUMENT := "--ai-card-baseline"
const DEFAULT_REPORT := "user://ai_card_authoring/baseline.json"
const DATA_ROOT := "res://data"
const TAG_LIST := "res://data/tag_list.json"
const STORED_JSONS := "user://game_data/stored_jsons.dat"

var _finished := false

func _ready() -> void:
	call_deferred("run")

func run() -> void:
	if _finished:
		return
	_finished = true
	var report := build_report()
	var output := _argument_value("--ai-card-baseline-report", DEFAULT_REPORT)
	_write_report(output, report)
	print(JSON.stringify(report, "\t"))
	get_tree().quit(0 if bool(report.get("ok", false)) else 1)

func build_report() -> Dictionary:
	var maker := Maker.new()
	# 显式预热动态候选，保证报告能发现候选源缺失而不是只报告文件校验。
	var candidate_counts := {}
	for kind in ["servant_class", "magic_source", "card_tag", "attributes", "time_points", "time_point", "attribute"]:
		candidate_counts[kind] = _count_groups(maker.kind_choices(kind))
	candidate_counts["library_name"] = _count_groups(maker.library_name_groups())
	var files:Array = []
	var results:Array = []
	var kind_counts := {}
	for kind in maker.file_kinds():
		var kind_id := str(kind.id)
		var found:Array = maker.list_files(kind_id)
		kind_counts[kind_id] = found.size()
		for item in found:
			files.append({"path": str(item.path), "kind": kind_id})
	files.sort_custom(func(a, b): return str(a.path) < str(b.path))

	var codec := Codec.new(maker.container_params(), maker.option_params())
	var errors:Array = []
	var warnings:Array = []
	var normalized:Array = []
	var decoded_scripts := 0
	var decoded_blocks := 0
	for item in files:
		var path := str(item.path)
		var data = maker.read_json(path)
		var row := {"path": path, "kind": str(item.kind), "ok": true,
			"errors": [], "warnings": [], "normalized": [], "scripts": 0, "blocks": 0}
		if not data is Dictionary:
			row.ok = false
			row.errors.append("无法读取或解析 JSON")
			results.append(row)
			errors.append({"path": path, "message": "无法读取或解析 JSON"})
			continue
		var check:Dictionary = maker.lobby_precheck(data, str(item.kind), path)
		row.errors = check.get("errors", []).duplicate()
		row.warnings = check.get("warnings", []).duplicate()
		row.ok = bool(check.get("ok", false))
		_collect_codec_results(data, codec, row)
		decoded_scripts += int(row.scripts)
		decoded_blocks += int(row.blocks)
		for message in row.errors:
			errors.append({"path": path, "message": str(message)})
		for message in row.warnings:
			warnings.append({"path": path, "message": str(message)})
		for diff in row.normalized:
			normalized.append({"path": path, "location": diff})
		results.append(row)

	var fingerprints := _fingerprints(files)
	var report := {
		"format": 1,
		"ok": errors.is_empty(),
		"read_only": true,
		"data_root": DATA_ROOT,
		"file_count": files.size(),
		"kind_counts": kind_counts,
		"script_count": decoded_scripts,
		"block_count": decoded_blocks,
		"candidate_counts": candidate_counts,
		"error_count": errors.size(),
		"warning_count": warnings.size(),
		"normalized_count": normalized.size(),
		"errors": errors,
		"warnings": warnings,
		"normalized": normalized,
		"files": results,
		"fingerprints": fingerprints,
		"side_effect_targets": {
			"tag_list": TAG_LIST,
			"stored_jsons": STORED_JSONS,
			"tag_list_present": FileAccess.file_exists(TAG_LIST),
			"stored_jsons_present": FileAccess.file_exists(STORED_JSONS),
		},
	}
	return report

func _count_groups(groups:Array) -> int:
	var count := 0
	for group in groups:
		if group is Dictionary and group.get("items") is Array:
			count += group.items.size()
		elif group is Dictionary and group.has("v"):
			count += 1
		elif group is Array:
			count += _count_groups(group)
	return count

func _collect_codec_results(value, codec:Codec, row:Dictionary, location := "") -> void:
	if value is Dictionary:
		for key in value:
			_collect_codec_results(value[key], codec, row, location + "/" + str(key))
		return
	if not value is Array:
		return
	var has_block: bool = false
	for candidate in value:
		if candidate is Dictionary and candidate.has("func_name"):
			has_block = true
			break
	if has_block and not value.is_empty():
		var decoded:Array = codec.decode_list(value)
		var encoded:Array = codec.encode_effect_list(decoded)
		row.scripts = int(row.scripts) + 1
		row.blocks = int(row.blocks) + value.size()
		if not Codec.same(encoded, value):
			row.normalized.append(location if location != "" else "/")
	for index in value.size():
		_collect_codec_results(value[index], codec, row, location + "/" + str(index))

func _fingerprints(files:Array) -> Dictionary:
	var entries:Array = []
	for item in files:
		var path := str(item.path)
		entries.append({"path": path, "sha256": FileAccess.get_sha256(path)})
	if FileAccess.file_exists(TAG_LIST):
		entries.append({"path": TAG_LIST, "sha256": FileAccess.get_sha256(TAG_LIST)})
	var cache := ""
	if FileAccess.file_exists(STORED_JSONS):
		cache = FileAccess.get_sha256(STORED_JSONS)
	return {"data": entries, "stored_jsons": cache, "manifest_sha256": Cache.digest(var_to_bytes(entries))}

func _argument_value(name:String, fallback:String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return str(args[index + 1]) if index >= 0 and index + 1 < args.size() else fallback

func _write_report(path:String, report:Dictionary) -> void:
	var folder := path.get_base_dir()
	if folder != "":
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("无法写入 AI 制卡基线报告：" + path)
		return
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
