extends Control

var _playback = preload("res://scripts/match/replay_playback.gd").new()
var _path := ""
var _playing := false
var _elapsed := 0.0
@onready var picker:FileDialog = $FileDialog
@onready var title:Label = %ArchiveTitle
@onready var summary:Label = %RoundSummary
@onready var players:ItemList = %Players
@onready var journal:RichTextLabel = %Journal
@onready var play:Button = %Play
@onready var step:Button = %Step
@onready var restart:Button = %Restart
@onready var progress:ProgressBar = %Progress

func _ready() -> void:
	%Open.pressed.connect(_pick)
	%Back.pressed.connect(func(): get_tree().change_scene_to_file("res://assets/scenes/main_menu/main_menu.tscn"))
	picker.file_selected.connect(_open)
	play.pressed.connect(func(): _set_playing(not _playing))
	step.pressed.connect(_advance)
	restart.pressed.connect(func(): _open(_path))
	picker.current_dir = preload("res://scripts/match/archive_locations.gd").browse_local()
	_refresh_controls()
	_pick.call_deferred()

func _pick() -> void:
	_set_playing(false)
	picker.popup_centered_clamped(Vector2i(1000,680),0.85)

func _open(path:String) -> void:
	_set_playing(false)
	_path = path
	title.text = path.get_file()
	if _playback.open(path): _render()
	else: _show_error()

func _advance() -> void:
	if _playback.advance(): _render()
	elif not _playback.error.is_empty(): _show_error()
	else: _set_playing(false)

func _process(delta:float) -> void:
	if not _playing: return
	_elapsed += delta
	if _elapsed >= 0.7:
		_elapsed = 0.0
		_advance()

func _set_playing(value:bool) -> void:
	_playing = value
	_elapsed = 0.0
	_refresh_controls()

func _refresh_controls() -> void:
	var finished:bool = _playback.position >= _playback.length
	if finished: _playing = false
	play.text = "暂停" if _playing else "播放"
	play.disabled = finished
	step.disabled = finished or _playing
	restart.disabled = _path.is_empty()
	progress.max_value = maxi(1,_playback.length)
	progress.value = _playback.position
	%Position.text = "%d / %d" % [_playback.position,_playback.length]

func _render() -> void:
	var frame:Dictionary = _playback.public_frame()
	if frame.is_empty(): _show_error(); return
	players.clear()
	for player in frame.players:
		var label:String = player.name if not str(player.name).is_empty() else "玩家 %d" % (int(player.id)+1)
		players.add_item("%s%s　　魔力 %s　　战果 %s　　手牌 %d" % [label," · 行动中" if player.id == frame.current_player else "",player.magic,player.score,player.hand_count],null,false)
	summary.text = ("对局结束" if frame.game_over else "第 %d 回合" % frame.round) + "　" + str(frame.phase)
	journal.text = "\n".join(frame.log)
	_refresh_controls()

func _show_error() -> void:
	_set_playing(false)
	summary.text = _playback.error if not _playback.error.is_empty() else "无法显示当前录像步骤"
	players.clear(); journal.clear()

func _exit_tree() -> void:
	_playback.close()
