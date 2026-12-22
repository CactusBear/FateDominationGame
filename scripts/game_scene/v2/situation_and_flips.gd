extends RefCounted
## 局势牌、操作提示与翻牌动画。
const MasterSkillTags = preload("res://scripts/game_scene/v2/master_skill_tags.gd")

## 放大卡保活时长（原版 0.18s 过短，延长至 1.2s）；
## 保活期内移到其他卡不立即替换，等待目标卡正常放大（悬浮 1s 或按住 Alt）后再替换。
const REF_ZOOM_KEEPALIVE_SECONDS := 1.2


static func setup_layout(board: Control) -> void:
	# 方案 A（Impeccable + Kill AI Slop 重设计）：
	# - 收起态：纯暗金竖脊（x=0..40, y=STRIP_TOP, h=540），与魔术工房同底色同字基线，零裁切卡角、零嵌套边框、零多余英文眉标。
	# - 展开态：顶边严格对齐 STRIP_TOP（236），消除腰斩战区标题；单层实底 + 1px 暗金细线 + 满幅无遮挡卡图 + 右侧克制投影。
	var situ: Control = board.get_node("Situation")
	situ.size = Vector2(200, 304)
	situ.position = Vector2((situ.size.x / 5.0) - situ.size.x, board.STRIP_TOP)
	situ.z_index = 45
	situ.mouse_filter = Control.MOUSE_FILTER_IGNORE
	situ.modulate.a = 0.0
	board.move_child(situ, board.get_node("Strips").get_index())

	# 静态伴生竖脊（单层平面，右缘无多余边框，直接贴合魔术工房自身的 CapTop）。
	if board.get_node_or_null("SituationRail") == null:
		var rail := Panel.new()
		rail.name = "SituationRail"
		rail.position = Vector2(0, board.STRIP_TOP)
		rail.size = Vector2(40, 540)
		rail.z_index = 44
		rail.mouse_filter = Control.MOUSE_FILTER_STOP
		var rsb := StyleBoxFlat.new()
		rsb.bg_color = Color(0.051, 0.0706, 0.1098, 0.55)
		rsb.border_width_left = 0
		rsb.border_width_right = 0
		rsb.border_width_top = 0
		rsb.border_width_bottom = 0
		rail.add_theme_stylebox_override("panel", rsb)
		board.add_child(rail)
		board.move_child(rail, situ.get_index())

		# 顶部 2px 暖金收口线 + 柔和暗金渐变托底（仅作用于「局势」标题区），一眼可辨且不堆砌边框。
		var wash_grad := Gradient.new()
		wash_grad.colors = PackedColorArray([Color(0.79, 0.64, 0.36, 0.22), Color(0.79, 0.64, 0.36, 0.0)])
		var wash_tex := GradientTexture2D.new()
		wash_tex.gradient = wash_grad
		wash_tex.fill_from = Vector2(0.5, 0.0)
		wash_tex.fill_to = Vector2(0.5, 1.0)
		var wash := TextureRect.new()
		wash.name = "RailHeaderWash"
		wash.texture = wash_tex
		wash.position = Vector2(0, 0)
		wash.size = Vector2(40, 152)
		wash.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.add_child(wash)

		var top_accent := ColorRect.new()
		top_accent.name = "RailTopAccent"
		top_accent.position = Vector2(0, 0)
		top_accent.size = Vector2(40, 2)
		top_accent.color = Color(0.95, 0.82, 0.48, 0.92)
		top_accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.add_child(top_accent)

		# 复用战区竖排标题的字体、字号与色阶，保证整排卷轴同一个嗓音。
		var strip_title := board.get_node_or_null("Templates/Strip/Col/Vertical") as Label
		var r_lbl := Label.new()
		r_lbl.name = "RailTitle"
		r_lbl.position = Vector2(0, 18)
		r_lbl.size = Vector2(40, 74)
		r_lbl.text = "局\n势"
		r_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		r_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		r_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if strip_title != null:
			r_lbl.theme_type_variation = strip_title.theme_type_variation
			var f := strip_title.get_theme_font("font")
			if f != null:
				var bold_f := f.duplicate() as FontVariation
				if bold_f != null:
					bold_f.variation_opentype = {2003265652: 700}
					bold_f.variation_embolden = 0.25
					r_lbl.add_theme_font_override("font", bold_f)
				else:
					r_lbl.add_theme_font_override("font", f)
		r_lbl.add_theme_font_size_override("font_size", 21)
		r_lbl.add_theme_constant_override("line_spacing", 6)
		r_lbl.add_theme_color_override("font_color", Color(1.0, 0.91, 0.64, 1.0))
		r_lbl.add_theme_color_override("font_outline_color", Color(0.08, 0.05, 0.01, 0.88))
		r_lbl.add_theme_constant_override("outline_size", 2)
		r_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.92))
		r_lbl.add_theme_constant_override("shadow_offset_x", 0)
		r_lbl.add_theme_constant_override("shadow_offset_y", 1)
		rail.add_child(r_lbl)

		var r_tick := ColorRect.new()
		r_tick.name = "RailTick"
		r_tick.position = Vector2(9, 98)
		r_tick.size = Vector2(22, 1.5)
		r_tick.color = Color(0.95, 0.82, 0.48, 0.78)
		r_tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.add_child(r_tick)

		var chev := TextureRect.new()
		chev.name = "RailChevron"
		chev.texture = load("res://assets/images/game_scene/v2/ui/situation_drawer_frame.svg") as Texture2D
		chev.position = Vector2(14, 114)
		chev.size = Vector2(12, 20)
		chev.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		chev.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.add_child(chev)

	# 隐藏默认矩形四角小块，单层暗金直框包裹满幅卡图，无角花遮挡卡面。
	for old_name in ["CornerTL1", "CornerTL2", "CornerBR1", "CornerBR2"]:
		var old_node := situ.get_node_or_null(old_name) as CanvasItem
		if old_node != null:
			old_node.hide()
	var card_box := StyleBoxFlat.new()
	card_box.bg_color = Color(0.024, 0.033, 0.056, 0.99)
	card_box.border_color = Color(0.7882, 0.6431, 0.3608, 0.72)
	card_box.border_width_left = 1
	card_box.border_width_right = 1
	card_box.border_width_top = 1
	card_box.border_width_bottom = 1
	situ.add_theme_stylebox_override("panel", card_box)

	var sc: Control = situ.get_node("SituCard")
	sc.position = Vector2(1, 25)
	sc.size = Vector2(198, 278)
	sc.modulate.a = 1.0
	sc.add_theme_stylebox_override("panel", StyleBoxEmpty.new())

	if situ.get_node_or_null("DrawerHeader") == null:
		var hdr := Label.new()
		hdr.name = "DrawerHeader"
		hdr.position = Vector2(0, 1)
		hdr.size = Vector2(200, 24)
		hdr.text = "当前局势"
		hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hdr.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hdr.theme_type_variation = &"Gold2"
		hdr.add_theme_font_size_override("font_size", 12)
		situ.add_child(hdr)

		# 展开右侧柔和投影，体现“浮于战区之上”的层级。
		var grad := Gradient.new()
		grad.colors = PackedColorArray([Color(0.008, 0.012, 0.024, 0.68), Color(0.008, 0.012, 0.024, 0.0)])
		var gtex := GradientTexture2D.new()
		gtex.gradient = grad
		gtex.fill_from = Vector2(0.0, 0.5)
		gtex.fill_to = Vector2(1.0, 0.5)
		var shadow := TextureRect.new()
		shadow.name = "DrawerOpenShadow"
		shadow.texture = gtex
		shadow.position = Vector2(200, 0)
		shadow.size = Vector2(18, 304)
		shadow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		situ.add_child(shadow)

	var title_tag := situ.get_node("Title") as Control
	title_tag.hide()
	var empty_lbl := situ.get_node_or_null("Empty") as Control
	if empty_lbl != null:
		empty_lbl.position = Vector2(10, 150)
		empty_lbl.size = Vector2(180, 24)
		empty_lbl.modulate.a = 1.0

	# 2. 行动提示 Hint：保持在手牌扇区正上方中轴操作视线带，作为常驻状态锚点
	var hint := board.get_node_or_null("Hint") as Control
	if hint != null:
		hint.z_index = 55
		hint.offset_left = 660.0
		hint.offset_top = 772.0
		hint.offset_right = 1260.0
		hint.offset_bottom = 822.0
		var hsb := StyleBoxFlat.new()
		hsb.bg_color = Color(0.025, 0.036, 0.065, 0.84)
		hsb.border_color = Color(0.7882, 0.6431, 0.3608, 0.75)
		hsb.border_width_top = 1
		hsb.border_width_bottom = 1
		hsb.border_width_left = 0
		hsb.border_width_right = 0
		hsb.set_corner_radius_all(0)
		hint.add_theme_stylebox_override("panel", hsb)
		var bar := hint.get_node_or_null("Bar") as ColorRect
		if bar != null:
			bar.offset_left = 0.0
			bar.offset_right = 3.0
			bar.offset_bottom = 50.0
		var main_lbl := hint.get_node_or_null("Main") as Label
		if main_lbl != null:
			main_lbl.offset_left = 14.0
			main_lbl.offset_top = 5.0
			main_lbl.offset_right = 586.0
			main_lbl.offset_bottom = 29.0
			main_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			main_lbl.add_theme_font_size_override("font_size", 17)
			main_lbl.add_theme_color_override("font_color", Color(0.96, 0.89, 0.70, 1.0))
		var sub_lbl := hint.get_node_or_null("Sub") as Label
		if sub_lbl != null:
			sub_lbl.offset_left = 14.0
			sub_lbl.offset_top = 28.0
			sub_lbl.offset_right = 586.0
			sub_lbl.offset_bottom = 46.0
			sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			sub_lbl.add_theme_font_size_override("font_size", 12)
			sub_lbl.add_theme_color_override("font_color", Color(0.76, 0.80, 0.88, 0.90))

	# 3. 弹窗/即时提示 Toast：占据全屏正中央视觉焦点（黄金比例 y=42% 中心横幅带），
	# 靠最核心的屏幕中央位置 + 横向通栏暗幕与上下细金线瞬间抓住注意力，而不是缩在顶部当小条。
	var toast := board.get_node_or_null("Toast") as Control
	if toast != null:
		toast.z_index = 230
		toast.set_anchors_preset(Control.PRESET_CENTER)
		toast.offset_left = -390.0
		toast.offset_top = -104.0
		toast.offset_right = 390.0
		toast.offset_bottom = -32.0
		var tsb := StyleBoxFlat.new()
		tsb.bg_color = Color(0.022, 0.032, 0.058, 0.94)
		tsb.border_color = Color(0.84, 0.69, 0.39, 0.92)
		tsb.border_width_top = 2
		tsb.border_width_bottom = 2
		tsb.border_width_left = 0
		tsb.border_width_right = 0
		tsb.set_corner_radius_all(0)
		toast.add_theme_stylebox_override("panel", tsb)
		var t_lbl := toast.get_node_or_null("Content/Label") as Label
		if t_lbl != null:
			t_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			t_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			t_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			t_lbl.add_theme_font_size_override("font_size", 21)
			t_lbl.add_theme_color_override("font_color", Color(0.98, 0.91, 0.72, 1.0))



static func prepare_zoom_timing(board: Control) -> void:
	if board._hover_zoom == null or not board._hover_zoom.visible or board._zoom_locked:
		return
	if board._native_modal_visible():
		return
	var hovered: Control = board.get_viewport().gui_get_hovered_control()
	if board._is_zoom_overlay(hovered):
		return
	var candidate: Control = board._zoom_hover_candidate()
	# 只要鼠标不在当前已放大的源卡上（无论是空白区还是另一张卡的悬浮等待期），
	# 若尚未开始保活倒计时则统一设为 REF_ZOOM_KEEPALIVE_SECONDS；
	# 目标卡自身仍走 CardZoomInteraction 的 1.0s 延迟 / Alt 即时替换逻辑。
	if candidate == null or candidate != board._hover_zoom_source or candidate.get_instance_id() == board._zoom_dismissed_id or board._is_desc_only(candidate):
		if board._zoom_hide_remaining < 0.0:
			board._zoom_hide_remaining = REF_ZOOM_KEEPALIVE_SECONDS


static func show_zoom_in_left_red_circle(board: Control, card: Control) -> void:
	# 按用户红圈标注 (m03400)：卡牌放大固定在中左空白区（轮次条下方、混战席位上方、局势卡右侧）
	if board._native_modal_visible():
		return
	if not is_instance_valid(card) or not card.is_visible_in_tree() or bool(card.get_meta("zoom_disabled", true)):
		return
	var img_path := str(card.get_meta("zoom_img", ""))
	if img_path.is_empty() or not LoadHelper.texture_exists(img_path):
		board._hide_event_zoom(false)
		return
	var tex: Texture2D = LoadHelper.load_texture(img_path)
	board._hover_zoom_source = card
	board._zoom_hide_remaining = -1.0
	if board._hover_desc != null and board._hover_desc.visible and board._desc_source_id != card.get_instance_id():
		board._close_card_desc()

	var hz: Control = board._hover_zoom
	var hint := hz.get_node("Hint") as Control
	var hint_text := str(card.get_meta("zoom_hint", ""))
	var hint_label := hint.get_node("Text") as Label
	hint_label.text = hint_text
	hint_label.visible = not hint_text.is_empty()
	hint.visible = board._can_show_card_desc(card)
	(hz.get_node("BigCard") as TextureRect).texture = tex

	var vp := board.get_viewport_rect().size
	var ratio := float(tex.get_width()) / maxf(1.0, float(tex.get_height()))
	# 在中左/中右空白区放大卡面预览，同时落在顶部玩家条以下与底部手牌以上的安全带内。
	var top_safe := maxf(216.0, vp.y * 0.205)
	var bottom_safe := maxf(252.0, vp.y * 0.252)
	var avail_h := maxf(320.0, vp.y - top_safe - bottom_safe)
	var target_center := Vector2(vp.x * 0.265, top_safe + avail_h * 0.5)
	var max_h := minf(590.0, avail_h)
	var max_w := minf(480.0, vp.x * 0.32)
	var height := max_h
	var width := height * ratio
	if width > max_w:
		width = max_w
		height = width / maxf(0.01, ratio)
	hz.size = Vector2(width, height)
	var left_x := clampf(target_center.x - width * 0.5, 244.0, maxf(244.0, vp.x - width - 32.0))
	var right_x := clampf(vp.x - left_x - width, 32.0, maxf(32.0, vp.x - width - 320.0))
	var card_on_left := card.get_global_rect().get_center().x < vp.x * 0.5
	hz.global_position = Vector2(
		right_x if card_on_left else left_x,
		clampf(target_center.y - height * 0.5, top_safe, maxf(top_safe, vp.y - height - bottom_safe))
	)
	hz.show()


static func sync_situation_and_discard_flips(board: Control) -> void:
	var view: Dictionary = board._source.read_view() if board._source != null else {}
	var mine: Dictionary = board._view_player_in(view, int(view.get("observer", -1)))
	_check_pile_flip(board, board.get_node_or_null("Ops/Discard") as Control, (mine.get("discard", []) as Array).size(), board._back("attack"))
	_check_pile_flip(board, board.get_node_or_null("Piles/EventPile") as Control, (view.get("event_discard", []) as Array).size(), board._back("event"))
	_check_pile_flip(board, board.get_node_or_null("Piles/SituationPile") as Control, (view.get("situation_discard", []) as Array).size(), board._back("situation"))


static func _check_pile_flip(board: Control, pile: Control, count: int, back_img: String) -> void:
	if pile == null:
		return
	var prev := int(pile.get_meta("ref_prev_count", -1))
	pile.set_meta("ref_prev_count", count)
	if prev < 0 or count <= prev:
		return
	var top_card := pile.get_node_or_null("Back2") as Control
	if top_card == null:
		return
	var final_tex: Texture2D = (top_card.get_node("Img") as TextureRect).texture
	var back_tex: Texture2D = LoadHelper.load_texture(back_img) if not back_img.is_empty() and LoadHelper.texture_exists(back_img) else final_tex
	top_card.pivot_offset = top_card.size * 0.5
	if back_tex != null:
		(top_card.get_node("Img") as TextureRect).texture = back_tex
	var tw := top_card.create_tween()
	tw.tween_property(top_card, "scale", Vector2(0.06, 1.08), 0.13).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_callback(func() -> void:
		if is_instance_valid(top_card) and final_tex != null:
			(top_card.get_node("Img") as TextureRect).texture = final_tex
	)
	tw.tween_property(top_card, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


static func animate_card_browser_flip_in(board: Control) -> void:
	var row := board.get_node_or_null("CardBrowser/Panel/CardScroll/Row") as Control
	if row == null:
		return
	var back_tex: Texture2D = LoadHelper.load_texture(board._back("attack"))
	var idx := 0
	for child in row.get_children():
		if not child is Control:
			continue
		var slot := child as Control
		var img_node := slot.get_node_or_null("Img") as TextureRect
		if img_node != null and img_node.texture == null:
			var raw_card = slot.get_meta("card", null)
			if raw_card is Dictionary:
				var p := str(raw_card.get("image", ""))
				if not p.is_empty() and ResourceLoader.exists(p):
					img_node.texture = load(p) as Texture2D
				elif not p.is_empty() and LoadHelper.texture_exists(p):
					img_node.texture = LoadHelper.load_texture(p)
		var face_tex: Texture2D = img_node.texture if img_node != null else null
		var sz := slot.custom_minimum_size if slot.custom_minimum_size.x > 0 else Vector2(110, 154)
		slot.pivot_offset = sz * 0.5
		slot.scale = Vector2(0.95, 0.95)
		if img_node != null and back_tex != null and face_tex != null:
			img_node.texture = back_tex
		var delay := minf(0.32, float(idx) * 0.05)
		var tw := slot.create_tween()
		if delay > 0.0:
			tw.tween_interval(delay)
		tw.tween_property(slot, "scale", Vector2(0.06, 1.02), 0.10).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		tw.tween_callback(func() -> void:
			if is_instance_valid(img_node) and face_tex != null:
				img_node.texture = face_tex
		)
		tw.tween_property(slot, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		idx += 1
