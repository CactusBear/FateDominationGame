extends RefCounted
## 正式对局 UI 交互增强控制器：
## 集中管理方案 A 局势抽屉悬停展开/收起、左下角从者/御主原地拱弧切牌动画、
## 放大卡保活时序预检以及技能区贴边布局，避免散落状态耦合进 battle_board_v2.gd。

const SelfAndRivalsLayout = preload("res://scripts/game_scene/v2/self_and_rivals_layout.gd")
const SituationAndFlips = preload("res://scripts/game_scene/v2/situation_and_flips.gd")
const HandAndFieldLayout = preload("res://scripts/game_scene/v2/hand_and_field_layout.gd")
const PieceDeployAnim = preload("res://scripts/game_scene/v2/piece_deploy_anim.gd")
const PhaseTransitionBanner = preload("res://scripts/game_scene/v2/phase_transition_banner.gd")
const CardPlayAnim = preload("res://scripts/game_scene/v2/card_play_anim.gd")

var _master_front := false
var _master_lift := 0.0
var _situation_hover := false
var _piece_anim = PieceDeployAnim.new()
var _phase_banner = PhaseTransitionBanner.new()
var _reveal = preload("res://scripts/game_scene/v2/situation_reveal.gd").new()
var _card_play_anim = CardPlayAnim.new()
var _command_spell = preload("res://scripts/game_scene/v2/command_spell_anim.gd").new()
var _true_name_reveal = preload("res://scripts/game_scene/v2/true_name_reveal_anim.gd").new()
var _card_transfer = preload("res://scripts/game_scene/v2/card_transfer_anim.gd").new()


func situation_edge(board: Control) -> float:
	var situ := board.get_node_or_null("Situation") as Control
	return (situ.size.x / 5.0) if situ != null else 40.0


func on_mouse_exit() -> void:
	_situation_hover = false
	_master_front = false


func handle_input(board: Control, event: InputEvent) -> void:
	if not (event is InputEventMouseMotion):
		return
	var rail := board.get_node_or_null("SituationRail") as Control
	var situ := board.get_node_or_null("Situation") as Control
	if situ != null:
		var over_rail: bool = rail != null and rail.get_global_rect().has_point(event.position)
		var over_drawer: bool = situ.modulate.a > 0.02 and situ.get_global_rect().has_point(event.position)
		_situation_hover = over_rail or over_drawer
	var sv := board.get_node_or_null("Self/ServantCard") as Control
	var mc := board.get_node_or_null("Self/MasterCard") as Control
	if sv != null and mc != null:
		var sv_rect: Rect2 = sv.get_global_rect()
		var mc_rect: Rect2 = mc.get_global_rect()
		if _master_front:
			_master_front = mc_rect.has_point(event.position)
		else:
			_master_front = mc_rect.has_point(event.position) and not sv_rect.has_point(event.position)


func update_process(board: Control, delta: float) -> void:
	var modal_open: bool = board._native_modal_visible()
	var view: Dictionary = board._source.read_view() if board._source != null else {}
	var replay_or_over: bool = (board.network_session != null and board.network_session.get("read_only_replay") == true) or bool(view.get("game_over", false))
	if not _true_name_reveal.is_busy() or replay_or_over:
		_command_spell.sync(board, view, delta)
	_true_name_reveal.sync(board, view, delta, _command_spell.is_busy())
	_card_transfer.sync(board, view)
	_reveal.sync(board, view, delta, modal_open or board._is_paused() or _phase_banner.is_visible())
	_update_situation_drawer(board, delta, modal_open)
	_update_master_swap_anim(board, delta, modal_open)
	SelfAndRivalsLayout.sync_self_master_and_skills(board, view)

func revealing_situation() -> bool:
	return _reveal.playing()


func sync_overlays(board: Control) -> void:
	SelfAndRivalsLayout.sync_self_master_and_skills(board)


func sync_piece_deploy(board: Control, view: Dictionary) -> void:
	_piece_anim.sync_view(board, view)


func reset_piece_deploy() -> void:
	_piece_anim.reset()


func is_piece_anim_busy() -> bool:
	return _piece_anim.is_busy()


func play_phase_transition(board: Control, phase_name: String, phase_cn: String, round_num: int, is_climax: bool, completed: Callable = Callable()) -> void:
	_phase_banner.play(board, phase_name, phase_cn, round_num, is_climax, completed)


func stop_phase_transition() -> void:
	_phase_banner.stop()


func is_phase_transition_visible() -> bool:
	return _phase_banner.is_visible() or _reveal.playing()


func phase_transition_duration() -> float:
	return PhaseTransitionBanner.total_duration()


func play_card_takeoff(board: Control, fly_layer: Control, slot: Control, card, pid: int, strip_idx: int, start_center: Vector2) -> void:
	await _card_play_anim.play_takeoff(board, fly_layer, slot, card, pid, strip_idx, start_center)


func is_card_play_anim_busy() -> bool:
	return _card_play_anim.is_busy() or _command_spell.is_busy() or _true_name_reveal.is_busy()


func card_play_duration() -> float:
	return CardPlayAnim.FLY_SECONDS


func card_play_interval() -> float:
	return CardPlayAnim.FLY_INTERVAL


func handles_landing_sfx() -> bool:
	return true

func hide_skill_tooltip(board: Control) -> void:
	var tip := board.get_node_or_null("SkillDetailTip") as Control
	if tip != null:
		tip.set_meta("pinned", false)
		tip.hide()


func layout_zone_flush(board: Control, entries: Array, template: String, left: float, right: float, base_layout: Callable) -> void:
	var is_left := right < board.size.x * 0.5
	var band_left := left
	var band_right := right
	if is_left:
		band_left = board._self.get_global_rect().end.x + board.HELD_GAP
		band_right = board.size.x * 0.5 - 210.0
	else:
		band_left = board.size.x * 0.5 + 210.0
		var play_btn := board.get_node_or_null("Ops/PlayButton") as Control
		if play_btn != null and play_btn.visible:
			band_right = play_btn.get_global_rect().position.x - board.HELD_GAP
	base_layout.call(entries, template, band_left, band_right, "zone")
	if entries.is_empty():
		return
	var min_x := INF
	var max_end_x := -INF
	var slots: Array[Control] = []
	var card_w := (board._tpl.get_node(template) as Control).size.x
	for entry: Dictionary in entries:
		var slot: Control = board._held_slot(entry.card, template)
		if slot != null and slot.has_meta("rest_position"):
			var rx: float = (slot.get_meta("rest_position") as Vector2).x
			min_x = minf(min_x, rx)
			max_end_x = maxf(max_end_x, rx + card_w)
			slots.append(slot)
	if slots.is_empty():
		return
	var shift := (band_left - min_x) if is_left else (band_right - max_end_x)
	for slot in slots:
		var r: Vector2 = slot.get_meta("rest_position")
		r.x += shift
		slot.set_meta("rest_position", r)
		slot.position.x = r.x


func _update_situation_drawer(board: Control, delta: float, modal_open: bool) -> void:
	var drawer := board.get_node_or_null("Situation") as Control
	if drawer == null:
		return
	var closed := situation_edge(board) - drawer.size.x
	var reveal := _situation_hover and not modal_open
	drawer.position.x = move_toward(drawer.position.x, 0.0 if reveal else closed, delta * 1200.0)
	var open_ratio := clampf((drawer.position.x - closed) / maxf(1.0, -closed), 0.0, 1.0)
	drawer.modulate.a = clampf((open_ratio - 0.04) / 0.76, 0.0, 1.0)
	drawer.mouse_filter = Control.MOUSE_FILTER_STOP if open_ratio > 0.02 else Control.MOUSE_FILTER_IGNORE
	var rail := board.get_node_or_null("SituationRail") as CanvasItem
	if rail != null:
		var collapsed_alpha := clampf(1.0 - open_ratio * 2.5, 0.0, 1.0)
		for rn in ["RailHeaderWash", "RailTopAccent", "RailTitle", "RailTick", "RailChevron"]:
			var r_item := rail.get_node_or_null(rn) as CanvasItem
			if r_item != null:
				r_item.modulate.a = collapsed_alpha
	var title_tag := drawer.get_node_or_null("Title") as CanvasItem
	if title_tag != null:
		title_tag.visible = false


func _update_master_swap_anim(board: Control, delta: float, modal_open: bool) -> void:
	var self_panel := board.get_node_or_null("Self") as Control
	var sv := board.get_node_or_null("Self/ServantCard") as Control
	var mc := board.get_node_or_null("Self/MasterCard") as Control
	if self_panel == null or sv == null or mc == null:
		return
	var target_lift := 1.0 if (_master_front and not modal_open) else 0.0
	_master_lift = move_toward(_master_lift, target_lift, delta * 6.5)
	var t := _master_lift * _master_lift * (3.0 - 2.0 * _master_lift)
	var arc := sin(_master_lift * PI) * 14.0
	sv.pivot_offset = sv.size * 0.5
	mc.pivot_offset = mc.size * 0.5
	var sv_base := Vector2(12.0, 26.0)
	var mc_base := Vector2(12.0 + sv.size.x * 0.30, 38.0)
	mc.position = mc_base.lerp(Vector2(mc_base.x - 4.0, sv_base.y), t) + Vector2(0.0, -arc)
	sv.position = sv_base.lerp(Vector2(sv_base.x, sv_base.y + 8.0), t)
	mc.scale = Vector2.ONE.lerp(Vector2(1.03, 1.03), t)
	sv.scale = Vector2.ONE.lerp(Vector2(0.96, 0.96), t)
	sv.modulate = Color.WHITE.lerp(Color(0.76, 0.78, 0.84, 1.0), t)
	var show_master_on_top := _master_lift >= 0.40
	var desired_top: Control = mc if show_master_on_top else sv
	var desired_back: Control = sv if show_master_on_top else mc
	desired_top.z_index = 4
	desired_back.z_index = 1
	if desired_top.get_index() < desired_back.get_index():
		self_panel.move_child(desired_top, desired_back.get_index())
	var mtag := mc.get_node_or_null("MasterEdgeTag") as CanvasItem
	if mtag != null:
		mtag.modulate.a = clampf(1.0 - _master_lift * 2.5, 0.0, 1.0)
	var sv_class := sv.get_node_or_null("Class") as CanvasItem
	if sv_class != null:
		sv_class.modulate.a = clampf(1.0 - t * 1.4, 0.0, 1.0)
