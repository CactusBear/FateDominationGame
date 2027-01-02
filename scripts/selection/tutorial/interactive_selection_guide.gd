extends Control

## 选人阶段的互动教学适配器。
## 不提交选人命令，只读取当前视图里的真实控件、通过 SpotlightOverlay 聚焦高亮并拦截非目标输入。

const Spotlight = preload("res://scripts/game_scene/tutorial/spotlight_overlay.gd")
const TutorialPreset = preload("res://scripts/selection/tutorial/tutorial_preset.gd")

var selection_screen: Control
var _overlay: Spotlight
var _last_stage := ""
var _last_step_key := ""
var _master_view_id := 0
var _master_user_picked := false
var _master_last_selected_index := -2

func setup(owner: Control) -> void:
	selection_screen = owner
	name = "InteractiveSelectionGuide"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 200
	_overlay = Spotlight.new()
	_overlay.name = "Spotlight"
	add_child(_overlay)
	set_process(true)
	set_process_input(true)

func _process(_delta: float) -> void:
	if not is_instance_valid(selection_screen) or _overlay == null:
		return
	var stage := str(selection_screen.get("_stage"))
	if stage != _last_stage:
		if not _last_stage.is_empty():
			var done := _stage_done_text(_last_stage)
			if not done.is_empty():
				_overlay.show_feedback("✓ " + done)
		_last_stage = stage
		_last_step_key = ""
		if stage != "master":
			_master_view_id = 0
			_master_user_picked = false
	_resolve_stage(stage)

func _stage_done_text(stage: String) -> String:
	match stage:
		"setup": return "准备就绪，开始掷骰"
		"dice": return "顺位已决定"
		"master": return "御主已选定"
		"summon": return "从者契约完成"
	return ""

func _resolve_stage(stage: String) -> void:
	if stage == "setup":
		var begin_btn := selection_screen.get("begin_button") as Button
		if begin_btn != null and begin_btn.is_visible_in_tree() and not begin_btn.disabled:
			var r := _overlay.rect_in_overlay(begin_btn, 8.0)
			var lit_list: Array = []
			var card := selection_screen.get_node_or_null("SetupLayer/Card") as Control
			if card != null and card.is_visible_in_tree():
				lit_list.append(_overlay.rect_in_overlay(card, 0.0))
			var back_btn := selection_screen.get_node_or_null("%Back") as Control
			var pass_rects: Array = [r]
			if back_btn != null and back_btn.is_visible_in_tree():
				var br := _overlay.rect_in_overlay(back_btn, 4.0)
				lit_list.append(br)
				pass_rects.append(br)
			_overlay.configure_step({
				"badge": "争夺圣杯 · 1/4",
				"title": "赢下战场，累积战果",
				"body": "同一战场上，合计威力最高的人赢得战果。通常到第 11 回合结束，仍在场且累计战果最高的人夺杯。\n点「开始教程」，掷骰决定谁先行动。",
				"focus_rects": [r],
				"lit_rects": lit_list,
				"pass_rects": pass_rects,
				"dim": true,
				"anchor": "bottom",
			})
			_last_step_key = "setup"
		else:
			_overlay.clear_step()
		return

	if stage == "dice":
		var view = selection_screen.get("_active_view")
		if not is_instance_valid(view):
			_overlay.clear_step()
			return
		var roll_area := view.get_node_or_null("RollArea") as Control
		var roll_hint := view.get_node_or_null("Actions/RollHint") as Control
		var proceed_btn := view.get_node_or_null("Actions/ProceedButton") as Button
		var can_roll := bool(view.get("plan_ready")) and roll_area != null and roll_area.is_visible_in_tree() \
			and roll_area.mouse_filter != Control.MOUSE_FILTER_IGNORE \
			and roll_hint != null and roll_hint.is_visible_in_tree()
		if can_roll:
			var hint_rect := _overlay.rect_in_overlay(roll_hint, 12.0)
			var area_rect := _overlay.rect_in_overlay(roll_area, 0.0)
			_overlay.configure_step({
				"badge": "掷骰定顺位 · 2/4",
				"title": "点击掷骰",
				"body": "点数越高，越早选御主。第一回合的每个阶段也按这个顺位行动。",
				"focus_rects": [hint_rect],
				"pass_rects": [area_rect],
				"dim": true,
				"anchor": "top",
				"top_safe": 84.0,
			})
			_last_step_key = "dice_roll"
		elif proceed_btn != null and proceed_btn.is_visible_in_tree() and not proceed_btn.disabled:
			if _last_step_key in ["dice_roll", "dice_wait"]:
				_overlay.show_feedback("✓ 你掷出了最高点数，获得第 1 顺位先手！", 1.5)
			var pr := _overlay.rect_in_overlay(proceed_btn, 10.0)
			var lit_dice: Array = []
			var status_lbl := view.get_node_or_null("Header/Status") as Control
			if status_lbl != null and status_lbl.is_visible_in_tree():
				lit_dice.append(_overlay.rect_in_overlay(status_lbl, 6.0))
			_overlay.configure_step({
				"badge": "掷骰完成 · 2/4",
				"title": "你先手，点「%s」" % proceed_btn.text,
				"body": "先手能优先占有地利的席位。下一回合，先手顺延给下一位玩家。",
				"focus_rects": [pr],
				"lit_rects": lit_dice,
				"pass_rects": [pr],
				"dim": false,
				"anchor": "above_focus",
			})
			_last_step_key = "dice_proceed"
		else:
			if _last_step_key == "dice_roll":
				_overlay.show_feedback("✓ 骰子已掷出，正在排列顺位…", 1.2)
				_last_step_key = "dice_wait"
			_overlay.clear_step()
		return

	if stage == "master":
		var view = selection_screen.get("_active_view")
		if not is_instance_valid(view):
			_overlay.clear_step()
			return
		var vid: int = view.get_instance_id()
		var sel_idx := int(view.get("selected_index"))
		if vid != _master_view_id:
			_master_view_id = vid
			_master_last_selected_index = sel_idx
			_master_user_picked = false
		elif sel_idx != _master_last_selected_index:
			_master_last_selected_index = sel_idx
			_master_user_picked = true

		var avatar_rects: Array = []
		var target_avatar_rect := Rect2()
		var avatars: Node = view.get_node_or_null("Stage/Avatars")
		var masters_list: Array = view.get("masters") if view.get("masters") is Array else []
		var slot_map: Array = view.get("slot_master_indices") if view.get("slot_master_indices") is Array else []
		if avatars != null:
			var children := avatars.get_children()
			for idx in children.size():
				var child := children[idx]
				if child is TextureButton and child.is_visible_in_tree() and not child.disabled:
					var ar := _overlay.rect_in_overlay(child, 5.0)
					avatar_rects.append(ar)
					if idx < slot_map.size():
						var m_idx := int(slot_map[idx])
						if m_idx >= 0 and m_idx < masters_list.size() and str(masters_list[m_idx].get("id", "")) == TutorialPreset.PLAYER_MASTER:
							target_avatar_rect = ar
		var confirm := view.get_node_or_null("Stage/ConfirmButton") as Button
		var confirm_ready := confirm != null and confirm.is_visible_in_tree() and not confirm.disabled
		var confirm_rect := _overlay.rect_in_overlay(confirm, 8.0) if confirm_ready else Rect2()
		var lit_info: Array = []
		for p in ["Stage/Title", "Stage/Subtitle", "Stage/Portrait", "Stage/MasterName"]:
			var node := view.get_node_or_null(p) as Control
			if node != null and node.is_visible_in_tree():
				lit_info.append(_overlay.rect_in_overlay(node, 4.0))

		var is_preset_selected := sel_idx >= 0 and sel_idx < masters_list.size() and str(masters_list[sel_idx].get("id", "")) == TutorialPreset.PLAYER_MASTER
		if not is_preset_selected and target_avatar_rect.size.x > 1.0:
			var pass_pick: Array = [target_avatar_rect]
			_overlay.configure_step({
				"badge": "御主选取 · 3/4",
				"title": "点选卫宫士郎",
				"body": "每位御主都有自己的能力。士郎开局只有 2 点魔力，选战场时记得给出牌留够魔力。",
				"focus_rects": [target_avatar_rect],
				"lit_rects": lit_info,
				"pass_rects": pass_pick,
				"dim": true,
				"anchor": "top",
				"top_safe": 146.0,
				"show_arrow": false,
			})
			_last_step_key = "master_pick"
		elif confirm_ready:
			if _last_step_key == "master_pick":
				_overlay.show_feedback("✓ 已选中卫宫士郎！", 1.1)
			var lit2: Array = lit_info.duplicate()
			if target_avatar_rect.size.x > 1.0:
				lit2.append(target_avatar_rect)
			var btn_label := confirm.text.strip_edges()
			if btn_label.is_empty():
				btn_label = "确认选择"
			_overlay.configure_step({
				"badge": "御主选取 · 3/4",
				"title": "点「%s」出战" % btn_label,
				"body": "士郎以 2 点魔力开局。首次将被淘汰时，他会自动失去全部魔力，留在场上。" if is_preset_selected else "御主能力常驻生效，使用时留意牌上写的条件。",
				"focus_rects": [confirm_rect],
				"lit_rects": lit2,
				"pass_rects": [confirm_rect],
				"dim": true,
				"anchor": "top",
				"top_safe": 146.0,
				"show_arrow": false,
			})
			_last_step_key = "master_confirm"
		else:
			_overlay.clear_step()
		return

	if stage == "summon":
		var view = selection_screen.get("_active_view")
		if not is_instance_valid(view):
			_overlay.clear_step()
			return
		var summon := view.get_node_or_null("SummonButton") as Button
		var cont := view.get_node_or_null("ContinueButton") as Button
		if summon != null and summon.is_visible_in_tree() and not summon.disabled:
			var r := _overlay.rect_in_overlay(summon, 10.0)
			var lit_summon: Array = []
			var st := view.get_node_or_null("Status") as Control
			if st != null and st.is_visible_in_tree():
				lit_summon.append(_overlay.rect_in_overlay(st, 6.0))
			_overlay.configure_step({
				"badge": "从者召唤 · 4/4",
				"title": "点「召唤」，查看你的从者",
				"body": "从者决定你的攻击牌堆和技能。每回合从牌堆补手牌，技能牌留在技能区，满足条件就能用。",
				"focus_rects": [r],
				"lit_rects": lit_summon,
				"pass_rects": [r],
				"dim": true,
				"anchor": "top",
				"top_safe": 120.0,
				"show_arrow": false,
			})
			_last_step_key = "summon_btn"
		elif cont != null and cont.is_visible_in_tree() and not cont.disabled:
			if _last_step_key == "summon_btn":
				_overlay.show_feedback("✓ 阿尔托莉雅回应了你的召唤！", 1.4)
			var r2 := _overlay.rect_in_overlay(cont, 10.0)
			_overlay.configure_step({
				"badge": "契约已成 · 4/4",
				"title": "点「%s」进入准备阶段" % cont.text,
				"body": "对手起初看不到你的从者总览。触发【真名解放】后，总览和技能区的牌都会公开。",
				"focus_rects": [r2],
				"pass_rects": [r2],
				"dim": false,
				"anchor": "above_focus",
			})
			_last_step_key = "summon_continue"
		else:
			if _last_step_key == "summon_btn":
				_overlay.show_feedback("✓ 正在召唤从者…", 1.2)
				_last_step_key = "summon_anim"
			_overlay.clear_step()
		return

	_overlay.clear_step()

func _has_popup_window() -> bool:
	var root := get_tree().root if is_inside_tree() else null
	if root == null:
		return false
	for w in root.find_children("*", "Window", true, false):
		if w != root and w is Window and w.visible:
			return true
	return false

func _input(event: InputEvent) -> void:
	if (selection_screen.get_node("PauseLayer/PauseMenu") as Control).visible:
		return
	if _overlay == null or _last_step_key.is_empty():
		return
	if _last_step_key in ["dice_wait", "summon_anim"] or _has_popup_window():
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT and _overlay.handle_card_button_click(event.position):
			get_viewport().set_input_as_handled()
			return
		if not _overlay.is_point_allowed(event.position):
			_overlay.flash_blocked()
			get_viewport().set_input_as_handled()
		elif _last_stage == "master" and _last_step_key == "master_pick":
			var view = selection_screen.get("_active_view")
			if is_instance_valid(view):
				var avatars: Node = view.get_node_or_null("Stage/Avatars")
				if avatars != null:
					for child in avatars.get_children():
						if child is TextureButton and child.is_visible_in_tree() and not child.disabled:
							if child.get_global_rect().has_point(event.position):
								_master_user_picked = true
								break
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode not in [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			get_viewport().set_input_as_handled()
