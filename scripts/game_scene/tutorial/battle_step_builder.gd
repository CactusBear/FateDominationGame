extends RefCounted

## 战板教学步骤构建器：按当前只读视图与目标矩形生成每一步的引导数据字典，不直接持有节点状态。

const Targets = preload("res://scripts/game_scene/tutorial/battle_target_resolver.gd")
const First = preload("res://scripts/game_scene/tutorial/first_round.gd")
const Lessons = preload("res://scripts/game_scene/tutorial/match_lessons.gd")
const Diagrams = preload("res://scripts/game_scene/tutorial/tutorial_diagrams.gd")

static func build_game_over(board: Control, overlay, view: Dictionary, help_open: bool) -> Dictionary:
	var ending: Array = Lessons._ending(view, Targets.my_player(view))
	var ret_btn := Targets.find_return_button(board)
	var focus: Array = []
	var pass_list: Array = []
	if ret_btn != null:
		var r: Rect2 = overlay.rect_in_overlay(ret_btn, 8.0)
		focus.append(r)
		pass_list.append(r)
	var board_btn := board.get_node_or_null("Top/BoardButton") as Control
	if board_btn != null and board_btn.is_visible_in_tree():
		pass_list.append(overlay.rect_in_overlay(board_btn, 4.0))
	return _step("game_over", false, {
		"badge": "圣杯战争落幕", "title": str(ending[0]),
		"body": ending[1],
		"focus_rects": focus, "pass_rects": pass_list, "dim": false,
		"show_help": false, "help_active": help_open, "anchor": "bottom",
	})

static func build_score_reveal(board: Control, overlay, help_open: bool) -> Dictionary:
	var skip := board.get_node_or_null("ScoreReveal/Skip") as Button
	var focus: Array = []
	var pass_list: Array = []
	if skip != null and skip.is_visible_in_tree() and not skip.disabled:
		var r: Rect2 = overlay.rect_in_overlay(skip, 8.0)
		focus.append(r)
		pass_list.append(r)
	return _step("score_reveal", false, {
		"badge": "战斗结算", "title": "看胜者分到了多少战果",
		"body": "胜者拿事件战果。交战获胜通常另得战场奖励，深山町 +2、新都 +3。并列胜者平分总战果，各自向上取整。",
		"focus_rects": focus, "pass_rects": pass_list, "dim": false,
		"show_help": false, "help_active": help_open, "anchor": "bottom",
	})

static func build_broadcast(board: Control, overlay, view: Dictionary, help_open: bool) -> Dictionary:
	var continue_btn := board.get_node_or_null("BattleBroadcast/ContinueBtn") as Button
	var area_scroll := board.get_node_or_null("BattleBroadcast/AreaScroll") as Control
	var report: Array = Lessons._report(view)
	var turn := int(view.get("round", 1))
	var extra_rule := ""
	if turn == 1:
		extra_rule = "\n战果会累积。" + Diagrams.CUTOFF
	elif not Lessons.stakes(view).is_empty():
		extra_rule = "\n" + Lessons.stakes(view)
	if continue_btn != null and continue_btn.is_visible_in_tree() and not continue_btn.disabled:
		var btn_rect: Rect2 = overlay.rect_in_overlay(continue_btn, 8.0)
		var pass_list: Array = [btn_rect]
		if area_scroll != null and area_scroll.is_visible_in_tree():
			pass_list.append(overlay.rect_in_overlay(area_scroll, 0.0))
		return _step("broadcast", true, {
			"badge": "第 %d 回合 · 战报总览" % turn, "title": str(report[0]),
			"body": str(report[1]) + extra_rule,
			"focus_rects": [btn_rect], "pass_rects": pass_list, "dim": false,
			"show_help": false, "help_active": help_open, "anchor": "top_left", "show_arrow": false,
			"max_width": 340.0,
		})
	return _step("broadcast_wait", false, {
		"badge": "第 %d 回合 · 战报总览" % turn, "title": str(report[0]), "body": "正在同步其他参战者的确认，马上进入下一回合。",
		"focus_rects": [], "pass_rects": [], "dim": false,
		"show_help": false, "help_active": help_open, "anchor": "top_left",
		"max_width": 340.0,
	})

static func build_tactical_confirm(board: Control, overlay, help_open: bool) -> Dictionary:
	var modal := board.get_node_or_null("ModalLayer/TacticalConfirm") as Control
	var confirm := board.get_node_or_null("ModalLayer/TacticalConfirm/Box/ButtonsRow/BtnConfirmAction") as Button
	var cancel := board.get_node_or_null("ModalLayer/TacticalConfirm/Box/ButtonsRow/BtnCancelAction") as Button
	var is_effect := int(board.get("_effect_prompt_id")) > 0
	var focus: Array = []
	var lit_list: Array = []
	var pass_list: Array = []
	if modal != null and modal.is_visible_in_tree():
		var mr: Rect2 = overlay.rect_in_overlay(modal, 8.0)
		lit_list.append(mr)
		pass_list.append(mr)
	if confirm != null and confirm.is_visible_in_tree() and not confirm.disabled:
		var cr: Rect2 = overlay.rect_in_overlay(confirm, 6.0)
		focus.append(cr)
		pass_list.append(cr)
	if cancel != null and cancel.is_visible_in_tree() and not cancel.disabled:
		var canr: Rect2 = overlay.rect_in_overlay(cancel, 6.0)
		pass_list.append(canr)
		if focus.is_empty():
			focus.append(canr)
	var action: Dictionary = board.get("_pending_tactical_action")
	var title := "查看提示后返回"
	var body := "按弹窗提示调整选择。"
	if is_effect:
		title = Lessons.PROMPT[0]
		body = Lessons.PROMPT[1]
	elif action.get("type") == "move":
		title = "移动后还够出牌吗？"
		body = "跨区费用会累加。移动会失去原席位的地利，也拿不到新席位的地利。"
	elif action.get("type") == "deploy":
		title = "确认部署，或取消重选"
		body = "直接部署能取得空席的收益。战场有对手后，通常就不能再靠常规移动离开。"
	return _step("tactical_confirm", true, {
		"badge": "确认你的决定",
		"title": title,
		"body": body,
		"focus_rects": focus, "lit_rects": lit_list, "pass_rects": pass_list, "dim": true,
		"show_help": false, "help_active": help_open, "anchor": "below_focus",
	})

static func build_pending(board: Control, overlay, pending: Dictionary, help_open: bool) -> Dictionary:
	var kind := str(pending.get("kind", "pending"))
	var info: Array = Lessons._choice(pending)
	var focus: Array = []
	var pass_list: Array = []
	var step := "pending"
	match kind:
		"location_choice":
			step = "pending_location"
			var strip_rects := Targets.strip_rects_for_ids(board, overlay, pending.get("areas", pending.get("options", [])))
			focus = strip_rects.focus
			pass_list = strip_rects.pass_rects
			var cancel := board.get_node_or_null("Hint/LocationCancel") as Control
			if bool(pending.get("allow_cancel", false)) and cancel != null and cancel.is_visible_in_tree():
				var cr: Rect2 = overlay.rect_in_overlay(cancel, 6.0)
				focus.append(cr)
				pass_list.append(cr)
		"active_choice", "player_choice", "card_choice":
			step = "pending_" + kind.split("_")[0]
			var map := {"active_choice": "ModalLayer/EffectChoice", "player_choice": "ModalLayer/PlayerSelect", "card_choice": "ModalLayer/CardSelect"}
			var panel := board.get_node_or_null(str(map[kind])) as Control
			if panel != null and panel.is_visible_in_tree():
				var r: Rect2 = overlay.rect_in_overlay(panel, 8.0)
				focus.append(r)
				pass_list.append(r)
	if focus.is_empty():
		return _step("wait", false, {})
	return _step(step, not focus.is_empty(), {
		"badge": "效果结算 · 轮到你选择", "title": str(info[0]),
		"body": info[1],
		"focus_rects": focus, "pass_rects": pass_list, "dim": not focus.is_empty(),
		"show_help": false, "help_active": help_open, "anchor": "bottom",
	})

static func build_deploy(board: Control, overlay, view: Dictionary, deploy: Array, turn: int, help_open: bool) -> Dictionary:
	var strip_info := Targets.strip_rects_for_ids(board, overlay, deploy)
	var main_idx := int(board.get("_main_area_index"))
	var main_deployable := Targets.is_strip_index_in_ids(board, main_idx, deploy)
	var dest_text := First.destinations(view, deploy)
	var title := "点卷轴空白处部署，或切换地点" if main_deployable else "先展开能部署的卷轴"
	var body := "可选地点有%s。" % dest_text
	var area: Dictionary = view.areas[main_idx] if main_idx >= 0 and main_idx < view.areas.size() else {}
	if not Lessons.stakes(view).is_empty():
		body += "\n" + Lessons.stakes(view)
	elif area.get("name") == "侦察":
		body = "侦察不能直接部署。行动阶段可尝试移动进入，结算时通常得 2 战果。\n先选%s。" % dest_text
	elif main_deployable and area.has("score"):
		body = "事件牌右上桂冠是战果。交战获胜通常另得 %s 战果。直接部署到地利席还能增加威力。" % BaseNumber.display_text(area.score)
		if area.get("area_key") != "shinto":
			body += "\n可切到魔术工房补魔力，或去新都争战果。"
	elif main_deployable and area.get("name") == "魔术工房":
		body = Lessons.workshop_seats(area) + "留在工房不参加战斗。想争战果，可选能部署的战场抢地利。"
	else:
		body += "工房补魔力，战场争战果。"
	if turn == 1 or area.get("area_key") == "shinto":
		body = Lessons.SHINTO_REVEAL_RULE + "\n" + body
	return _step("deploy", turn == 1, {
		"badge": "第 %d 回合 · 前哨部署" % turn, "title": title, "body": body,
		"focus_rects": strip_info.focus, "pass_rects": Targets.with_browse_controls(board, overlay, strip_info.pass_rects),
		"dim": turn == 1, "show_help": false, "help_active": help_open, "anchor": "bottom", "show_arrow": false,
	})

static func build_cards(board: Control, overlay, view: Dictionary, actions: Dictionary, group: Dictionary, preview_data: Dictionary, selected_cards: Array, valid_candidates: Array, action_cards: Array, move_targets: Array, move_costs: Dictionary, effects: Array, turn: int, help_open: bool) -> Dictionary:
	var card_rects := Targets.card_target_rects(board, overlay, action_cards, valid_candidates, selected_cards)
	var play_btn := board.get_node_or_null("Ops/PlayButton") as Button
	var can_submit := play_btn != null and play_btn.is_visible_in_tree() and not play_btn.disabled and bool(preview_data.get("can_submit", false))
	if card_rects.is_empty() and not can_submit and not group.get("waiting", false) and not group.get("submitted", false):
		return {}
	var focus: Array = []
	var pass_list: Array = card_rects.duplicate()
	if not move_targets.is_empty():
		pass_list.append_array(Targets.strip_rects_for_ids(board, overlay, move_targets).pass_rects)
	var activation := Targets.activation_targets(board, overlay, view, effects)
	pass_list.append_array(activation.rects)
	var title := ""
	var body := ""
	if group.get("waiting", false) or group.get("submitted", false):
		title = "正在核对出牌组合"
		body = "整组牌一起付费，等预览更新后再操作。"
	elif can_submit:
		var play_rect: Rect2 = overlay.rect_in_overlay(play_btn, 8.0)
		focus.append(play_rect)
		pass_list.append(play_rect)
		var hidden_cnt := 0
		for h in group.get("hidden", []):
			if bool(h):
				hidden_cnt += 1
		title = "已选 %d 张，暗置 %d 张 · 点「出牌」提交" % [selected_cards.size(), hidden_cnt]
		body = "整组一次支付 %s 点魔力，提交后剩 %s 点魔力。" % [BaseNumber.display_text(preview_data.mana_cost), BaseNumber.display_text(preview_data.remaining_magic)]
		var total = preview_data.get("power_breakdown", {}).get("total")
		if total != null: body += "预计合计威力 %s，战斗阶段还可能变化。" % BaseNumber.display_text(total)
		body += "\n想换牌，再点已选的牌。"
	elif not selected_cards.is_empty():
		focus = card_rects.duplicate()
		if valid_candidates.is_empty():
			title = "这组暂时不能出，再点已选牌撤下"
			body = "检查总费用、牌面限制和明暗。" + Diagrams.SKILL
		else:
			title = "已选 %d 张，继续选牌 · 右键手牌翻面" % selected_cards.size()
			body = Diagrams.FACE if Lessons.my_area(view).has("score") else "这里不比威力。通常可以把两张手牌都暗置，省下魔力，但这两张牌的效果也不会发动。"
	else:
		focus = card_rects.duplicate()
		title = First.MOVE_TITLE + " · 左键选牌" if turn == 1 else "左键选牌，通常同时打出 2 张"
		body = First.MOVE_ROUTE + "\n" if turn == 1 else ""
		var event_tip := Lessons.shinto_revealed(view)
		if not event_tip.is_empty():
			body += event_tip + "\n"
		if turn == 1:
			body += "通常同时打出 2 张。"
		body += Diagrams.SKILL
		if Lessons.my_area(view).has("score"):
			body += "\n" + Diagrams.FACE
		if not move_targets.is_empty():
			body += "\n出牌前可点卷轴移动，括号内是魔力费用。" + First.destinations(view, move_targets, move_costs) + "。"
		elif Lessons.my_area(view).has("score"):
			body += "\n交战时通常不能靠常规移动离开。留意事件牌对属性的限制。"
	var end_btn := board.get_node_or_null("Ops/EndButton") as Button
	if end_btn != null and end_btn.is_visible_in_tree() and not end_btn.disabled and bool(actions.get("can_end", false)):
		pass_list.append(overlay.rect_in_overlay(end_btn, 6.0))
	var lit_cards: Array = card_rects.duplicate() if can_submit else []
	focus.append_array(activation.rects)
	if not activation.instructions.is_empty():
		body += "\n" + "\n".join(activation.instructions)
		if activation.spells:
			body += "\n" + Lessons.SPELL_RULE
	var hover_zoom := board.get_node_or_null("HoverZoom") as Control
	if hover_zoom != null and hover_zoom.is_visible_in_tree():
		var hr: Rect2 = overlay.rect_in_overlay(hover_zoom, 4.0)
		lit_cards.append(hr.grow_individual(150, 0, 150, 0))
		pass_list.append(hr)
	var cost_panel := board.get_node_or_null("ManaCostPreview") as Control
	if cost_panel != null and cost_panel.is_visible_in_tree():
		lit_cards.append(overlay.rect_in_overlay(cost_panel, 4.0))
	var anchor := "auto" if can_submit or not lit_cards.is_empty() else "above_focus"
	var top_safe := 232.0
	if not can_submit and not selected_cards.is_empty():
		anchor = "auto"
		top_safe = 232.0
	return _step("cards", turn == 1, {
		"badge": "第 %d 回合 · 行动出牌" % turn, "title": title, "body": body,
		"focus_rects": focus, "lit_rects": lit_cards, "pass_rects": Targets.with_browse_controls(board, overlay, pass_list),
		"dim": turn == 1, "show_help": false, "help_active": help_open, "anchor": anchor, "top_safe": top_safe,
	})

static func _step(id: String, strict_lock: bool, payload: Dictionary) -> Dictionary:
	return {"id": id, "strict_lock": strict_lock, "payload": payload}
