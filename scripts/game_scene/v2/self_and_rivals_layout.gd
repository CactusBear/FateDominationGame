extends RefCounted
## 保留 Self 和 Ops 的节点路径，复用本地及联机展示器的绑定。
const MasterSkillTags = preload("res://scripts/game_scene/v2/master_skill_tags.gd")

static func place(node: Control, x: float, y: float, w: float, h: float) -> void:
	node.position = Vector2(x, y)
	node.size = Vector2(w, h)

static func setup_layout(board: Control) -> void:
	var master_circle := board.get_node("Master") as Control
	master_circle.hide()
	master_circle.offset_left = -128
	# 按 1024px 边框 SVG 的精确内孔换算到 256px（0.25x）：椭圆孔中心(128,126.5)尺寸(127,175)，圆孔中心(215.375,167.625)内径46。
	place(master_circle.get_node("Frame"), 64.5, 39.0, 127.0, 175.0)
	var mana_center := Vector2(215.375, 167.625)
	if master_circle.get_node_or_null("ManaBackdrop") == null:
		var backdrop := Panel.new()
		backdrop.name = "ManaBackdrop"
		backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var b_sb := StyleBoxFlat.new()
		b_sb.bg_color = Color(0.025, 0.032, 0.055, 0.90)
		b_sb.set_corner_radius_all(24)
		backdrop.add_theme_stylebox_override("panel", b_sb)
		master_circle.add_child(backdrop)
		var circle_frame := master_circle.get_node_or_null("CircleFrame")
		if circle_frame != null:
			master_circle.move_child(backdrop, circle_frame.get_index())
	var mana_bg := master_circle.get_node("ManaBackdrop") as Control
	place(mana_bg, mana_center.x - 23.5, mana_center.y - 23.5, 47.0, 47.0)
	# 魔力 SVG 主外环直径占画布 354/512，设为 66px 可让主环贴满 46px 圆孔内壁，四角星压在金环上。
	var mana_size := 66.0
	place(master_circle.get_node("MagicSigil"), mana_center.x - mana_size * 0.5, mana_center.y - mana_size * 0.5, mana_size, mana_size)
	master_circle.offset_right = 128
	master_circle.offset_top = -303
	master_circle.offset_bottom = -47
	# 以椭圆下半部为支点放大，顶部靠近战区卷轴底缘。
	master_circle.pivot_offset = Vector2(128, 175)
	master_circle.scale = Vector2.ONE * 1.2
	(master_circle.get_node("CircleFrame") as TextureRect).self_modulate = Color(0.92, 0.90, 0.87)
	var info: Control = board.get_node("Self")
	var ops: Control = board.get_node("Ops")
	# 左下角 Self 收紧为双栏(312×280：放大叠牌 + 数值)，零空留白；
	# 「御主技能」改为独立贴合内容面板，紧贴 Self 右缘底对齐（与右侧「出牌/结束阶段」遥相对称）。
	place(info, 32, 784, 312, 280)
	# 右下角 Ops 再收紧至 218×280（x=1662..1880），让令咒与头像撑满中栏、零左右黑洞。
	place(ops, 1662, 784, 218, 280)
	ops.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.get_node("Me").z_index = 2
	info.get_node("SpellK").z_index = 2

	# ---- 左下角 Self（312×280）：放大双卡(148×207) + 紧凑数值列 ----
	var sv: Control = info.get_node("ServantCard")
	place(sv, 12, 26, 140, 196)
	sv.get_node("Class").size.x = sv.size.x
	sv.get_node("Class").position.y = -22.0
	sv.z_index = 2

	var mc := Panel.new()
	mc.name = "MasterCard"
	mc.z_index = 1
	var mc_sb := StyleBoxFlat.new()
	mc_sb.bg_color = Color(0.03, 0.04, 0.07, 1.0)
	mc_sb.border_color = Color(0.95, 0.82, 0.48, 0.94)
	mc_sb.set_border_width_all(2)
	mc_sb.shadow_color = Color(0.0, 0.0, 0.0, 0.72)
	mc_sb.shadow_size = 10
	mc.add_theme_stylebox_override("panel", mc_sb)
	var mc_img := sv.get_node("Img").duplicate() as TextureRect
	mc_img.offset_left = 2.0
	mc_img.offset_top = 2.0
	mc_img.offset_right = -2.0
	mc_img.offset_bottom = -2.0
	mc.add_child(mc_img)
	# 收起态露出的右缘贴一枚极细暗金「御主」竖标，避免深色卡图融进底板。
	var mtag := Panel.new()
	mtag.name = "MasterEdgeTag"
	mtag.position = Vector2(sv.size.x - 22.0, 10.0)
	mtag.size = Vector2(19.0, 42.0)
	mtag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mt_sb := StyleBoxFlat.new()
	mt_sb.bg_color = Color(0.025, 0.032, 0.055, 0.78)
	mt_sb.border_color = Color(0.95, 0.82, 0.48, 0.74)
	mt_sb.border_width_left = 1
	mt_sb.set_corner_radius_all(0)
	mtag.add_theme_stylebox_override("panel", mt_sb)
	var mtag_lbl := Label.new()
	mtag_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	mtag_lbl.text = "御\n主"
	mtag_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mtag_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mtag_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mtag_lbl.add_theme_font_size_override("font_size", 10)
	mtag_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.62, 1.0))
	mtag_lbl.add_theme_constant_override("line_spacing", 1)
	mtag.add_child(mtag_lbl)
	mc.add_child(mtag)
	info.add_child(mc)
	info.move_child(mc, sv.get_index())
	# 向右露出 30%(42px) 并向下错位 12px，收在底栏细线之上且层次分明。
	place(mc, sv.position.x + sv.size.x * 0.30, sv.position.y + 12.0, sv.size.x, sv.size.y)

	# 无框内嵌式底栏：仅 1px 暗金细横线 + 同款典籍金字技能链接，彻底去掉游离浮框。
	var footer_line := ColorRect.new()
	footer_line.name = "SelfSkillLine"
	place(footer_line, 14, 242, 284, 1)
	footer_line.color = Color(0.7882, 0.6431, 0.3608, 0.26)
	footer_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(footer_line)

	var skill_row := HBoxContainer.new()
	skill_row.name = "SelfSkillBar"
	place(skill_row, 14, 246, 284, 28)
	skill_row.alignment = BoxContainer.ALIGNMENT_CENTER
	skill_row.add_theme_constant_override("separation", 6)
	skill_row.mouse_filter = Control.MOUSE_FILTER_PASS
	info.add_child(skill_row)

	place(info.get_node("Divider"), 208, 16, 1, 218)
	var stats := info.get_node("Stats") as Control
	place(stats, 216, 12, 86, 224)
	# 右栏两段对称居中排布（战果 / 暗金细线 / 合计威力），消除顶部留白并统一轴线。
	var score_label := stats.get_node("ScoreK") as Label
	place(score_label, 0, 12, 86, 18)
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_label.add_theme_color_override("font_color", Color(0.84, 0.75, 0.55, 0.90))
	var score_row := stats.get_node("ScoreRow") as Control
	place(score_row, 0, 24, 86, 80)
	var rank_label := stats.get_node_or_null("ScoreRow/Rank") as Label
	if rank_label != null:
		rank_label.remove_theme_stylebox_override("normal")
		rank_label.add_theme_color_override("font_color", Color(0.74, 0.65, 0.48, 0.86))
	if stats.get_node_or_null("StatsDivider") == null:
		var sdiv := ColorRect.new()
		sdiv.name = "StatsDivider"
		sdiv.color = Color(0.7882, 0.6431, 0.3608, 0.24)
		sdiv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stats.add_child(sdiv)
	place(stats.get_node("StatsDivider"), 18, 114, 50, 1)
	var power_k := stats.get_node_or_null("PowerK") as Control
	if power_k != null:
		place(power_k, 0, 126, 86, 18)
		if power_k is Label:
			(power_k as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var power_row := stats.get_node_or_null("PowerRow") as Control
	if power_row != null:
		place(power_row, 0, 142, 86, 82)

	# ---- 右下角超紧凑 Ops（218×280：放大令咒 92×129 + 牌库/弃牌 72×100）----
	var column := ops.position - info.position + Vector2(12, 0)
	place(info.get_node("Me"), column.x, 14, 104, 96)
	var avatar := info.get_node_or_null("Me/Avatar") as Control
	if avatar != null:
		avatar.position.x = (104.0 - avatar.size.x) * 0.5
		avatar.position.y = 0.0
	for key in ["Me/PlayerName", "Me/Name", "SpellK"]:
		var label: Label = info.get_node(key)
		label.size.x = 104
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var pname := info.get_node_or_null("Me/PlayerName") as Control
	if pname != null:
		pname.position.y = 60.0
	var mname := info.get_node_or_null("Me/Name") as Control
	if mname != null:
		mname.position.y = 76.0
	place(info.get_node("SpellK"), column.x, 112, 104, 16)
	var spells := info.get_node("Spells") as Control
	place(spells, column.x + 6, 132, 92, 129)
	var spell_card := spells.get_node_or_null("SpellCard") as Control
	if spell_card != null:
		place(spell_card, 0, 0, 92, 129)
	var spell_scroll := spells.get_node_or_null("SpecialScroll") as Control
	if spell_scroll != null:
		spell_scroll.position = Vector2(98, 0)
		spell_scroll.size.y = 129
	place(info.get_node("CountBadge"), column.x + 86, 247, 22, 22)

	# 按用户草图：两枚等高竖条按钮（84×136，间距 8px）紧贴 Ops 左缘（4px 缝隙），顶底严格齐平 Ops(280px)。
	var play_btn := ops.get_node("PlayButton") as Button
	for st_name in ["normal", "hover", "pressed", "disabled"]:
		var st := play_btn.get_theme_stylebox(st_name)
		if st is StyleBoxFlat:
			var st_copy := (st as StyleBoxFlat).duplicate() as StyleBoxFlat
			st_copy.content_margin_left = 4
			st_copy.content_margin_right = 4
			st_copy.content_margin_top = 8
			st_copy.content_margin_bottom = 8
			st_copy.set_border_width_all(1)
			st_copy.set_corner_radius_all(0)
			if st_name == "disabled":
				st_copy.bg_color = Color(0.032, 0.044, 0.072, 0.88)
				st_copy.border_color = Color(0.7882, 0.6431, 0.3608, 0.28)
			else:
				st_copy.border_color = Color(0.88, 0.74, 0.44, 0.82)
			play_btn.add_theme_stylebox_override(st_name, st_copy)
	play_btn.custom_minimum_size = Vector2.ZERO
	place(play_btn, -88, 0, 84, 136)
	play_btn.text = "出\n牌"
	play_btn.add_theme_font_size_override("font_size", 22)
	play_btn.size = Vector2(84, 136)

	var end_btn := ops.get_node("EndButton") as Button
	for st_name in ["normal", "hover", "pressed", "disabled"]:
		var est := end_btn.get_theme_stylebox(st_name)
		if est is StyleBoxFlat:
			var est_copy := (est as StyleBoxFlat).duplicate() as StyleBoxFlat
			est_copy.content_margin_left = 4
			est_copy.content_margin_right = 4
			est_copy.content_margin_top = 6
			est_copy.content_margin_bottom = 6
			est_copy.set_border_width_all(1)
			est_copy.set_corner_radius_all(0)
			est_copy.bg_color = Color(0.032, 0.044, 0.072, 0.90) if st_name != "hover" else Color(0.11, 0.13, 0.18, 0.94)
			est_copy.border_color = Color(0.7882, 0.6431, 0.3608, 0.48 if st_name == "normal" else 0.80)
			end_btn.add_theme_stylebox_override(st_name, est_copy)
	end_btn.custom_minimum_size = Vector2.ZERO
	place(end_btn, -88, 144, 84, 136)
	end_btn.text = "结束\n阶段"
	end_btn.add_theme_font_size_override("font_size", 18)
	end_btn.size = Vector2(84, 136)

	# 单条 1px 暗金细竖线分隔「我方/令咒」与「牌库/弃牌」。
	if ops.get_node_or_null("OpsColDiv0") == null:
		var div := ColorRect.new()
		div.name = "OpsColDiv0"
		place(div, 124.0, 18, 1, 244)
		div.color = Color(0.7882, 0.6431, 0.3608, 0.16)
		div.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ops.add_child(div)

	var box := ops.get_node("BuffBox") as Panel
	box.position = Vector2(1688, 58) - ops.position
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.028, 0.039, 0.068, 0.92)
	style.border_color = Color(0.7882, 0.6431, 0.3608, 0.56)
	style.set_border_width_all(1)
	box.add_theme_stylebox_override("panel", style)

	for pile_spec in [["Deck", 22.0], ["Discard", 150.0]]:
		var pile := ops.get_node(str(pile_spec[0])) as Control
		place(pile, 134, float(pile_spec[1]), 72, 100)
		var b1 := pile.get_node_or_null("Back1") as Control
		if b1 != null:
			place(b1, 0, 0, 72, 100)
		var b2 := pile.get_node_or_null("Back2") as Control
		if b2 != null:
			place(b2, 2, -2, 72, 100)
		var cnt := pile.get_node_or_null("Count") as Control
		if cnt != null:
			cnt.position = Vector2(58, -8)
		var plbl := pile.get_node_or_null("Label") as Control
		if plbl != null:
			place(plbl, -6, 103, 84, 16)

	# 3. 顶部轮次条：保持原版 150px 纤细高度，Stats 仅微抬 6px，底缘嵌入无框暗金技能名行
	var tpl_rival := board.get_node_or_null("Templates/RivalCard") as Control
	if tpl_rival != null:
		tpl_rival.custom_minimum_size = Vector2(182, 150)
		tpl_rival.offset_right = 182.0
		tpl_rival.offset_bottom = 150.0
		var stats_row := tpl_rival.get_node_or_null("Stats") as Control
		if stats_row != null:
			stats_row.offset_top = 98.0
			stats_row.offset_bottom = 124.0
	var tpl_self := board.get_node_or_null("Templates/SelfSlot") as Control
	if tpl_self != null:
		tpl_self.custom_minimum_size = Vector2(84, 150)
		tpl_self.offset_right = 84.0
		tpl_self.offset_bottom = 150.0
		var self_order := tpl_self.get_node_or_null("Order") as Control
		if self_order != null:
			self_order.offset_right = 84.0
		var self_avatar := tpl_self.get_node_or_null("Avatar") as Control
		if self_avatar != null:
			self_avatar.offset_top = -48.0
			self_avatar.offset_bottom = 0.0
	var rivals := board.get_node_or_null("Rivals") as Control
	if rivals != null:
		# 弃牌堆占用左侧 152px，顺位栏与 BUFF 同幅右移。
		rivals.offset_left = 184.0
		rivals.offset_top = 74.0
		rivals.offset_right = 1672.0
		rivals.offset_bottom = 232.0
		if rivals is HBoxContainer:
			rivals.add_theme_constant_override("separation", 10)
	var piles := board.get_node_or_null("Piles") as Control
	if piles != null:
		place(piles, 32, 66, 140, 142)
		board.get_node("EventDiscardMenu").position = Vector2(32, 216)


static func sync_self_master_and_skills(board: Control, current_view: Variant = null) -> void:
	var master_circle := board.get_node_or_null("Master") as Control
	var self_panel := board.get_node_or_null("Self") as Control
	if self_panel == null or not self_panel.visible:
		master_circle.hide()
		return
	var view: Dictionary = current_view if current_view is Dictionary else (board._source.read_view() if board._source != null else {})
	var observer := int(view.get("observer", -1))
	var player: Dictionary = board._view_player_in(view, observer)
	var master: Dictionary = player.get("master", {})
	master_circle.visible = not master.is_empty()
	if master_circle.visible:
		var face := str(master.get("image", ""))
		if not master_circle.has_meta("portrait_path") or master_circle.get_meta("portrait_path") != face:
			var frame := master_circle.get_node("Frame") as Control
			board._bind_card(frame, face)
			board._apply_master_portrait_crop(frame.get_node("Img"), face)
			master_circle.set_meta("portrait_path", face)
	var mc := self_panel.get_node_or_null("MasterCard") as Control
	if mc != null:
		mc.visible = not master.is_empty()
		if not master.is_empty():
			var face := str(master.get("image", ""))
			board._bind_card(mc, face)
			board.bind_zoom_for_card(mc, master, "", "desc", true)
	var skill_row := self_panel.get_node_or_null("SelfSkillBar") as HBoxContainer
	if skill_row != null:
		MasterSkillTags.sync_inline_with_overflow(board, skill_row, master, 284.0)


static func post_bind_rivals(board: Control) -> void:
	var rivals := board.get_node_or_null("Rivals") as Control
	if rivals == null:
		return
	var cards: Array[Control] = []
	var n_rivals := 0
	var has_self := false
	for child in rivals.get_children():
		if child is Control and (child as Control).visible:
			var sc := child as Control
			cards.append(sc)
			if bool(sc.get_meta("self_slot", false)):
				has_self = true
			else:
				n_rivals += 1
	var sep := float(rivals.get_theme_constant("separation")) if rivals is HBoxContainer else 10.0
	var avail := rivals.size.x - sep * float(maxi(0, cards.size() - 1))
	# 顶上「我方」保持原版 84px 窄宽，剩余宽度由对手卡动态均分填满至 BUFF 左侧(1520)。
	var self_w := 84.0 if has_self else 0.0
	var rival_w := 224.0
	if n_rivals > 0:
		rival_w = clampf(floorf((avail - self_w) / float(n_rivals)), 156.0, 224.0)
	var view: Dictionary = board._source.read_view() if board._source != null else {}
	for slot in cards:
		var is_self := bool(slot.get_meta("self_slot", false))
		var target_w := self_w if is_self else rival_w
		slot.custom_minimum_size = Vector2(target_w, 150.0)
		slot.size.x = target_w
		var badge: Variant = slot.get_meta("turn_order_overlay", null)
		if is_instance_valid(badge) and badge is Control:
			(badge as Control).size.x = target_w
			(badge as Control).queue_redraw()
		var pid := int(slot.get_meta("turn_order_player_id", -1))
		var player: Dictionary = board._view_player_in(view, pid)
		if is_self:
			var lbl := slot.get_node_or_null("Label") as Label
			if lbl != null:
				lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
				lbl.clip_text = false
				lbl.text = "我方"
				lbl.offset_left = 0.0
				lbl.offset_right = 0.0
				lbl.offset_top = 86.0
				lbl.offset_bottom = 112.0
				lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				lbl.add_theme_color_override("font_color", Color(0.95, 0.83, 0.50, 1.0))
				lbl.add_theme_font_size_override("font_size", 14)
			var old_bar := slot.get_node_or_null("SkillBar") as CanvasItem
			if old_bar != null:
				old_bar.hide()
		else:
			for node_name in ["Name", "Class", "Loc", "PlayerName", "Stats"]:
				var child_ctrl := slot.get_node_or_null(node_name) as Control
				if child_ctrl != null:
					child_ctrl.offset_right = target_w - 8.0
			_ensure_and_sync_slot_skills(board, slot, player.get("master", {}), false, target_w)


static func _ensure_and_sync_slot_skills(board: Control, card: Control, master: Dictionary, is_self_slot: bool, card_w: float) -> void:
	var bar := card.get_node_or_null("SkillBar") as HBoxContainer
	if bar == null:
		bar = HBoxContainer.new()
		bar.name = "SkillBar"
		bar.alignment = BoxContainer.ALIGNMENT_CENTER if is_self_slot else BoxContainer.ALIGNMENT_BEGIN
		bar.clip_contents = true
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
		bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		bar.offset_left = 4.0 if is_self_slot else 10.0
		bar.offset_top = -24.0
		bar.offset_right = -4.0 if is_self_slot else -10.0
		bar.offset_bottom = -6.0
		bar.add_theme_constant_override("separation", 3)
		card.add_child(bar)
	var max_items := 2 if is_self_slot else (3 if card_w >= 175.0 else 2)
	MasterSkillTags.sync_skill_chips(board, bar, master, true, max_items)
