extends Control

## 战板互动教学适配器。
## 只读 NetworkBattleSource 的真实视图、动作、待决选择与选牌预览，通过 SpotlightOverlay 聚焦当前必须操作的目标。
## 不修改规则逻辑，不替玩家提交任何对局命令；所有真实操作仍由战板原有控件完成。

const Spotlight = preload("res://scripts/game_scene/tutorial/spotlight_overlay.gd")
const Targets = preload("res://scripts/game_scene/tutorial/battle_target_resolver.gd")
const Steps = preload("res://scripts/game_scene/tutorial/battle_step_builder.gd")
const First = preload("res://scripts/game_scene/tutorial/first_round.gd")

const OBSTRUCTIONS := ["HoverZoom", "HoverDesc", "LogBrowser", "CardBrowser", "ModalLayer/OpponentDrawer", "ModalLayer/PauseMenu"]
const COMPLETABLE := ["deploy", "move", "cards", "tactical_confirm", "pending_location", "pending_active", "pending_player", "pending_card", "pending", "broadcast", "end"]

var board: Control
var source
var guide_panel: Control
var _overlay: Spotlight
var _step_id := "idle"
var _last_step_id := ""
var _alt_tip_dismissed := false
var _alt_used_once := false
var _alt_zoom_seen := false
var _help_open := false
var _last_blocking := false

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
	if source != null and not source.changed.is_connected(_refresh):
		source.changed.connect(_refresh)
	set_process(true)
	set_process_input(true)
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
		_alt_tip_dismissed = true
		_overlay.show_feedback("✓ 随时可按住 Alt 划过卡牌快速放大查看", 1.5)
	_refresh()

func _process(_delta: float) -> void:
	if not is_inside_tree() or not is_instance_valid(board):
		return
	var hz := board.get_node_or_null("HoverZoom") as Control
	var zoom_visible := hz != null and hz.is_visible_in_tree()
	if _step_id == "intro_cards" and not _alt_used_once:
		if zoom_visible and Input.is_key_pressed(KEY_ALT):
			_alt_zoom_seen = true
		elif _alt_zoom_seen and not Input.is_key_pressed(KEY_ALT):
			_alt_used_once = true
			_alt_tip_dismissed = true
			_overlay.show_feedback("✓ 学会看牌了！随时按住 Alt 划过牌面可即时放大", 1.8)
	_refresh()

func _refresh() -> void:
	if not is_inside_tree() or not is_instance_valid(board) or source == null or _overlay == null:
		return
	if _has_obstruction() or (_help_open and is_instance_valid(guide_panel) and guide_panel.is_visible_in_tree()):
		_overlay.clear_step()
		_last_blocking = false
		return
	var view: Dictionary = source.read_view()
	if view.is_empty():
		_overlay.clear_step()
		_last_blocking = false
		return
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
	_handle_turn_actions(view)

func _has_obstruction() -> bool:
	for path in OBSTRUCTIONS:
		var node := board.get_node_or_null(path) as Control
		if node != null and node.is_visible_in_tree():
			if path == "HoverZoom" and _step_id in ["cards", "intro_cards"]:
				continue
			return true
	# 退出/保存投票层或原生存档/退出确认弹窗可见时，立刻让出输入与遮罩，避免教程拦截“知道了/退出/取消”
	var save_exit_ui = board.get("_save_exit_ui")
	if is_instance_valid(save_exit_ui):
		if save_exit_ui.has_method("blocks_input") and bool(save_exit_ui.call("blocks_input")):
			return true
		for dlg_prop in ["_leave_prompt", "_force_prompt"]:
			var dlg = save_exit_ui.get(dlg_prop)
			if is_instance_valid(dlg) and dlg is Window and dlg.visible:
				return true
	var save_layer := board.get_node_or_null("SaveExitLayer") as CanvasLayer
	if save_layer != null:
		var ov := save_layer.get_node_or_null("Overlay") as Control
		if ov != null and ov.visible:
			return true
	return false

func _handle_turn_actions(view: Dictionary) -> void:
	var actions: Dictionary = source.read_actions()
	var turn := int(view.get("round", 1))
	var phase := str(view.get("phase", ""))
	if int(view.get("current_player", -1)) != int(view.get("observer", -2)):
		_commit_step("wait", {}, false)
		return

	var deploy: Array = actions.get("deploy_areas", [])
	if turn == 1 and not _alt_tip_dismissed and not deploy.is_empty():
		var hand_rects := Targets.all_hand_rects(board, _overlay)
		if not hand_rects.is_empty():
			var pass_intro := hand_rects.duplicate()
			var toast_node := board.get_node_or_null("Toast") as Control
			if toast_node != null and toast_node.is_visible_in_tree():
				pass_intro.append(_overlay.rect_in_overlay(toast_node, 0.0))
			var hz_intro := board.get_node_or_null("HoverZoom") as Control
			var lit_intro: Array = []
			if hz_intro != null and hz_intro.is_visible_in_tree():
				lit_intro.append(_overlay.rect_in_overlay(hz_intro, 4.0))
			_commit_step("intro_cards", {
				"badge": "欢迎来到战场 · 先学会看牌",
				"title": "欢迎进入冬木战场！先试试按住 Alt 放大看看手牌吧",
				"body": "操作小技巧：按住【Alt】划过下方任意手牌（或悬停 1 秒）即可弹出高清大图；松开 Alt 后右键大图还能打开完整效果文字。左上局势牌、场中事件牌同样适用！试完松开 Alt 或点右上「知道了，去部署」继续。",
				"focus_rects": hand_rects, "lit_rects": lit_intro, "pass_rects": pass_intro,
				"dim": true, "show_skip": true, "skip_label": "知道了，去部署",
				"show_help": false, "help_active": _help_open, "anchor": "auto" if not lit_intro.is_empty() else "above_focus",
				"top_safe": 240.0,
			}, true)
			return

	var effects: Array = actions.get("effects", [])
	for eff in effects:
		if eff is Dictionary and bool(eff.get("required", false)):
			var eff_rects := Targets.effect_source_rects(board, _overlay, [int(eff.get("id", -1))])
			_commit_step("required_effect", {
				"badge": "必须处理",
				"title": "先发动「%s」" % str(eff.get("label", "当前能力")),
				"body": "本阶段要求先完成此能力，点击高亮来源触发选择。",
				"focus_rects": eff_rects, "pass_rects": eff_rects,
				"dim": not eff_rects.is_empty(), "show_help": false, "help_active": _help_open, "anchor": "auto",
			}, not eff_rects.is_empty())
			return

	if not deploy.is_empty():
		_apply_built(Steps.build_deploy(board, _overlay, view, deploy, turn, _help_open))
		return

	var group: Dictionary = source.read_group_preview([], [])
	var preview_data: Dictionary = group.get("preview", {})
	var selected_cards: Array = group.get("cards", [])
	var candidates: Array = preview_data.get("candidates", [])
	var valid_candidates := candidates.filter(func(item): return item is Dictionary and int(item.get("id", -1)) >= 0)
	var action_cards: Array = actions.get("cards", [])
	var move_costs: Dictionary = actions.get("move_costs", {})
	var move_targets: Array = actions.get("move_areas", []).filter(func(id): return move_costs.has(str(id)))

	if phase == "action" and (not selected_cards.is_empty() or not valid_candidates.is_empty() or not action_cards.is_empty()):
		_apply_built(Steps.build_cards(board, _overlay, view, actions, group, preview_data, selected_cards, valid_candidates, action_cards, move_targets, move_costs, effects, turn, _help_open))
		return

	if not move_targets.is_empty():
		var move_info := Targets.strip_rects_for_ids(board, _overlay, move_targets)
		var end_btn := board.get_node_or_null("Ops/EndButton") as Button
		var pass_list: Array = move_info.pass_rects.duplicate()
		if end_btn != null and end_btn.is_visible_in_tree() and not end_btn.disabled:
			pass_list.append(_overlay.rect_in_overlay(end_btn, 6.0))
		_commit_step("move", {
			"badge": "第 %d 回合 · 移动" % turn,
			"title": "想转换阵地吗？点发光战区移动，或点「结束阶段」留守",
			"body": "移动规则：可移动到【%s】（括号内为魔力消耗）。沿工房→深山町→新都→侦察单向移动；去【侦察】虽无战斗竞争，但结算可稳拿 2 战果。不想移动直接点右下「结束阶段」。" % First.destinations(view, move_targets, move_costs),
			"focus_rects": move_info.focus, "pass_rects": Targets.with_browse_controls(board, _overlay, pass_list),
			"dim": false, "show_help": false, "help_active": _help_open, "anchor": "bottom",
		}, false)
		return

	var end_button := board.get_node_or_null("Ops/EndButton") as Button
	if end_button != null and end_button.is_visible_in_tree() and not end_button.disabled and bool(actions.get("can_end", false)):
		var end_rect := _overlay.rect_in_overlay(end_button, 8.0)
		var pass3: Array = [end_rect]
		pass3.append_array(Targets.effect_source_rects(board, _overlay, Targets.all_effect_ids(effects)))
		var title := "做得很好！点右下「结束阶段」继续吧"
		var tip := "教学模式不会替你自动跳阶段——确认没有想发动的能力后，点击右下「结束阶段」把行动权交给下一位玩家。"
		var badge := "第 %d 回合 · 结束阶段" % turn
		if phase == "prepare":
			badge = "第 %d 回合 · 准备阶段" % turn
			title = "欢迎来到第 %d 回合！先认识一下【准备阶段】" % turn if turn == 1 else "第 %d 回合开始啦，检查本回合局势与手牌吧" % turn
			var sit_name := str(view.get("situation", {}).get("name", ""))
			var sit_note := ("（当前局势「%s」，可按住 Alt 查看其具体效果）" % sit_name) if not sit_name.is_empty() else ""
			tip = ("准备规则：每回合开始会翻开左侧【局势牌】并补齐手牌，同时发放基础魔力%s。点顶部头像可看任意玩家详情，准备就绪就点右下「结束阶段」进入前哨部署！" % sit_note) if turn == 1 else "每回合准备阶段都会翻开新局势并补牌。你可以先按住 Alt 看看左侧新局势牌，再点右下「结束阶段」。"
		elif phase == "outpost":
			badge = "第 %d 回合 · 前哨完成" % turn
			title = "落子完成！点右下「结束阶段」进入行动出牌"
			tip = "你已经顺利入驻战区并获得了对应收益（魔术工房补魔 / 战场抢占先手席位）。确认无其他前哨能力要发动后，点击右下「结束阶段」吧。"
		elif phase == "battle":
			badge = "第 %d 回合 · 战斗阶段" % turn
			title = "战斗即将打响！确认无额外能力后点「结束阶段」"
			tip = "战斗结算规则：按各战区【威力总和】决出胜者。深山町竞争 +2 战果、新都竞争 +3 战果（2 人及以上参战计竞争，最高威力并列向上取整均分），另加事件牌战果。不想再发动令咒或技能，就点右下「结束阶段」观看结算吧！"
		elif not effects.is_empty() and effects[0] is Dictionary:
			tip = "本阶段常规操作已完成！你还可以触发左下或手牌高亮的「%s」（例如令咒补魔/强化），或者直接点右下「结束阶段」结束本阶段。" % str(effects[0].get("label", "能力"))
		_commit_step("end", {
			"badge": badge, "title": title, "body": tip,
			"focus_rects": [end_rect], "pass_rects": Targets.with_browse_controls(board, _overlay, pass3),
			"dim": turn == 1, "show_help": false, "help_active": _help_open, "anchor": "auto",
		}, turn == 1)
		return

	_commit_step("wait", {}, false)

func _apply_built(spec: Dictionary) -> void:
	_commit_step(str(spec.get("id", "idle")), spec.get("payload", {}), bool(spec.get("strict_lock", false)))

func _commit_step(id: String, payload: Dictionary, strict_lock: bool) -> void:
	var previous := _last_step_id
	_step_id = id
	_last_blocking = strict_lock
	if previous != id and previous in COMPLETABLE and not _is_mid_transition(previous, id):
		_overlay.show_feedback("✓ " + _step_done_text(previous))
	_last_step_id = id
	if payload.is_empty():
		_overlay.clear_step()
	else:
		_overlay.configure_step(payload)

func _is_mid_transition(previous: String, next: String) -> bool:
	return (previous in ["deploy", "move"] and next == "tactical_confirm") \
		or (previous == "tactical_confirm" and next in ["deploy", "move"]) \
		or (previous == "broadcast" and next == "broadcast_wait")

func _step_done_text(id: String) -> String:
	match id:
		"deploy": return "部署完成"
		"move": return "移动完成"
		"cards": return "出牌已提交"
		"tactical_confirm": return "命令已确认"
		"pending", "pending_location", "pending_active", "pending_player", "pending_card": return "效果选择完成"
		"broadcast": return "战报已确认"
		"end": return "阶段已推进"
	return "进入下一步"

func _input(event: InputEvent) -> void:
	handle_input(event)

func handle_input(event: InputEvent) -> bool:
	if _overlay == null:
		return false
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
