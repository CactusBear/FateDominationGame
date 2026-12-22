extends RefCounted

## 战板教学步骤构建器：按当前只读视图与目标矩形生成每一步的引导数据字典，不直接持有节点状态。

const Targets = preload("res://scripts/game_scene/tutorial/battle_target_resolver.gd")
const First = preload("res://scripts/game_scene/tutorial/first_round.gd")
const Lessons = preload("res://scripts/game_scene/tutorial/match_lessons.gd")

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
		"body": str(ending[1]) + "\n决胜规则：通常由仍在场且累计战果最高者夺杯；并列第一看本回合深山町胜者，否则圣杯溢出全员判负。",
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
		"badge": "战斗结算中", "title": "大战揭晓！正在逐个战区结算威力与战果",
		"body": "战果规则：战场比拼【合计威力 = 明置单牌威力 + 修正 + 地利】。单人占场只拿事件战果；多人争夺时深山町额外 +2 竞争战果、新都 +3；平手则总战果平分向上取整。你可慢慢欣赏，也可点右上「跳过」。",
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
		extra_rule = "\n恭喜完成第 1 回合完整流程！之后每回合先手会顺延轮换；通常在第 8/9/10 回合结束后会按在场排名陆续淘汰落后玩家，并在最终回合决出圣杯归属。"
	elif turn == 7:
		extra_rule = "\n淘汰预告：下一回合结束时通常会迎来首次淘汰，点右上「战果榜」看看自己和前 4 名的差距吧。"
	elif turn in [8, 9, 10]:
		extra_rule = "\n淘汰提醒：通常在第 8/9/10 回合结束效果后，低于在场第 4/3/2 名战果的玩家会被淘汰（同分都保留，部分效果也可能免除淘汰）。"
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
	var desc_lbl := board.get_node_or_null("ModalLayer/TacticalConfirm/Box/ConfirmDesc") as Label
	var desc_text := desc_lbl.text if desc_lbl != null else ""
	var has_cost := desc_text.contains("魔力") or desc_text.contains("消耗")
	var title := "要发动这项能力吗？先看清效果再决定" if is_effect else ("确认消耗魔力移动到这里吗？" if has_cost else "确定把棋子部署到这里吗？")
	var body := Lessons.PROMPT[1] if is_effect else (
		"移动规则：通常沿【工房→深山町→新都→侦察】单向移动并支付魔力，常规移动会失去地利；交战时通常不能移动。确定就点「确认」，想换地点可点「取消」。"
		if has_cost else
		"点「确认」落子进场（部署完成后教学不会自动跳阶段，方便你仔细查看面板与能力）；想换个战区随时可以点「取消」。"
	)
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
		_:
			var modal_layer := board.get_node_or_null("ModalLayer") as Control
			if modal_layer != null and modal_layer.is_visible_in_tree():
				var r4: Rect2 = overlay.rect_in_overlay(modal_layer, 0.0)
				focus.append(r4)
				pass_list.append(r4)
	return _step(step, not focus.is_empty(), {
		"badge": "效果结算 · 轮到你选择", "title": str(info[0]),
		"body": str(info[1]) + "\n结算规则：同批效果先问是否发动并付费，处理时优先级数值小的先生效，同级再看行动顺位。",
		"focus_rects": focus, "pass_rects": pass_list, "dim": not focus.is_empty(),
		"show_help": false, "help_active": help_open, "anchor": "bottom",
	})

static func build_deploy(board: Control, overlay, view: Dictionary, deploy: Array, turn: int, help_open: bool) -> Dictionary:
	var strip_info := Targets.strip_rects_for_ids(board, overlay, deploy)
	var main_idx := int(board.get("_main_area_index"))
	var main_deployable := Targets.is_strip_index_in_ids(board, main_idx, deploy)
	var dest_text := First.destinations(view, deploy)
	var title := "选一处战区落子吧！点当前战区空白处部署，或点右侧卷轴切换" if main_deployable else "点右侧发光的卷轴，展开你想前往的战区"
	var body := "前哨部署规则：当前可部署至【%s】。\n• 魔术工房：安全回复魔力（先到 2 点，后续各 1 点），不发生战斗。\n• 深山町 / 新都：争夺事件牌与竞争战果！深山町事件通常提前公开，新都在行动阶段揭晓，越早部署越容易占到带【地利】的好席位。\n（侦察只有 1 席，通常只能在行动阶段移动进入。）" % dest_text
	if turn > 1 and turn in view.get("state", {}).get("climax_rounds", []):
		body = "高潮回合来啦！第 9~11 回合属于高潮阶段，部分地点会按左侧局势牌受限或封闭。先按住 Alt 看看左侧局势牌，再从【%s】中选择落点吧。" % dest_text
	elif turn > 1:
		body = "又到你先选落点了！可部署至【%s】。按住 Alt 对比一下深山町的公开事件与你的魔力余量，再决定是抢占战场还是回工房补魔吧。" % dest_text
	return _step("deploy", turn == 1, {
		"badge": "第 %d 回合 · 前哨部署" % turn, "title": title, "body": body,
		"focus_rects": strip_info.focus, "pass_rects": Targets.with_browse_controls(board, overlay, strip_info.pass_rects),
		"dim": turn == 1, "show_help": false, "help_active": help_open, "anchor": "bottom", "show_arrow": false,
	})

static func build_cards(board: Control, overlay, view: Dictionary, actions: Dictionary, group: Dictionary, preview_data: Dictionary, selected_cards: Array, valid_candidates: Array, action_cards: Array, move_targets: Array, move_costs: Dictionary, effects: Array, turn: int, help_open: bool) -> Dictionary:
	var card_rects := Targets.card_target_rects(board, overlay, action_cards, valid_candidates, selected_cards)
	var play_btn := board.get_node_or_null("Ops/PlayButton") as Button
	var can_submit := play_btn != null and play_btn.is_visible_in_tree() and not play_btn.disabled and bool(preview_data.get("can_submit", false))
	var focus: Array = []
	var pass_list: Array = card_rects.duplicate()
	if not move_targets.is_empty():
		pass_list.append_array(Targets.strip_rects_for_ids(board, overlay, move_targets).pass_rects)
	pass_list.append_array(Targets.effect_source_rects(board, overlay, Targets.all_effect_ids(effects)))
	var title := ""
	var body := ""
	if can_submit:
		var play_rect: Rect2 = overlay.rect_in_overlay(play_btn, 8.0)
		focus.append(play_rect)
		pass_list.append(play_rect)
		var hidden_cnt := 0
		for h in group.get("hidden", []):
			if bool(h):
				hidden_cnt += 1
		title = "出战组合已就绪！核对预览后点右下「出牌」吧"
		body = "已选 %d 张（暗置 %d 张），本次消耗 %s 魔力，剩余 %s。左下已为你实时算出费用与预估威力；如果想改主意，左键再点已选牌可撤下，右键手牌可切换明暗。" % [
			selected_cards.size(), hidden_cnt,
			String.num(preview_data.get("mana_cost", 0)), String.num(preview_data.get("remaining_magic", 0)),
		]
	elif not selected_cards.is_empty():
		focus = card_rects.duplicate()
		if valid_candidates.is_empty():
			title = "这套组合暂时无法打出哦，点已选牌撤回或右键翻面试试"
			body = "出牌规则：战场常规出牌需要满足魔力上限，且至少有 1 张【明置】牌；技能区牌通常需要 8 点魔力门槛。再点抬起的手牌即可撤回。"
		else:
			title = "已选 %d 张，再选 1 张高亮手牌组成双牌攻击吧！" % selected_cards.size()
			body = "明暗规则：常规战斗一起出 2 张牌（战场至少明置 1 张）。右键点击手牌可将其【暗置】——暗置牌通常不耗魔力、不计威力、也不触发牌面效果，用来省魔或隐藏意图非常实用，再右键即可翻回。"
	else:
		focus = card_rects.duplicate()
		var move_note := "（交战时通常无法常规移动。）" if move_targets.is_empty() else "出牌前你也可以点击卷轴花费魔力移动到【%s】；移动后通常会失去地利。" % First.destinations(view, move_targets, move_costs)
		title = "轮到行动出牌啦！左键点高亮手牌加入组合"
		body = "行动规则：常规每次一起出 2 张牌，战场至少明置 1 张；按住 Alt 划过卡牌可放大看字，右键手牌可暗置。" + move_note
		if turn >= 2:
			body += "\n进阶提示：左下角【令咒】可在关键回合补魔/强化/强制撤离；技能区牌通常满 8 魔力可常规打出。"
	var end_btn := board.get_node_or_null("Ops/EndButton") as Button
	if end_btn != null and end_btn.is_visible_in_tree() and bool(actions.get("can_end", false)):
		pass_list.append(overlay.rect_in_overlay(end_btn, 6.0))
	var lit_cards: Array = card_rects.duplicate() if can_submit else []
	var hover_zoom := board.get_node_or_null("HoverZoom") as Control
	if hover_zoom != null and hover_zoom.is_visible_in_tree():
		var hr: Rect2 = overlay.rect_in_overlay(hover_zoom, 4.0)
		lit_cards.append(hr)
		pass_list.append(hr)
	var cost_panel := board.get_node_or_null("ManaCostPreview") as Control
	if cost_panel != null and cost_panel.is_visible_in_tree():
		lit_cards.append(overlay.rect_in_overlay(cost_panel, 4.0))
	var anchor := "auto" if can_submit else "above_focus"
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
