extends Control

## 战板互动教学适配器。
## 只读 NetworkBattleSource 的真实视图、动作、待决选择与选牌预览，通过 SpotlightOverlay 聚焦当前必须操作的目标。
## 不修改规则逻辑，不替玩家提交任何对局命令；所有真实操作仍由战板原有控件完成。

const Spotlight = preload("res://scripts/game_scene/tutorial/spotlight_overlay.gd")
const Targets = preload("res://scripts/game_scene/tutorial/battle_target_resolver.gd")
const Steps = preload("res://scripts/game_scene/tutorial/battle_step_builder.gd")
const First = preload("res://scripts/game_scene/tutorial/first_round.gd")
const RuleDiagramOverlay = preload("res://scripts/game_scene/tutorial/rule_diagram_overlay.gd")
const TutorialDiagrams = preload("res://scripts/game_scene/tutorial/tutorial_diagrams.gd")
const Lessons = preload("res://scripts/game_scene/tutorial/match_lessons.gd")

const OBSTRUCTIONS := ["HoverDesc", "LogBrowser", "CardBrowser", "CardModificationHistory", "ModalLayer/OpponentDrawer", "PauseLayer/PauseMenu", "ModalLayer/EffectResult"]
var board: Control
var source
var guide_panel: Control
var _overlay: Spotlight
var _diagram: Control
var _diagram_button: Button
var _face := preload("res://scripts/game_scene/tutorial/card_face_guide.gd").new()
var _step_id := "idle"
var _operation_before: Dictionary = {}
var _read_card := false
var _saw_hand_face := false
var _help_open := false
var _last_blocking := false
var _reading_tip: Dictionary = {}
var _reading_until_ms := 0

func setup(owner: Control, reference_panel: Control = null) -> void:
	board = owner
	guide_panel = reference_panel
	name = "InteractiveBattleGuide"
	source = board._source
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 236
	_overlay = Spotlight.new()
	_overlay.name = "Spotlight"
	_overlay.skip_requested.connect(_on_skip_requested)
	_overlay.help_toggled.connect(_on_help_toggled)
	add_child(_overlay)
	add_child(_face)
	_diagram = RuleDiagramOverlay.new()
	_diagram.name = "BattleRuleDiagrams"
	_diagram.visible = false
	_diagram.closed.connect(_on_diagram_closed)
	add_child(_diagram)
	_create_diagram_button()
	if source != null and not source.changed.is_connected(_refresh):
		source.changed.connect(_refresh)
	set_process(true)
	set_process_input(true)
	_refresh()

func _create_diagram_button() -> void:
	_diagram_button = Button.new()
	_diagram_button.name = "TutorialDiagramButton"
	_diagram_button.text = "图解规则"
	_diagram_button.focus_mode = Control.FOCUS_NONE
	_diagram_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_diagram_button.custom_minimum_size = Vector2(98, 34)
	_diagram_button.add_theme_font_override("font", preload("res://assets/fonts/JiangChengJianRenHei.ttf"))
	_diagram_button.add_theme_font_size_override("font_size", 15)
	_diagram_button.add_theme_color_override("font_color", Color("f3d594"))
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.05, 0.07, 0.12, 0.92)
	st.border_color = Color("cfa963")
	st.set_border_width_all(1)
	st.set_corner_radius_all(8)
	st.content_margin_left = 10
	st.content_margin_right = 10
	st.content_margin_top = 4
	st.content_margin_bottom = 4
	_diagram_button.add_theme_stylebox_override("normal", st)
	var st_h := st.duplicate() as StyleBoxFlat
	st_h.bg_color = Color(0.11, 0.14, 0.22, 0.98)
	st_h.border_color = Color("ffe29f")
	_diagram_button.add_theme_stylebox_override("hover", st_h)
	_diagram_button.position = Vector2(16, 152)
	_diagram_button.z_index = 2
	_diagram_button.pressed.connect(open_rule_diagrams)
	add_child(_diagram_button)

func open_rule_diagrams() -> void:
	if _diagram == null or source == null:
		return
	_overlay.clear_step()
	_last_blocking = false
	_face.hide()
	_diagram_button.hide()
	_diagram.show_slides(TutorialDiagrams.review(), "返回对局")

func _fit_diagram_button() -> void:
	if _diagram_button == null:
		return
	var rail := board.get_node_or_null("SituationRail") as Control
	var target_x := 16.0
	var target_y := 184.0
	if rail != null and rail.is_visible_in_tree():
		target_x = 12.0
		target_y = maxf(152.0, rail.position.y - _diagram_button.size.y - 10.0)
	_diagram_button.position = Vector2(target_x, target_y)

func _on_diagram_closed(_completed: bool) -> void:
	_refresh()

func set_help_open(opened: bool) -> void:
	_help_open = opened
	if is_instance_valid(guide_panel):
		if guide_panel.has_method("set_reference_visible"):
			guide_panel.call("set_reference_visible", opened)
		else:
			guide_panel.visible = opened
	_refresh()

func _on_help_toggled() -> void:
	set_help_open(not _help_open)

func _on_skip_requested() -> void:
	if _step_id == "intro_cards":
		_read_card = true
	_refresh()

func _process(_delta: float) -> void:
	if not is_inside_tree() or not is_instance_valid(board):
		return
	_refresh()

func _refresh() -> void:
	if not is_inside_tree() or not is_instance_valid(board) or source == null or _overlay == null:
		return
	_fit_diagram_button()
	if _diagram.is_active(): return
	var zooming: bool = board.get_node("HoverZoom").is_visible_in_tree()
	var blocked := _has_obstruction() or (_help_open and is_instance_valid(guide_panel) and guide_panel.is_visible_in_tree())
	_diagram_button.visible = not blocked and not zooming and not board.get_node("BattleBroadcast").visible and not board.get_node("ModalLayer/TacticalConfirm").visible and source.read_pending().is_empty()
	_face.visible = not blocked and zooming
	if blocked:
		_overlay.clear_step()
		_last_blocking = false
		return
	var view: Dictionary = source.read_view()
	if view.is_empty():
		_face.hide()
		_overlay.clear_step()
		_last_blocking = false
		return
	_track_operation(view)
	var digest := board.get_node_or_null("OpeningDigest") as Control
	if digest != null and digest.visible:
		var round_num := int(view.get("round", 1))
		var phase_name := str(view.get("phase", ""))
		if (round_num > 1 or phase_name == "action" or phase_name == "battle") and digest.has_method("is_expanded") and not bool(digest.call("is_expanded")):
			digest.call("dismiss")
	if bool(view.get("game_over", false)):
		_apply_built(Steps.build_game_over(board, _overlay, view, _help_open))
		return
	var pending: Dictionary = source.read_pending()
	if not pending.is_empty():
		_apply_built(Steps.build_pending(board, _overlay, pending, _help_open))
		return
	var reveal := board.get_node_or_null("ScoreReveal") as Control
	if reveal != null and reveal.is_visible_in_tree():
		_apply_built(Steps.build_score_reveal(board, _overlay, _help_open))
		return
	if board.get_node("BattleBroadcast").is_visible_in_tree():
		_apply_built(Steps.build_broadcast(board, _overlay, view, _help_open))
		return
	if board.get_node("ModalLayer/TacticalConfirm").is_visible_in_tree():
		_apply_built(Steps.build_tactical_confirm(board, _overlay, _help_open))
		return
	var kind := _face.sync(board, view) if zooming else ""
	if zooming and (_step_id not in ["cards", "intro_cards"] or kind not in ["attack", "skill"]):
		_overlay.clear_step()
		_last_blocking = false
		return
	_handle_turn_actions(view, kind)

func _has_obstruction() -> bool:
	var settlement := board.get("_match_settlement") as Control
	if is_instance_valid(settlement) and settlement.is_visible_in_tree():
		return true
	for path in OBSTRUCTIONS:
		var node := board.get_node_or_null(path) as Control
		if node != null and node.is_visible_in_tree():
			return true
	# 退出/保存投票层或原生存档/退出确认弹窗可见时，立刻让出输入与遮罩，避免教程拦截“知道了/退出/取消”
	var save_exit_ui = board.get("_save_exit_ui")
	if is_instance_valid(save_exit_ui):
		if save_exit_ui.has_method("blocks_input") and bool(save_exit_ui.call("blocks_input")):
			return true
		for dlg_prop in ["_leave_prompt", "_force_prompt"]:
			var dlg = save_exit_ui.get(dlg_prop)
			if is_instance_valid(dlg) and dlg is CanvasItem and dlg.visible:
				return true
	var save_layer := board.get_node_or_null("SaveExitLayer") as CanvasLayer
	if save_layer != null:
		var ov := save_layer.get_node_or_null("Overlay") as Control
		if ov != null and ov.visible:
			return true
	return false

func _handle_turn_actions(view: Dictionary, zoom_kind: String) -> void:
	var actions: Dictionary = source.read_actions()
	var turn := int(view.get("round", 1))
	var phase := str(view.get("phase", ""))
	if int(view.get("current_player", -1)) != int(view.get("observer", -2)):
		_commit_step("wait", {}, false)
		return

	var deploy: Array = actions.get("deploy_areas", [])
	if _saw_hand_face and zoom_kind.is_empty(): _read_card = true
	if turn == 1 and not _read_card and not deploy.is_empty():
		var hand_rects := Targets.all_hand_rects(board, _overlay)
		if not hand_rects.is_empty():
			var pass_intro := Targets.with_browse_controls(board, _overlay, hand_rects)
			var lit_intro: Array = []
			var title := "把鼠标停在下方一张牌上，或按住 {zoom_key} 划过"
			var text := "先看这张牌要花多少魔力，再看它能提供多少威力。放大后，图上会标出这两处。"
			if not zoom_kind.is_empty():
				var slot := board.get("_hover_zoom_source") as Control
				_saw_hand_face = _saw_hand_face or board.get_node("Hand").is_ancestor_of(slot)
				var zoom_rect := _overlay.rect_in_overlay(board.get_node("HoverZoom"), 4.0)
				lit_intro.append(zoom_rect.grow_individual(150, 0, 150, 0))
				pass_intro.append(zoom_rect)
				title = "《%s》 · 绿阵看费用，剑徽看基本威力" % slot.get_meta("zoom_title")
				text = TutorialDiagrams.SKILL if zoom_kind == "skill" else "左上角是属性。对照局势和事件，看这张牌能否获得威力加成。"
				text += "\n大图打开后，直接向上滚放大、向下滚缩小。移到大图上右键看说明。若用快捷键打开，请继续按住 {zoom_key}。"
			_commit_step("intro_cards", {
				"badge": "前哨 · 先看牌", "title": title, "body": text,
				"focus_rects": hand_rects, "lit_rects": lit_intro, "pass_rects": pass_intro,
				"dim": true, "show_skip": true, "skip_label": "去部署",
				"show_help": false, "help_active": _help_open, "anchor": "auto" if not lit_intro.is_empty() else "above_focus",
				"top_safe": 240.0,
			}, true)
			return

	var effects: Array = actions.get("effects", [])
	for eff in effects:
		if eff is Dictionary and bool(eff.get("required", false)):
			var required := Targets.activation_targets(board, _overlay, view, [eff])
			if required.rects.is_empty():
				_commit_step("wait", {}, false)
				return
			_commit_step("required_effect", {
				"badge": "必须处理",
				"title": "先发动「%s」" % str(eff.get("label", "当前能力")),
				"body": "\n".join(required.instructions),
				"focus_rects": required.rects, "pass_rects": required.rects,
				"dim": true, "show_help": false, "help_active": _help_open, "anchor": "auto",
			}, true)
			return

	if not deploy.is_empty():
		_apply_built(Steps.build_deploy(board, _overlay, view, deploy, turn, _help_open))
		return

	var group: Dictionary = source.read_group_preview([], [])
	var preview_data: Dictionary = group.get("preview", {})
	var selected_cards: Array = group.get("cards", [])
	var candidates: Array = preview_data.get("candidates", [])
	var valid_candidates := candidates.filter(func(item): return item is Dictionary and not item.get("modes", []).is_empty())
	var action_cards: Array = []
	if preview_data.is_empty() and not group.get("waiting", false) and not group.get("submitted", false):
		action_cards = actions.get("cards", [])
	var move_costs: Dictionary = actions.get("move_costs", {})
	var move_targets: Array = actions.get("move_areas", []).filter(func(id): return move_costs.has(str(id)))

	if phase == "action" and (not selected_cards.is_empty() or not valid_candidates.is_empty() or not action_cards.is_empty()):
		var cards_step := Steps.build_cards(board, _overlay, view, actions, group, preview_data, selected_cards, valid_candidates, action_cards, move_targets, move_costs, effects, turn, _help_open)
		if not cards_step.is_empty():
			_apply_built(cards_step)
			return

	var end_button := board.get_node_or_null("Ops/EndButton") as Button
	var can_end := end_button != null and not end_button.disabled and end_button.is_visible_in_tree() and bool(actions.get("can_end", false))
	var activation := Targets.activation_targets(board, _overlay, view, effects)
	if not activation.rects.is_empty():
		var pass_list: Array = activation.rects.duplicate()
		var instructions := "\n".join(activation.instructions)
		if activation.spells:
			instructions += "\n" + Lessons.SPELL_RULE
		if can_end:
			pass_list.append(_overlay.rect_in_overlay(end_button, 0.0))
			instructions += "\n也可以保留令咒，点「结束阶段」。" if activation.spells else "\n也可以直接点「结束阶段」。"
		_commit_step("activate", {
			"badge": "第 %d 回合 · %s" % [turn, board.PHASE_NAMES.get(phase, "")],
			"title": "要用令咒吗？" if activation.spells and activation.instructions.size() == 1 else "现在可以发动能力",
			"body": instructions,
			"focus_rects": activation.rects, "pass_rects": pass_list,
			"dim": false, "show_help": false, "help_active": _help_open, "anchor": "auto", "top_safe": 236.0,
		}, false)
		return

	if not move_targets.is_empty():
		var move_info := Targets.strip_rects_for_ids(board, _overlay, move_targets)
		var pass_list: Array = move_info.pass_rects.duplicate()
		if can_end:
			pass_list.append(_overlay.rect_in_overlay(end_button, 6.0))
		_commit_step("move", {
			"badge": "第 %d 回合 · 移动" % turn,
			"title": First.MOVE_TITLE,
			"body": First.MOVE_ROUTE + "\n点卷轴查看移动选项。括号内为魔力费用。%s。移动后不获得新席位的地利。" % First.destinations(view, move_targets, move_costs) + ("也可点「结束阶段」留在原地。" if can_end else ""),
			"focus_rects": move_info.focus, "pass_rects": Targets.with_browse_controls(board, _overlay, pass_list),
			"dim": false, "show_help": false, "help_active": _help_open, "anchor": "bottom",
		}, false)
		return

	if can_end:
		var end_rect := _overlay.rect_in_overlay(end_button, 8.0)
		var allowed: Array = [end_rect]
		var focus: Array = [end_rect]
		var lit: Array = []
		var tip := Lessons.phase_end(view, effects)
		if phase == "prepare":
			var situation := Targets.visible_rect(board.get_node_or_null("Situation/SituCard") as Control, _overlay)
			if not situation.has_area():
				situation = Targets.visible_rect(board.get_node_or_null("SituationRail") as Control, _overlay)
			if situation.has_area():
				focus = [situation]
				allowed.append(situation)
				lit.append(end_rect)
		allowed.append_array(lit)
		_commit_step("end", {
			"badge": "第 %d 回合 · %s" % [turn, board.PHASE_NAMES.get(phase, "")], "title": tip[0], "body": tip[1], "lit_rects": lit,
			"focus_rects": focus, "pass_rects": Targets.with_browse_controls(board, _overlay, allowed),
			"dim": turn == 1 and phase not in ["action", "battle"], "show_help": false, "help_active": _help_open, "anchor": "auto", "top_safe": 236.0,
		}, turn == 1)
		return

	_commit_step("wait", {}, false)

func _apply_built(spec: Dictionary) -> void:
	_commit_step(str(spec.get("id", "idle")), spec.get("payload", {}), bool(spec.get("strict_lock", false)))

func _commit_step(id: String, payload: Dictionary, strict_lock: bool) -> void:
	_step_id = id
	_last_blocking = strict_lock
	if payload.is_empty():
		if Time.get_ticks_msec() < _reading_until_ms:
			_overlay.configure_step(_reading_tip)
		else:
			_reading_tip.clear()
			_overlay.clear_step()
	else:
		var body := str(payload.get("body", ""))
		var title := str(payload.get("title", ""))
		if body != _reading_tip.get("body", "") or title != _reading_tip.get("title", ""):
			_reading_tip = {"badge": payload.get("badge", ""), "title": title, "body": body, "dim": false, "anchor": "bottom", "passive": true}
			var seconds := clampf(body.length() / 9.0, 0.0, 16.0) if body.length() >= 45 else 0.0
			_reading_until_ms = Time.get_ticks_msec() + int(seconds * 1000.0)
		_overlay.configure_step(payload)

func _track_operation(view: Dictionary) -> void:
	if not source.read_pending().is_empty():
		return
	var me := Targets.my_player(view)
	var turn := [view.get("round"), view.get("phase"), view.get("current_player"), view.get("observer")]
	var location := int(me.get("location", 0))
	var played: Array = me.get("played_cards", []).map(func(card): return card.get("id", 0))
	if _operation_before.get("turn") == turn:
		var prior_step: String = _operation_before.step
		if prior_step in ["deploy", "move"] and location > 0 and location != _operation_before.location:
			_overlay.show_feedback("✓ 部署完成" if prior_step == "deploy" else "✓ 移动完成")
		elif prior_step == "cards" and not _operation_before.selected.is_empty():
			var previous_cards: Array = _operation_before.played
			if _operation_before.selected.all(func(id): return played.has(id) and not previous_cards.has(id)):
				_overlay.show_feedback("✓ 已打出所选卡牌")
	var watched_step := _step_id
	if _step_id == "tactical_confirm" and _operation_before.get("turn") == turn:
		watched_step = _operation_before.step
	var selected: Array = source.read_group_preview([], []).get("cards", []) if watched_step == "cards" else []
	_operation_before = {"turn": turn, "step": watched_step, "location": location, "played": played, "selected": selected.duplicate()}

func _input(event: InputEvent) -> void:
	handle_input(event)

func handle_input(event: InputEvent) -> bool:
	if _overlay == null:
		return false
	if _diagram != null and _diagram.is_active():
		return false
	if _diagram_button != null and _diagram_button.is_visible_in_tree():
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if _diagram_button.get_global_rect().grow(4.0).has_point(event.position):
				open_rule_diagrams()
				get_viewport().set_input_as_handled()
				return true
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _overlay.handle_card_button_click(event.position):
			get_viewport().set_input_as_handled()
			return true
	if not _last_blocking:
		return false
	if _has_obstruction() or _help_open:
		return false
	if event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
			return false
		if _overlay.is_point_allowed(event.position):
			return false
		_overlay.flash_blocked()
		get_viewport().set_input_as_handled()
		return true
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_ESCAPE, KEY_ALT, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			return false
		get_viewport().set_input_as_handled()
		return true
	return false
