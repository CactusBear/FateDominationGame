extends Control

## 从者召唤光柱演出视图：统一以从者总览卡降临呈现，并支持可选衔接等待页/下一步按钮。

signal summoning_started
signal summoning_finished
signal continue_requested

const Art = preload("res://scripts/selection/visual/selection_art_resolver.gd")
const WAITING_SCENE = preload("res://assets/scenes/selection_room/waiting.tscn")

@export_range(0.01, 5.0) var charge_seconds := 0.45
@export_range(0.0, 5.0) var hold_seconds := 0.25
@export_range(0.01, 15.0) var fade_seconds := 2.6
@export_range(0.01, 5.0) var reveal_seconds := 1.2
@export_range(0.0, 3.0) var idle_glow := 0.22
@export_range(0.0, 3.0) var peak_glow := 3.0

var servant_name: String = ""
var servant_class: String = ""
var portrait_path: String = ""
var portrait_texture: Texture2D = null
var _initial_status_text: String = "点击「召唤」回应契约"
var continue_label: String = "继续"
var auto_enter_waiting := false
var reveal_hold_seconds := 1.6
var auto_continue_seconds := 0.0
var _post_reveal_token := 0
var _continue_emitted := false
var local_wait_id: Variant = null
var waiting_screen: Control
var waiting_players: Array = []
var waiting_arrived_ids: Array = []
var waiting_status_text: String = "等待其他玩家完成召唤"
var summon_power := 0.0
var busy := false
var summoned := false
var _sequence: Tween
var _reveal: Tween

@onready var summon_button: Button = $SummonButton
@onready var continue_button: Button = $ContinueButton
@onready var portrait: TextureRect = $Portrait
@onready var status_label: Label = $Status
@onready var servant_title: Label = $ServantTitle
@onready var sigil: TextureRect = $Background/Sigil
@onready var light: ColorRect = $Light

func _ready() -> void:
	var opening: AnimationPlayer = $Background/Opening
	opening.stop()
	sigil.material = sigil.material.duplicate()
	light.material = light.material.duplicate()
	sigil.material.set_shader_parameter("visibility", 1.0)
	sigil.material.set_shader_parameter("angle", 0.0)
	_set_power(0.0)
	portrait.modulate.a = 0.0
	_ensure_card_frame(portrait)
	servant_title.modulate.a = 0.0
	continue_button.visible = false
	summon_button.pressed.connect(start_summon)
	continue_button.pressed.connect(func():
		if not _continue_emitted:
			_continue_emitted = true
			continue_requested.emit()
	)
	if portrait_texture != null or not portrait_path.is_empty():
		_apply_portrait()
	if not servant_name.is_empty():
		servant_title.text = "%s · %s" % [servant_name, servant_class.capitalize()] if not servant_class.is_empty() else servant_name
	status_label.text = _initial_status_text

func configure(options: Dictionary) -> void:
	portrait_texture = options.get("servant_texture", null) as Texture2D
	var title_text := str(options.get("servant_title", ""))
	var img_path := str(options.get("portrait_path", ""))
	var next_label := str(options.get("continue_text", "进入战局"))
	var enter_waiting := bool(options.get("auto_transition_to_waiting", false))
	reveal_hold_seconds = maxf(0.0, float(options.get("reveal_hold_seconds", 1.6)))
	auto_continue_seconds = maxf(0.0, float(options.get("auto_continue_seconds", 0.0)))
	_post_reveal_token += 1
	_continue_emitted = false
	_initial_status_text = str(options.get("status_text", "点击「召唤」回应契约"))
	if options.has("waiting_players"):
		waiting_players = (options.waiting_players as Array).duplicate(true)
	if options.has("waiting_arrived"):
		waiting_arrived_ids = (options.waiting_arrived as Array).duplicate()
	if options.has("waiting_status_text"):
		waiting_status_text = str(options.waiting_status_text)
	configure_summon(title_text, "", img_path, next_label, enter_waiting)
	if is_node_ready():
		status_label.text = _initial_status_text

func update_waiting_arrivals(arrived_ids: Array) -> void:
	waiting_arrived_ids = arrived_ids.duplicate()
	if is_instance_valid(waiting_screen):
		waiting_screen.configure(waiting_players, waiting_arrived_ids, waiting_status_text)

func configure_summon(name_text: String, class_text: String, image_path: String, next_label: String = "掷骰决定先后手", enter_waiting: bool = false) -> void:
	servant_name = name_text
	servant_class = class_text
	portrait_path = image_path
	continue_label = next_label
	auto_enter_waiting = enter_waiting
	busy = false
	summoned = false
	if not is_node_ready():
		return
	if is_instance_valid(waiting_screen):
		waiting_screen.queue_free()
		waiting_screen = null
	portrait.visible = true
	portrait.modulate.a = 0.0
	servant_title.visible = true
	servant_title.modulate.a = 0.0
	servant_title.text = "%s · %s" % [servant_name, servant_class.capitalize()] if not servant_class.is_empty() else servant_name
	light.visible = true
	status_label.visible = true
	status_label.text = "点击「召唤」回应契约"
	summon_button.visible = true
	summon_button.disabled = false
	summon_button.text = "召唤"
	continue_button.visible = false
	continue_button.text = continue_label
	_apply_portrait()

func configure_waiting(players: Array, arrived_ids: Array, local_id: Variant = null, status_text: String = "") -> void:
	waiting_players = players.duplicate(true)
	waiting_arrived_ids = arrived_ids.duplicate()
	local_wait_id = local_id
	if not status_text.is_empty():
		waiting_status_text = status_text
	if is_instance_valid(waiting_screen):
		waiting_screen.configure(waiting_players, waiting_arrived_ids, waiting_status_text)
		if local_wait_id != null:
			waiting_screen.set_player_arrived(local_wait_id, true)

func enter_waiting_mode() -> void:
	if not is_node_ready():
		return
	portrait.visible = false
	servant_title.visible = false
	status_label.visible = false
	light.visible = false
	summon_button.visible = false
	continue_button.visible = false
	if not is_instance_valid(waiting_screen):
		waiting_screen = WAITING_SCENE.instantiate()
		add_child(waiting_screen)
	waiting_screen.configure(waiting_players, waiting_arrived_ids, waiting_status_text)
	if local_wait_id != null:
		waiting_screen.set_player_arrived(local_wait_id, true)

func start_summon() -> bool:
	if busy or summoned:
		return false
	busy = true
	summon_button.disabled = true
	summon_button.text = "召唤中"
	status_label.text = ""
	portrait.modulate.a = 0.0
	portrait.pivot_offset = portrait.size * 0.5
	portrait.scale = Vector2(0.86, 0.86)
	servant_title.modulate.a = 0.0
	_set_power(0.0)
	if is_instance_valid(_reveal):
		_reveal.kill()
	if is_instance_valid(_sequence):
		_sequence.kill()
	var charge := maxf(charge_seconds, 0.01)
	var hold := maxf(hold_seconds, 0.0)
	var fade := maxf(fade_seconds, 0.01)
	_sequence = create_tween()
	_sequence.tween_method(_set_power, 0.0, 1.0, charge).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_sequence.tween_interval(hold)
	_sequence.tween_method(_set_power, 1.0, 0.0, fade).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_sequence.tween_callback(_finish_summon)
	_reveal = create_tween().set_parallel(true)
	var reveal_dur := minf(maxf(reveal_seconds, 0.01), fade)
	_reveal.tween_property(portrait, "modulate:a", 1.0, reveal_dur).set_delay(charge + hold).set_trans(Tween.TRANS_SINE)
	_reveal.tween_property(portrait, "scale", Vector2.ONE, reveal_dur * 0.85).set_delay(charge + hold).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_reveal.tween_property(servant_title, "modulate:a", 1.0, reveal_dur).set_delay(charge + hold).set_trans(Tween.TRANS_SINE)
	summoning_started.emit()
	return true

func _apply_portrait() -> void:
	var tex: Texture2D = portrait_texture if portrait_texture != null else Art.load_texture(portrait_path)
	portrait.texture = tex
	_ensure_card_frame(portrait)
	if tex == null:
		status_label.text = "从者已回应契约（暂无总览卡素材）"

## 给总览卡补一层克制的暗金卡片边与深色投影，确保矩形卡面与魔法阵背景层次分明。
func _ensure_card_frame(target: TextureRect) -> void:
	if target == null:
		return
	var frame := target.get_node_or_null("CardFrame") as Panel
	if frame == null:
		frame = Panel.new()
		frame.name = "CardFrame"
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.show_behind_parent = true
		frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.02, 0.03, 0.05, 0.94)
		sb.border_color = Color(0.92, 0.80, 0.50, 0.92)
		sb.set_border_width_all(2)
		sb.set_expand_margin_all(3.0)
		sb.shadow_color = Color(0.0, 0.0, 0.0, 0.72)
		sb.shadow_size = 24
		frame.add_theme_stylebox_override("panel", sb)
		target.add_child(frame)
	frame.visible = target.texture != null

func _set_power(value: float) -> void:
	summon_power = clampf(value, 0.0, 1.0)
	sigil.material.set_shader_parameter("glow", lerpf(idle_glow, maxf(peak_glow, idle_glow), summon_power))
	light.material.set_shader_parameter("strength", summon_power)

func _finish_summon() -> void:
	_set_power(0.0)
	portrait.modulate.a = 1.0
	portrait.scale = Vector2.ONE
	servant_title.modulate.a = 1.0
	busy = false
	summoned = true
	summon_button.disabled = true
	summon_button.visible = false
	var base_text := "契约已成 · %s" % servant_name if not servant_name.is_empty() else "召唤完成"
	_post_reveal_token += 1
	var token := _post_reveal_token
	if auto_enter_waiting:
		status_label.text = base_text
		if reveal_hold_seconds > 0.0 and is_inside_tree():
			get_tree().create_timer(reveal_hold_seconds).timeout.connect(func():
				if token != _post_reveal_token or not is_inside_tree():
					return
				summoning_finished.emit()
				enter_waiting_mode()
			)
		else:
			summoning_finished.emit()
			enter_waiting_mode()
	elif auto_continue_seconds > 0.0 and is_inside_tree():
		status_label.text = base_text + " · 即将进入战局…"
		continue_button.text = continue_label
		continue_button.visible = true
		summoning_finished.emit()
		get_tree().create_timer(auto_continue_seconds).timeout.connect(func():
			if token != _post_reveal_token or _continue_emitted or not is_inside_tree():
				return
			_continue_emitted = true
			continue_requested.emit()
		)
	else:
		status_label.text = base_text
		summoning_finished.emit()
		continue_button.text = continue_label
		continue_button.visible = true

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_accept") and not event.is_echo():
		if not busy and not summoned:
			start_summon()
			get_viewport().set_input_as_handled()
		elif summoned and continue_button.visible:
			continue_requested.emit()
			get_viewport().set_input_as_handled()
