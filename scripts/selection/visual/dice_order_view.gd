extends Control

## 3D 掷骰决序表现与交互视图：
## 支持任意人数（1~N）、本地模式与联机权威同步模式，进程内真实物理预演 + D5d 刚体对齐，零子进程。

signal roll_intent_requested(round_id: int, player_id: int)
signal roll_completed(round_id: int, player_id: int, face_value: int)
signal turn_order_decided(order: Array)
signal proceed_requested(order: Array)

const Authority = preload("res://scripts/selection/visual/dice_authority.gd")
const Layout = preload("res://scripts/selection/visual/dice_trajectory_layout.gd")
const CARD = preload("res://assets/scenes/selection_room/player_label.tscn")
const ACTOR = preload("res://assets/scenes/selection_room/dice_actor.tscn")
const MANIFEST := "res://assets/scenes/selection_room/models/face_manifest.json"

var local_player_id := 0
var ai_enabled := true
var remote_mode := false
var can_proceed := true
var auto_proceed_seconds := 0.0
var _auto_proceed_token := 0
var _order_shown := false
var authority = Authority.new()
var cards: Dictionary = {}
var actors: Dictionary = {}
var entries: Array = []
var descriptors: Array = []
var trajectories: Dictionary = {}
var _table_targets: Array[Vector3] = []
var _pid_order: Array = []
var _max_radius := 1.15
var plan_ready := false
var _precompute_token := 0
var _remote_round := 1
var _remote_started: Dictionary = {}
var _remote_targets: Dictionary = {}
var _remote_completed: Dictionary = {}
var _remote_order: Array = []
var _decided_order: Array = []
var _pending_config: Dictionary = {}

@onready var camera: Camera3D = $TableView/World/Table/Camera
@onready var status_label: Label = $Status
@onready var roll_hint: Label = $Actions/RollHint
@onready var roll_area: Control = $RollArea
@onready var proceed_button: Button = $Actions/Proceed

func _ready() -> void:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	descriptors = parsed if parsed is Array else []
	authority.roll_authorized.connect(_on_authorized)
	authority.order_ready.connect(_on_order_ready)
	roll_area.gui_input.connect(_on_roll_area_input)
	proceed_button.pressed.connect(func():
		if not _decided_order.is_empty():
			proceed_requested.emit(_decided_order.duplicate())
	)
	proceed_button.visible = false
	if not _pending_config.is_empty():
		var cfg := _pending_config.duplicate(true)
		_pending_config.clear()
		configure(cfg.entries, cfg.options)

## player_entries: [{"player_id": int, "name": String, "ai": bool}]
## options: {"local_player_id": int, "remote_mode": bool, "target_values": Dictionary, "proceed_text": String, "can_proceed": bool}
func configure(player_entries: Array, options: Dictionary = {}) -> void:
	if not is_node_ready():
		_pending_config = {"entries": player_entries.duplicate(true), "options": options.duplicate(true)}
		return
	_clear_stage()
	entries = player_entries.duplicate(true)
	local_player_id = int(options.get("local_player_id", entries[0].player_id if not entries.is_empty() else 0))
	remote_mode = bool(options.get("remote_mode", false))
	ai_enabled = bool(options.get("ai_enabled", not remote_mode))
	can_proceed = bool(options.get("can_proceed", true))
	auto_proceed_seconds = maxf(0.0, float(options.get("auto_proceed_seconds", 0.0)))
	_auto_proceed_token += 1
	_order_shown = false
	proceed_button.text = str(options.get("proceed_text", "进入战局"))
	proceed_button.visible = false
	_decided_order.clear()
	_set_roll_available(false)
	_remote_started.clear()
	_remote_targets.clear()
	_remote_completed.clear()
	_remote_order.clear()
	if descriptors.is_empty() or entries.is_empty():
		status_label.text = "骰子资源或玩家名单不可用"
		return
	_pid_order.clear()
	_max_radius = 1.15
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var pid := int(entry.player_id)
		_pid_order.append(pid)
		var card: Control = CARD.instantiate()
		card.hide()
		$Players.add_child(card)
		card.get_node("Name").text = str(entry.get("name", "玩家 %d" % (pid + 1)))
		card.get_node("Result").text = "等待投掷"
		var actor = ACTOR.instantiate()
		$TableView/World/Table/Dice.add_child(actor)
		actor.setup(pid, descriptors[i % descriptors.size()])
		_apply_player_color(card, actor.die_color)
		_max_radius = maxf(_max_radius, float(actor.bounding_radius))
		actor.settled.connect(_on_settled)
		actor.precompute_finished.connect(_on_precompute_finished)
		actor.throw_failed.connect(_on_throw_failed)
		cards[pid] = card
		actors[pid] = actor
	_table_targets = Layout.compute_table_targets(entries.size(), _max_radius)
	for i in _pid_order.size():
		var pid := int(_pid_order[i])
		actors[pid].table_target = _table_targets[i]
		actors[pid].global_position = _table_targets[i]
	if not remote_mode:
		var preset: Dictionary = options.get("target_values", {})
		authority.begin_round(entries, preset)
	_begin_precompute()

func set_can_proceed(enabled: bool, label_text: String = "") -> void:
	can_proceed = enabled
	if is_node_ready():
		if not label_text.is_empty():
			proceed_button.text = label_text
		proceed_button.disabled = not can_proceed
		if not _decided_order.is_empty() and auto_proceed_seconds <= 0.0:
			proceed_button.visible = true

## 联机权威状态同步：dice_state 包含 round_id / started / targets / order / completed。
func sync_remote_state(dice_state: Dictionary) -> void:
	if not remote_mode or not is_node_ready():
		return
	_remote_round = int(dice_state.get("round_id", _remote_round))
	var targets: Dictionary = dice_state.get("targets", {})
	for key in targets:
		_remote_targets[int(key)] = int(targets[key])
	var started_list: Array = dice_state.get("started", [])
	for pid_var in started_list:
		var pid := int(pid_var)
		if not _remote_started.has(pid):
			_remote_started[pid] = true
			if plan_ready and actors.has(pid) and _remote_targets.has(pid):
				_play_remote_actor(pid)
	var order_list: Array = dice_state.get("order", [])
	if not order_list.is_empty():
		_remote_order = order_list.duplicate()
	_refresh_remote_roll_availability()

func _apply_player_color(card: Control, die_color: Color) -> void:
	# 保持与骰子本体相同色相，适度提亮确保在深色底板上清晰易读。
	var label_color := Color.from_hsv(die_color.h, clampf(die_color.s * 0.82, 0.12, 0.78), maxf(die_color.v, 0.90), 1.0)
	var name_label: Label = card.get_node("Name")
	name_label.add_theme_color_override("font_color", label_color)
	var panel_style := card.get_theme_stylebox("panel")
	if panel_style is StyleBoxFlat:
		var tinted: StyleBoxFlat = panel_style.duplicate()
		tinted.border_color = Color(label_color.r, label_color.g, label_color.b, 0.72)
		card.add_theme_stylebox_override("panel", tinted)

func _clear_stage() -> void:
	for card in cards.values():
		if is_instance_valid(card):
			card.queue_free()
	cards.clear()
	for actor in actors.values():
		if is_instance_valid(actor):
			actor.queue_free()
	actors.clear()
	trajectories.clear()
	plan_ready = false

func _begin_precompute() -> void:
	_precompute_token += 1
	var token := _precompute_token
	plan_ready = false
	trajectories.clear()
	_set_roll_available(false)
	status_label.text = "正在准备 3D 骰盘…"
	for pid in actors:
		actors[pid].start_hidden_precompute(3.0)
	# 兜底超时：防止极低帧率环境下长时间等待。
	get_tree().create_timer(2.4).timeout.connect(func():
		if token != _precompute_token or plan_ready or not is_inside_tree():
			return
		for pid in actors:
			if not trajectories.has(pid):
				actors[pid].recording = false
				actors[pid].rolling = false
				actors[pid].freeze = true
				actors[pid].set_physics_process(false)
				trajectories[pid] = actors[pid].build_fallback_trajectory()
		_mark_plan_ready()
	)

func _on_precompute_finished(pid: int, trajectory: Dictionary) -> void:
	if plan_ready or not actors.has(pid):
		return
	trajectories[pid] = trajectory
	if trajectories.size() >= actors.size():
		_mark_plan_ready()

func _mark_plan_ready() -> void:
	if plan_ready:
		return
	trajectories = Layout.remap_all(trajectories, _pid_order, _table_targets, _max_radius)
	plan_ready = true
	if remote_mode:
		status_label.text = ""
		for pid in _remote_started:
			if actors.has(pid) and _remote_targets.has(pid) and not _remote_completed.has(pid):
				_play_remote_actor(pid)
		_refresh_remote_roll_availability()
	else:
		status_label.text = ""
		var local_is_human := false
		for entry in entries:
			if int(entry.player_id) == local_player_id and not bool(entry.get("ai", false)):
				local_is_human = true
		_set_roll_available(local_is_human)
		if ai_enabled:
			_start_ai(authority.round_id)

func _start_ai(round_token: int) -> void:
	for entry in entries:
		if not bool(entry.get("ai", false)):
			continue
		await get_tree().create_timer(0.45).timeout
		if not is_inside_tree() or remote_mode or authority.round_id != round_token:
			return
		authority.request_roll(int(entry.player_id), round_token)

func _on_roll_area_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	if not roll_hint.visible:
		return
	roll_area.accept_event()
	_set_roll_available(false)
	if remote_mode:
		roll_intent_requested.emit(_remote_round, local_player_id)
	else:
		authority.request_roll(local_player_id, authority.round_id)

func _on_authorized(pid: int) -> void:
	if not actors.has(pid) or not trajectories.has(pid):
		return
	cards[pid].get_node("Result").text = "投掷中…"
	var target_val := authority.get_target_value(pid)
	if not actors[pid].play_aligned_trajectory(trajectories[pid], target_val):
		_on_throw_failed(pid)

func _play_remote_actor(pid: int) -> void:
	if not actors.has(pid) or not trajectories.has(pid):
		return
	var actor = actors[pid]
	if actor.rolling or _remote_completed.has(pid):
		return
	cards[pid].get_node("Result").text = "投掷中…"
	var target_val := int(_remote_targets.get(pid, 0))
	if not actor.play_aligned_trajectory(trajectories[pid], target_val):
		actor.snap_to_result(trajectories[pid], target_val)
		_on_settled(pid, target_val)

func _on_throw_failed(pid: int) -> void:
	if actors.has(pid) and trajectories.has(pid):
		var target_val := int(_remote_targets.get(pid, 0)) if remote_mode else authority.get_target_value(pid)
		actors[pid].snap_to_result(trajectories[pid], target_val)
		_on_settled(pid, target_val)

func _on_settled(pid: int, face_value: int) -> void:
	cards[pid].get_node("Result").text = "%d 点" % face_value
	actors[pid].show_result_glow(face_value)
	if remote_mode:
		_remote_completed[pid] = face_value
		roll_completed.emit(_remote_round, pid, face_value)
		if _remote_completed.size() >= entries.size():
			var order: Array = _remote_order.duplicate() if _remote_order.size() == entries.size() else _sort_by_values(_remote_completed)
			_show_order(order)
			turn_order_decided.emit(order)
		return
	if not authority.finish_roll(pid, face_value):
		return
	roll_completed.emit(authority.round_id, pid, face_value)

func _on_order_ready(order: Array) -> void:
	_show_order(order)
	turn_order_decided.emit(order)

func _show_order(order: Array) -> void:
	if _order_shown:
		return
	_order_shown = true
	_decided_order = order.duplicate()
	var names: PackedStringArray = []
	for i in order.size():
		var pid: int = int(order[i])
		var score := int(_remote_completed.get(pid, 0)) if remote_mode else int(authority.completed.get(pid, 0))
		if cards.has(pid):
			cards[pid].get_node("Result").text = "%d 点 · 第 %d 手" % [score, i + 1]
			names.append(cards[pid].get_node("Name").text)
	_set_roll_available(false)
	if auto_proceed_seconds > 0.0:
		status_label.text = "顺位已决定：" + " → ".join(names) + " · 即将进入御主选取…"
		proceed_button.visible = false
		_auto_proceed_token += 1
		var token := _auto_proceed_token
		get_tree().create_timer(auto_proceed_seconds).timeout.connect(func():
			if token != _auto_proceed_token or not is_inside_tree():
				return
			proceed_requested.emit(_decided_order.duplicate())
		)
	else:
		status_label.text = "先后手已决定：" + " → ".join(names)
		proceed_button.visible = true
		proceed_button.disabled = not can_proceed

func _set_roll_available(available: bool) -> void:
	roll_hint.visible = available
	roll_area.mouse_filter = Control.MOUSE_FILTER_STOP if available else Control.MOUSE_FILTER_IGNORE

func _refresh_remote_roll_availability() -> void:
	var has_local := actors.has(local_player_id)
	var already_started := _remote_started.has(local_player_id)
	_set_roll_available(_decided_order.is_empty() and plan_ready and has_local and not already_started)

func _sort_by_values(values: Dictionary) -> Array:
	var result: Array = values.keys()
	result.sort_custom(func(a, b):
		var va := int(values[a])
		var vb := int(values[b])
		return va > vb if va != vb else int(a) < int(b)
	)
	return result

func _process(_delta: float) -> void:
	if not is_node_ready() or camera == null:
		return
	var view_size: Vector2 = $TableView.size
	var vp_size := Vector2($TableView/World.size)
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	var scale_vec := Vector2(view_size.x / vp_size.x, view_size.y / vp_size.y)
	for pid in actors:
		var actor = actors[pid]
		var point: Vector3 = actor.global_position if actor.visible else actor.table_target
		var projected := camera.unproject_position(point) * scale_vec
		cards[pid].position = projected - Vector2(120.0, 88.0)
		cards[pid].visible = _remote_completed.has(pid) if remote_mode else authority.completed.has(pid)
