extends Control

## 主菜单展示适配：选文件、展示进度；恢复与会话归属由 LocalArchiveResume 负责。
var _menu:Control
var _runner
var _picker:FileDialog
var _progress:AcceptDialog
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
	_progress = AcceptDialog.new()
	_progress.title = "继续存档"
	_progress.get_ok_button().text = "取消恢复"
	_progress.confirmed.connect(_cancel_or_close)
	_progress.canceled.connect(_cancel_or_close)
	add_child(_progress)
	_progress.dialog_text = "正在检查存档…"
	_progress.popup_centered(Vector2i(650,220))
	var restored:bool = await _runner.open_archive(path)
	_finished = true
	if not is_inside_tree(): return
	if not restored:
		_progress.dialog_text = _with_notice(_runner.error)
		_progress.get_ok_button().text = "关闭"
		_progress.popup_centered(Vector2i(650,220))
		return
	var scene = load("res://assets/scenes/game_scene/battle_board_v2.tscn") as PackedScene
	if scene == null:
		_runner.cancel()
		_progress.dialog_text = "无法打开战板；原存档保留"
		_progress.get_ok_button().text = "关闭"
		return
	var board = scene.instantiate()
	var session = _runner.take_session()
	if session == null:
		board.queue_free()
		_progress.dialog_text = _runner.error if not _runner.error.is_empty() else "恢复未取得完整战局视图；原存档保留"
		_progress.get_ok_button().text = "关闭"
		return
	board.network_session = session
	get_tree().root.add_child(board)
	get_tree().current_scene = board
	_menu.queue_free()

func _process(_delta:float) -> void:
	if _runner != null and _progress != null and not _finished:
		_progress.dialog_text = _with_notice(_runner.status)

func _with_notice(text:String) -> String:
	return text if _runner.interruption_notice.is_empty() else str(_runner.interruption_notice) + "。\n" + text

func _cancel_or_close() -> void:
	if not _finished and _runner != null:
		_runner.cancel()
		_progress.dialog_text = "已请求取消，正在等待原后台进程收尾…"
		_progress.popup_centered(Vector2i(650,220))
	else:
		_dismiss()

func _dismiss() -> void:
	if is_instance_valid(_menu): _menu._switching = false
	queue_free()
