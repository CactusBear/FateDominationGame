class_name AiCardLoadCheck
extends RefCounted

## 在短生命周期进程内建立候选卡库。父进程不切换全局牌池或 GameData。
const SCENE := "res://assets/scenes/main_menu/ai_card_load_worker.tscn"
const Paths = preload("res://scripts/ai_card/resource_paths.gd")
const TIMEOUT_MS := 45000

func validate(candidates:Array, id:String, assets:Array, timeout_ms:int = TIMEOUT_MS) -> Dictionary:
	if candidates.is_empty() or id.is_empty(): return _failure("missing_candidates", "缺少候选卡或目标标识")
	var key := Crypto.new().generate_random_bytes(16).hex_encode()
	var root := OS.get_temp_dir().path_join("fate_load_" + key)
	if Paths.resolve(root, "input.json").is_empty() or DirAccess.make_dir_absolute(root) != OK:
		return _failure("isolation_unavailable", "无法建立独立加载目录")
	var result := _run(root, key, candidates, id, assets, timeout_ms)
	_remove_tree(root)
	return result

func _run(root:String, key:String, candidates:Array, id:String, assets:Array, timeout_ms:int) -> Dictionary:
	var rows := []
	var seen := {}
	for item in candidates:
		if not item is Dictionary or not item.get("card") is Dictionary or not item.get("kind") is String or not item.get("id") is String or item.id == "" or seen.has(item.id):
			return _failure("invalid_candidate", "候选卡缺失或标识重复")
		seen[item.id] = true
		rows.append({"id":item.id, "kind":item.kind, "card":item.card})
	if not seen.has(id): return _failure("unknown_candidate", "目标不在当前候选卡库")
	var target := root.path_join(id.sha256_text())
	for asset in assets:
		if not _stage_asset(asset, target): return _failure("invalid_asset", "图片来源、内容或隔离路径已变化")
	var file := FileAccess.open(root.path_join("input.json"), FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify({"id":id, "cards":rows}, "", false, true)):
		return _failure("stage_failed", "候选卡库写入失败")
	file.close()
	var isolated := preload("res://scripts/ai_card/catalog.gd").isolated()
	if (isolated or OS.get_cmdline_args().has("res://assets/scenes/main_menu/ai_card_mcp.tscn")) and DisplayServer.get_name() == "headless" and OS.get_thread_caller_id() == OS.get_main_thread_id():
		var worker := preload("res://scripts/ai_card/load_worker.gd").new()
		worker.run_isolated(root)
		worker.free()
		return _read_report(root, id, rows)
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "--scene", SCENE, "--", "--ai-card-baseline", "--load-check", key])
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0: return _failure("launch_failed", "加载进程启动失败")
	var deadline := Time.get_ticks_msec() + timeout_ms
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() >= deadline:
			OS.kill(pid)
			var grace := Time.get_ticks_msec() + 2000
			while OS.is_process_running(pid) and Time.get_ticks_msec() < grace: OS.delay_msec(20)
			return _failure("timeout", "加载超时，未完成核对")
		OS.delay_msec(20)
	return _read_report(root, id, rows)

func _read_report(root:String, id:String, rows:Array) -> Dictionary:
	var path := root.path_join("result.json")
	if not FileAccess.file_exists(path): return _failure("missing_result", "加载进程没有返回完整结果")
	var report = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not report is Dictionary or not report.get("results") is Array or report.results.size() != rows.size() or report.get("id") != id:
		return _failure("incomplete_result", "候选加载结果不完整")
	for i in rows.size():
		if report.results[i].get("id") != rows[i].id or report.results[i].get("status") not in ["passed", "failed", "unknown"]:
			return _failure("incomplete_result", "候选对象未核实")
	return report

## assets 仅接收 08 在本机生成的授权计划，不能透传外部参数。
func _stage_asset(asset, folder:String) -> bool:
	if not asset is Dictionary or not asset.get("source") is String or not asset.get("path") is String: return false
	var source:String = asset.source
	var destination := Paths.resolve(folder, asset.path)
	if destination == "" or source == "" or Paths.resolve(source.get_base_dir(), source.get_file()) != source: return false
	if source.get_extension().to_lower() not in JsonMaker.IMAGE_EXTS or destination.get_extension().to_lower() not in JsonMaker.IMAGE_EXTS: return false
	if not FileAccess.file_exists(source) or FileAccess.get_sha256(source) != asset.get("hash"): return false
	if DirAccess.make_dir_recursive_absolute(destination.get_base_dir()) != OK: return false
	return DirAccess.copy_absolute(source, destination) == OK and FileAccess.get_sha256(destination) == asset.hash

func _failure(code:String, actual:String) -> Dictionary:
	return {"ok":false, "status":"unknown", "results":[], "diagnostics":[{"stage":"load", "code":code,
		"severity":"error", "path":[], "expected":"完整的隔离加载结果", "actual":actual, "suggestion":"刷新候选并重新核对"}]}

func _remove_tree(path:String) -> void:
	var dir := DirAccess.open(path)
	if dir == null: return
	for child in dir.get_directories():
		if dir.is_link(child): dir.remove(child)
		else: _remove_tree(path.path_join(child))
	for file in dir.get_files(): dir.remove(file)
	DirAccess.remove_absolute(path)
