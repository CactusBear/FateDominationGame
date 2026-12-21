extends Control

## 主菜单展示适配：选文件、展示魔术工坊风格加载过渡界面；恢复与会话归属由 LocalArchiveResume 负责。
const LoadingOverlay = preload("res://scripts/selection/visual/battle_loading_overlay.gd")
const BATTLE_SCENE := "res://assets/scenes/game_scene/battle_board_v2.tscn"

var _menu:Control
var _runner
var _picker:FileDialog
var _overlay
var _finished:bool = false

func open_for(menu:Control) -> void:
	_menu = menu
	_menu._switching = true
	_picker = FileDialog.new()
	_picker.title = "继续存档"
	_picker.access = FileDialog.ACCESS_FILESYSTEM
	_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_picker.filters = PackedStringArray(["*.fatesave ; Fate 存档"])
	_picker.use_native_dialog = true
	_picker.current_dir = preload("res://scripts/match/archive_locations.gd").browse_local()
	add_child(_picker)
	_picker.canceled.connect(_dismiss)
	_picker.file_selected.connect(_restore)
	_picker.popup_centered_ratio(0.75)

func _restore(path:String) -> void:
	_runner = preload("res://scripts/net/session/local_archive_resume.gd").new()
	add_child(_runner)
	_overlay = LoadingOverlay.present(get_tree(), "正在恢复存档对局", "正在检查存档…")
	if is_instance_valid(_overlay):
		_overlay.set_action_button(true, "取消恢复", false)
		_overlay.cancel_requested.connect(_cancel_or_close)
		await _overlay.ensure_rendered()
	var restored:bool = await _runner.open_archive(path)
	_finished = true
	if not is_inside_tree():
		if is_instance_valid(_overlay): _overlay.queue_free()
		return
	if not restored:
		_show_failure(_with_notice(_runner.error))
		return
	var scene:PackedScene = await _overlay.load_scene_threaded(BATTLE_SCENE, "正在加载战板场景…", 0.72, 0.92) if is_instance_valid(_overlay) else load(BATTLE_SCENE) as PackedScene
	if scene == null:
		_runner.cancel()
		_show_failure("无法打开战板；原存档保留")
		return
	if is_instance_valid(_overlay):
		_overlay.set_action_button(false)
		_overlay.set_status("正在展开战场界面…", 0.96)
		await _overlay.ensure_rendered()
	var board = scene.instantiate()
	var session = _runner.take_session()
	if session == null:
		board.queue_free()
		_show_failure(_runner.error if not _runner.error.is_empty() else "恢复未取得完整战局视图；原存档保留")
		return
	board.network_session = session
	var tree := get_tree()
	tree.root.add_child(board)
	tree.current_scene = board
	if is_instance_valid(_overlay):
		_overlay.finish_and_fade(2)
	_menu.queue_free()

func _process(_delta:float) -> void:
	if _runner != null and is_instance_valid(_overlay) and not _finished:
		var text := _with_notice(_runner.status)
		_overlay.set_status(text, _estimate_progress(_runner.status))

func _estimate_progress(st:String) -> float:
	if st.begins_with("正在检查"): return 0.12
	if st.begins_with("正在启动"): return 0.25
	if st.begins_with("正在确认存档规则数据"): return 0.45
	if st.begins_with("正在恢复"): return 0.58
	if st.begins_with("正在完成恢复准备"): return 0.68
	if st.begins_with("恢复完成"): return 0.72
	return -1.0

func _show_failure(message:String) -> void:
	if is_instance_valid(_overlay):
		_overlay.set_title("恢复未完成")
		_overlay.set_status(message, 0.0)
		_overlay.set_action_button(true, "关闭", false)

func _with_notice(text:String) -> String:
	return text if _runner.interruption_notice.is_empty() else str(_runner.interruption_notice) + "。\n" + text

func _cancel_or_close() -> void:
	if not _finished and _runner != null:
		_runner.cancel()
		if is_instance_valid(_overlay):
			_overlay.set_status("已请求取消，正在等待原后台进程收尾…")
			_overlay.set_action_button(true, "正在取消…", true)
	else:
		_dismiss()

func _dismiss() -> void:
	if is_instance_valid(_overlay):
		_overlay.queue_free()
	if is_instance_valid(_menu): _menu._switching = false
	queue_free()
