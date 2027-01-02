extends Control

## 只读对局录像战板回放器：把 ReplayPlayback 产出的战板快照接入正式 battle_board_v2，
## 禁止任何写操作，不向规则引擎提交命令。

const Playback = preload("res://scripts/match/replay_playback.gd")
const ReplaySession = preload("res://scripts/main_menu/replay_board_session.gd")
const BattleBoardScene = preload("res://assets/scenes/game_scene/battle_board_v2.tscn")
const ArchiveLocations = preload("res://scripts/match/archive_locations.gd")
const SPEEDS := [0.5, 1.0, 2.0, 4.0]
const BASE_STEP_INTERVAL := 0.55

var _playback = Playback.new()
var _board_session = ReplaySession.new()
var _board: Control = null
var _archive := ""
var _playing := false
var _elapsed := 0.0
var _speed_index := 1
var _observer := -1
var _dock_top := false
var _collapsed := false
var _syncing_slider := false
var _dragging_slider := false

func _ready() -> void:
	preload("res://scripts/game_scene/v2/pause_menu_layer.gd").attach(self, _go_back)
	%Open.pressed.connect(open_picker)
	%EmptyOpen.pressed.connect(open_picker)
	%Back.pressed.connect(_go_back)
	%Restart.pressed.connect(_restart)
	%PrevStep.pressed.connect(_step_prev)
	%Play.pressed.connect(_toggle_play)
	%Step.pressed.connect(_step_once)
	%Speed.pressed.connect(_cycle_speed)
	%DockToggle.pressed.connect(_toggle_dock)
	%Collapse.pressed.connect(_set_collapsed.bind(true))
	%Expand.pressed.connect(_set_collapsed.bind(false))
	%Perspective.item_selected.connect(_on_perspective_selected)
	%Timeline.drag_started.connect(func(): _dragging_slider = true)
	%Timeline.drag_ended.connect(_on_slider_drag_ended)
	%Timeline.value_changed.connect(_on_slider_value_changed)
	$FileDialog.file_selected.connect(open_file)
	_refresh_controls()
	call_deferred("open_picker")

func _exit_tree() -> void:
	_playing = false
	_teardown_board()
	_board_session.close()
	_playback.close()

func _unhandled_input(event: InputEvent) -> void:
	if _archive.is_empty() or _board == null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				_toggle_play()
				get_viewport().set_input_as_handled()
			KEY_RIGHT:
				_step_once()
				get_viewport().set_input_as_handled()
			KEY_LEFT:
				_step_prev()
				get_viewport().set_input_as_handled()
			KEY_H:
				_set_collapsed(not _collapsed)
				get_viewport().set_input_as_handled()

func open_picker() -> void:
	_playing = false
	_refresh_controls()
	$FileDialog.current_dir = ArchiveLocations.browse_local()
	$FileDialog.popup_centered_clamped(Vector2i(1000, 680), 0.85)

func open_file(path: String) -> void:
	_playing = false
	_elapsed = 0.0
	_observer = -1
	_teardown_board()
	_board_session.clear_frame()
	if not _playback.open(path):
		_archive = ""
		%EmptyState.show()
		%ControlBar.hide()
		%CollapsedPill.hide()
		%EmptyMessage.text = "无法打开录像：" + _playback.error
		_refresh_controls()
		return
	_archive = path
	_populate_perspectives()
	_mount_board()
	%EmptyState.hide()
	_set_collapsed(false)
	_push_board_frame(true)
	_refresh_controls()

func _mount_board() -> void:
	_teardown_board()
	var board := BattleBoardScene.instantiate() as Control
	board.network_session = _board_session
	%BoardHost.add_child(board)
	# 回看顶栏共用聊天、日志和战果榜的原有空间，给常驻返回键留出最右侧。
	var actions := [board.get_node("Top/ChatButton"), board.get_node("Top/LogButton"), board.get_node("Top/BoardButton")]
	var x: float = actions[0].position.x
	var step: float = (%Back.position.x - x) / actions.size()
	for button: Button in actions:
		button.position.x = x
		button.size.x = step - 8.0
		x += step
	_board = board

func _teardown_board() -> void:
	if _board != null and is_instance_valid(_board):
		_board.set_process(false)
		_board.queue_free()
	_board = null

func _populate_perspectives() -> void:
	var picker: OptionButton = %Perspective
	picker.clear()
	picker.add_item("公开观战", 0)
	picker.set_item_metadata(0, -1)
	var entries: Array = _playback.player_entries()
	for i in range(entries.size()):
		var item: Dictionary = entries[i]
		var pid := int(item.get("id", i))
		var pname := str(item.get("name", "玩家 %d" % (pid + 1)))
		var mname := str(item.get("master_name", ""))
		var label := "%s（%s）" % [pname, mname] if not mname.is_empty() and mname != pname else pname
		var idx := picker.item_count
		picker.add_item(label, idx)
		picker.set_item_metadata(idx, pid)
	picker.select(0)

func _on_perspective_selected(index: int) -> void:
	var meta = %Perspective.get_item_metadata(index)
	_observer = int(meta) if meta is int else -1
	_push_board_frame(true)

func _restart() -> void:
	if _archive.is_empty():
		return
	_playing = false
	_elapsed = 0.0
	if _playback.seek(0):
		_push_board_frame(true)
	else:
		_show_error(_playback.error)
	_refresh_controls()

func _step_prev() -> void:
	if _archive.is_empty() or _playback.position <= 0:
		return
	_playing = false
	_elapsed = 0.0
	if _playback.seek(_playback.position - 1):
		_push_board_frame(true)
	else:
		_show_error(_playback.error)
	_refresh_controls()

func _step_once() -> void:
	if _archive.is_empty():
		return
	_playing = false
	_elapsed = 0.0
	if _playback.advance():
		_push_board_frame(false, 1.0)
	elif not _playback.error.is_empty():
		_show_error(_playback.error)
	_refresh_controls()

func _toggle_play() -> void:
	if _archive.is_empty():
		return
	if not _playing and _playback.position >= _playback.length and _playback.length > 0:
		if not _playback.seek(0):
			_show_error(_playback.error)
			return
		_push_board_frame(true)
	_playing = not _playing
	_elapsed = 0.0
	_refresh_controls()

func _cycle_speed() -> void:
	_speed_index = (_speed_index + 1) % SPEEDS.size()
	var s: float = SPEEDS[_speed_index]
	_board_session.playback_speed = s
	%Speed.text = ("%dx" % int(s)) if is_equal_approx(s, round(s)) else ("%.1fx" % s)

func _toggle_dock() -> void:
	_dock_top = not _dock_top
	var bar: Control = %ControlBar
	if _dock_top:
		bar.anchor_top = 0.0
		bar.anchor_bottom = 0.0
		bar.offset_top = 52.0
		bar.offset_bottom = 144.0
		%DockToggle.text = "置底"
	else:
		bar.anchor_top = 1.0
		bar.anchor_bottom = 1.0
		bar.offset_top = -104.0
		bar.offset_bottom = -12.0
		%DockToggle.text = "置顶"

func _set_collapsed(state: bool) -> void:
	_collapsed = state
	var loaded := not _archive.is_empty()
	%ControlBar.visible = loaded and not _collapsed
	%CollapsedPill.visible = loaded and _collapsed

func _on_slider_drag_ended(value_changed: bool) -> void:
	_dragging_slider = false
	if value_changed and not _archive.is_empty():
		_seek_to(int(round(%Timeline.value)))

func _on_slider_value_changed(val: float) -> void:
	if _syncing_slider or _dragging_slider or _archive.is_empty():
		return
	var target := int(round(val))
	if target != _playback.position:
		_seek_to(target)

func _seek_to(target: int) -> void:
	_playing = false
	_elapsed = 0.0
	if _playback.seek(target):
		_push_board_frame(true)
	else:
		_show_error(_playback.error)
	_refresh_controls()

func _process(delta: float) -> void:
	if not _playing:
		return
	_elapsed += delta * SPEEDS[_speed_index]
	if _elapsed < BASE_STEP_INTERVAL:
		return
	_elapsed = 0.0
	if _playback.advance():
		_push_board_frame(false, float(SPEEDS[_speed_index]))
		if _playback.position >= _playback.length:
			_playing = false
	else:
		_playing = false
		if not _playback.error.is_empty():
			_show_error(_playback.error)
	_refresh_controls()

func _push_board_frame(silent_jump: bool = false, effective_speed: float = -1.0) -> void:
	var frame: Dictionary = _playback.board_frame(_observer)
	if frame.is_empty():
		return
	_board_session.playback_speed = effective_speed if effective_speed > 0.0 else float(SPEEDS[_speed_index])
	_board_session.silent_jump = silent_jump
	_board_session.set_frame(frame)
	_board_session.silent_jump = false
	%ArchiveTitle.text = _archive.get_file()
	var suffix := " · 终局" if bool(frame.get("game_over", false)) else ""
	%RoundSummary.text = "第 %d 回合 · %s%s" % [int(frame.get("round", 0)), str(frame.get("phase", "")), suffix]

func _show_error(reason: String) -> void:
	_playing = false
	%RoundSummary.text = "回放中止：" + reason

func _refresh_controls() -> void:
	var loaded: bool = not _archive.is_empty() and str(_playback.error).is_empty()
	var at_end: bool = not loaded or int(_playback.position) >= int(_playback.length)
	var at_start: bool = not loaded or int(_playback.position) <= 0
	%Restart.disabled = not loaded
	%PrevStep.disabled = at_start
	%Step.disabled = at_end
	%Play.disabled = not loaded or _playback.length <= 0
	%Play.text = "暂停" if _playing else "播放"
	%Perspective.disabled = not loaded
	%Timeline.editable = loaded and _playback.length > 0
	_syncing_slider = true
	%Timeline.max_value = float(maxi(0, _playback.length))
	%Timeline.value = float(_playback.position)
	_syncing_slider = false
	%Position.text = "步 %d / %d" % [_playback.position, _playback.length]
	%PillStatus.text = "回放 %d/%d" % [_playback.position, _playback.length]

func _go_back() -> void:
	_playing = false
	_teardown_board()
	_board_session.close()
	_playback.close()
	get_tree().change_scene_to_file(GameStart.MAIN_MENU_SCENE)
