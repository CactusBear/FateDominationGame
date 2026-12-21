extends CanvasLayer

## 进入对局 / 继续存档通用全屏加载过渡界面（CanvasLayer 130）。
## 跨场景切换挂载于 SceneTree.root，支持后台线程加载大型战板场景并在首帧就绪后淡出销毁。

signal cancel_requested

const SCENE_PATH := "res://assets/scenes/selection_room/battle_loading_overlay.tscn"

@onready var _root: Control = $Root
@onready var _sigil: TextureRect = $Root/Sigil
@onready var _title: Label = $Root/Center/Card/Margin/Box/Title
@onready var _status: Label = $Root/Center/Card/Margin/Box/Status
@onready var _bar: ProgressBar = $Root/Center/Card/Margin/Box/Progress
@onready var _percent: Label = $Root/Center/Card/Margin/Box/Percent
@onready var _action_row: HBoxContainer = $Root/Center/Card/Margin/Box/Actions
@onready var _action_button: Button = $Root/Center/Card/Margin/Box/Actions/ActionButton

var _angle: float = 0.0
var _phase: float = 0.0
var _target_progress: float = 0.0
var _display_progress: float = 0.0
var _closing: bool = false

static func present(tree: SceneTree, title_text: String = "正在进入战局", status_text: String = "正在准备魔术工房…"):
	var packed := load(SCENE_PATH) as PackedScene
	if packed == null or tree == null or tree.root == null:
		return null
	var overlay = packed.instantiate()
	tree.root.add_child(overlay)
	overlay.set_title(title_text)
	overlay.set_status(status_text, 0.08)
	return overlay

func _ready() -> void:
	_action_button.pressed.connect(func(): cancel_requested.emit())
	_action_row.visible = false
	_apply_sigil_shader()

func _process(delta: float) -> void:
	_angle = fmod(_angle + delta * 0.42, TAU)
	_phase = fmod(_phase + delta * 1.4, TAU)
	_apply_sigil_shader()
	_display_progress = lerpf(_display_progress, _target_progress, minf(1.0, delta * 9.0))
	if absf(_target_progress - _display_progress) < 0.002:
		_display_progress = _target_progress
	_bar.value = _display_progress * 100.0
	_percent.text = "%d%%" % roundi(_bar.value)

func _apply_sigil_shader() -> void:
	var mat := _sigil.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("angle", _angle)
	mat.set_shader_parameter("visibility", 0.92)
	mat.set_shader_parameter("glow", 0.55 + 0.45 * sin(_phase))

func set_title(text: String) -> void:
	if is_node_ready():
		_title.text = text

func set_status(text: String, progress: float = -1.0) -> void:
	if is_node_ready():
		_status.text = text
	if progress >= 0.0:
		_target_progress = clampf(progress, 0.0, 1.0)

func set_action_button(visible_flag: bool, text: String = "取消", disabled_flag: bool = false) -> void:
	if not is_node_ready():
		return
	_action_row.visible = visible_flag
	_action_button.text = text
	_action_button.disabled = disabled_flag

## 等待至少两帧以确保加载遮罩先渲染到屏幕，避免随后同步初始化造成"静止旧画面卡死"观感。
func ensure_rendered() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if is_inside_tree():
		await get_tree().process_frame

## 使用 Godot 后台线程异步加载大型场景（如 battle_board_v2.tscn），同时平滑推进进度条。
func load_scene_threaded(scene_path: String, status_text: String = "正在加载战板资源…", from_progress: float = 0.25, to_progress: float = 0.88) -> PackedScene:
	set_status(status_text, from_progress)
	await ensure_rendered()
	var req := ResourceLoader.load_threaded_request(scene_path, "PackedScene")
	if req != OK:
		return load(scene_path) as PackedScene
	var progress_arr: Array = [0.0]
	while is_inside_tree():
		var st := ResourceLoader.load_threaded_get_status(scene_path, progress_arr)
		var ratio := clampf(float(progress_arr[0]) if not progress_arr.is_empty() else 0.0, 0.0, 1.0)
		_target_progress = lerpf(from_progress, to_progress, ratio)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			_target_progress = to_progress
			var res := ResourceLoader.load_threaded_get(scene_path)
			return res as PackedScene
		if st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			return load(scene_path) as PackedScene
		await get_tree().process_frame
	return null

func finish_and_fade(delay_frames: int = 2) -> void:
	if _closing or not is_inside_tree():
		return
	_closing = true
	set_action_button(false)
	set_status("准备就绪", 1.0)
	_display_progress = 1.0
	_bar.value = 100.0
	_percent.text = "100%"
	for _i in delay_frames:
		if not is_inside_tree():
			return
		await get_tree().process_frame
	if not is_inside_tree():
		return
	var tween := create_tween()
	tween.tween_property(_root, "modulate:a", 0.0, 0.22).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await tween.finished
	if is_instance_valid(self):
		queue_free()
