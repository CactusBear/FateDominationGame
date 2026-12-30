extends "res://scripts/game_scene/v2/card_play_anim_fx.gd"
## 出牌入场演出控制器（纯视觉层，不接触规则状态，mouse_filter 全忽略）。
## 解决原出牌动画仅做直线匀速插值 + 缩放过于简陋的问题：
## - 沿二次贝塞尔曲线弧线飞行，带随速度切线变化的倾斜角（bank/tilt）与先加速后落稳的缓动。
## - 飞行途中呈现 3D 感起手抬升放大 → 空中舒展滑翔 → 落地前收束俯冲；叠加动态投影与淡出尾迹残影。
## - 落地瞬间触发：槽位挤压回弹（squash & stretch）+ 暖金/主题色扩散波纹与四角星芒脉冲；
##   暗置盖牌与明置攻/技牌自动区分光效色调（不写死卡名或特定角色）。
## - 在途飞牌动态追踪目标槽位全局坐标与尺寸，飞行中切换战区卷轴仍能准确落位且不重影。
## - 自己打牌到非当前展开战区时，飞牌同样可见并飞入目标折叠卷轴条，触发卷轴高亮脉冲反馈。

var _active_count: int = 0


func is_busy() -> bool:
	return _active_count > 0


func _strip_target_center(strip: Control, vp_rect: Rect2) -> Vector2:
	if strip == null or not is_instance_valid(strip):
		return vp_rect.get_center()
	var rect := strip.get_global_rect()
	var tx := clampf(rect.get_center().x, vp_rect.position.x + 28.0, vp_rect.end.x - 28.0)
	var ty := clampf(lerpf(rect.position.y, rect.end.y, 0.44), vp_rect.position.y + 110.0, vp_rect.end.y - 110.0)
	return Vector2(tx, ty)


func _pulse_collapsed_strip(strip: Control, accent: Color) -> void:
	if strip == null or not is_instance_valid(strip):
		return
	var flash := Panel.new()
	flash.name = "_StripHitPulse"
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	flash.z_index = 20
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.16)
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.95)
	sb.set_border_width_all(2)
	sb.shadow_color = Color(accent.r, accent.g, accent.b, 0.50)
	sb.shadow_size = 10
	flash.add_theme_stylebox_override("panel", sb)
	strip.add_child(flash)
	var tw := flash.create_tween()
	tw.tween_property(flash, "modulate:a", 0.0, 0.36).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.chain()
	tw.tween_callback(flash.queue_free)


func play_takeoff(board: Control, fly_layer: Control, slot: Control, card, pid: int, strip_idx: int, start_center: Vector2) -> void:
	if board == null or not is_instance_valid(board) or fly_layer == null or not is_instance_valid(fly_layer):
		return
	if slot == null or not is_instance_valid(slot):
		return
	# 等当前帧布局完成，避免读取到模板占位尺寸造成落位跳变
	await board.get_tree().process_frame
	if not is_instance_valid(slot) or not is_instance_valid(fly_layer) or not is_instance_valid(board):
		return

	_ensure_textures()
	_active_count += 1

	var target_size: Vector2 = slot.get_meta("layout_size_target", slot.size)
	if target_size.x < 12.0 or target_size.y < 12.0:
		target_size = Vector2(100.0, 140.0)
	var vp_init := board.get_viewport_rect()
	var strip_init: Control = board._strip_by_index(strip_idx)
	var is_local := (pid == int(board._local_player_id))
	var strip_open_init := bool(board._strip_open(strip_init))
	var end_center := slot.get_global_rect().get_center() if strip_open_init else _strip_target_center(strip_init, vp_init)
	var is_concealed := _is_card_concealed(board, card, is_local)
	var accent := _card_accent(card, is_concealed)

	var anim_seq: int = int(slot.get_meta("fly_anim_seq", 0)) + 1
	slot.set_meta("fly_anim_seq", anim_seq)
	slot.modulate.a = 0.0

	var root := _build_fly_actor(board, slot, target_size, accent, is_concealed)
	root.set_meta("spawn_at", Time.get_ticks_msec() / 1000.0)
	root.set_meta("strip_idx", strip_idx)
	root.set_meta("card_target_size", target_size)
	root.set_meta("always_visible_local", is_local)
	root.global_position = start_center - target_size * 0.5
	root.scale = Vector2.ONE * START_SCALE
	root.modulate.a = 0.0
	root.visible = strip_open_init or is_local
	fly_layer.add_child(root)

	# 依据起落距离与方向计算二次贝塞尔弧线控制点
	var delta := end_center - start_center
	var dist := delta.length()
	var arc_h := clampf(dist * ARC_HEIGHT_DIST_RATIO, ARC_HEIGHT_MIN, ARC_HEIGHT_MAX)
	var side_bias := clampf(delta.x * 0.14, -72.0, 72.0)
	var src_img := slot.get_node_or_null("Img") as TextureRect
	var card_tex: Texture2D = src_img.texture if src_img != null else null
	var shadow := root.get_node_or_null("Shadow") as Control
	var glow := root.get_node_or_null("Glow") as Control
	var frame := root.get_node_or_null("Frame") as Control
	var img_node := root.get_node_or_null("Img") as TextureRect
	var img_id := img_node.get_instance_id() if img_node != null else 0

	var root_id := root.get_instance_id()
	var slot_id := slot.get_instance_id()
	var board_id := board.get_instance_id()
	var layer_id := fly_layer.get_instance_id()
	var shadow_id := shadow.get_instance_id() if shadow != null else 0
	var glow_id := glow.get_instance_id() if glow != null else 0
	var frame_id := frame.get_instance_id() if frame != null else 0
	var last_ghost_t := [-GHOST_INTERVAL]
	var prev_pos := [start_center]

	# 起手爆出一小圈微光，强调卡牌“脱离手牌/玩家席”
	if root.visible:
		_spawn_burst_ring(fly_layer, start_center, target_size.x * 0.42, Color(accent.r, accent.g, accent.b, 0.58), 0.24)

	var tw := root.create_tween()
	tw.tween_method(func(raw_t: float) -> void:
		var actor := instance_from_id(root_id) as Control
		var bd := instance_from_id(board_id) as Control
		if not is_instance_valid(actor) or not is_instance_valid(bd):
			return
		var live_slot := instance_from_id(slot_id) as Control
		# 同步兜底刷新卡面贴图（防止起飞瞬间原槽位仍在异步加载贴图）
		if card_tex == null and is_instance_valid(live_slot):
			var l_src := live_slot.get_node_or_null("Img") as TextureRect
			if l_src != null and l_src.texture != null:
				card_tex = l_src.texture
				var l_img := instance_from_id(img_id) as TextureRect
				if is_instance_valid(l_img):
					l_img.texture = card_tex
					l_img.modulate = l_src.modulate
				var l_bk := actor.get_node_or_null("Backing") as CanvasItem
				if l_bk != null:
					l_bk.visible = true
		var live_strip: Control = bd._strip_by_index(strip_idx)
		var is_shown := bool(bd._strip_open(live_strip))
		var vp_rect := actor.get_viewport_rect()
		var live_end: Vector2
		var to_collapsed_strip := (not is_shown) and is_local
		if is_shown and is_instance_valid(live_slot):
			live_end = live_slot.get_global_rect().get_center()
		elif to_collapsed_strip:
			live_end = _strip_target_center(live_strip, vp_rect)
		else:
			live_end = live_slot.get_global_rect().get_center() if is_instance_valid(live_slot) else end_center
		var inside_vp := (live_end.x > -10.0 and live_end.x < vp_rect.size.x + 10.0) and (live_end.y > -10.0 and live_end.y < vp_rect.size.y + 10.0)
		# 若非本地玩家且目标槽位被收起或滑出视口，提前隐去
		if not to_collapsed_strip and (not inside_vp or not is_shown):
			actor.visible = false
			return
		var live_sz: Vector2 = actor.get_meta("card_target_size", target_size)
		if is_instance_valid(live_slot) and is_shown:
			var next_sz: Vector2 = live_slot.get_meta("layout_size_target", live_slot.size)
			if next_sz.x >= 12.0 and next_sz.y >= 12.0:
				live_sz = live_sz.lerp(next_sz, 0.22)
				actor.set_meta("card_target_size", live_sz)
		actor.size = live_sz
		actor.pivot_offset = live_sz * 0.5

		# 节奏曲线：前段快速抬升起飞、中段饱满滑翔、末段利落压落（带微弱减速缓冲）
		var t := _ease_flight(raw_t)
		var live_ctrl := (start_center + live_end) * 0.5 + Vector2(side_bias, -arc_h)
		var center := _quad_bezier(start_center, live_ctrl, live_end, t)

		# 高度弧决定立体抬升感；飞向未展开卷轴条时末段自然缩小吸入
		var lift := sin(raw_t * PI)
		var sc := _flight_scale(raw_t)
		if to_collapsed_strip and raw_t > 0.55:
			var absorb := (raw_t - 0.55) / 0.45
			sc *= lerpf(1.0, 0.42, absorb * absorb)
		actor.global_position = center - live_sz * 0.5
		actor.scale = Vector2.ONE * sc
		var alpha := clampf(raw_t / 0.14, 0.0, 1.0)
		if to_collapsed_strip and raw_t > 0.80:
			alpha *= clampf((1.0 - raw_t) / 0.20, 0.0, 1.0)
		actor.modulate.a = alpha

		# 按飞行切线计算自然倾角（bank/tilt），落位时稳稳回正至 0°
		var prev_center: Vector2 = prev_pos[0]
		var vel: Vector2 = center - prev_center
		prev_pos[0] = center
		var tilt_target := clampf(vel.x * 0.32, -MAX_TILT_DEG, MAX_TILT_DEG) * (1.0 - smoothstep(0.68, 1.0, raw_t))
		actor.rotation_degrees = lerpf(actor.rotation_degrees, tilt_target, 0.35)

		var sh := instance_from_id(shadow_id) as Control
		if is_instance_valid(sh):
			sh.position = Vector2(4.0 + lift * 14.0, 6.0 + lift * 26.0)
			sh.modulate.a = 0.26 + lift * 0.28
		var gl := instance_from_id(glow_id) as Control
		if is_instance_valid(gl):
			gl.modulate.a = 0.14 + lift * 0.30
		var fr := instance_from_id(frame_id) as Control
		if is_instance_valid(fr):
			fr.modulate.a = 0.65 + lift * 0.35

		actor.visible = (is_shown and inside_vp) or to_collapsed_strip
		if actor.visible and card_tex != null and raw_t > 0.06 and raw_t < 0.88 and (raw_t - last_ghost_t[0]) >= GHOST_INTERVAL:
			last_ghost_t[0] = raw_t
			var ly := instance_from_id(layer_id) as Control
			if is_instance_valid(ly):
				_spawn_ghost(ly, card_tex, center, live_sz, sc, actor.rotation_degrees, accent)
	, 0.0, 1.0, FLY_SECONDS)

	await tw.finished

	var live_slot_end := instance_from_id(slot_id) as Control
	var live_layer := instance_from_id(layer_id) as Control
	var live_board := instance_from_id(board_id) as Control
	var live_strip_end: Control = live_board._strip_by_index(strip_idx) if is_instance_valid(live_board) else null
	var open_end := is_instance_valid(live_board) and bool(live_board._strip_open(live_strip_end))
	var vp_end := live_board.get_viewport_rect() if is_instance_valid(live_board) else vp_init
	var final_center := end_center
	var final_size := target_size
	if open_end and is_instance_valid(live_slot_end):
		final_center = live_slot_end.get_global_rect().get_center()
		final_size = live_slot_end.get_meta("layout_size_target", live_slot_end.size)
	elif not open_end and is_local and is_instance_valid(live_strip_end):
		final_center = _strip_target_center(live_strip_end, vp_end)
		final_size = Vector2(72.0, 100.0)
	var end_inside := (final_center.x > -10.0 and final_center.x < vp_end.size.x + 10.0)
	var show_fx := open_end and end_inside

	if is_instance_valid(live_slot_end) and int(live_slot_end.get_meta("fly_anim_seq", 0)) == anim_seq:
		_play_slot_landing_bounce(live_slot_end, accent, show_fx)

	if is_instance_valid(live_layer):
		if show_fx:
			_spawn_landing_fx(live_layer, final_center, final_size, accent)
		elif (not open_end) and is_local and is_instance_valid(live_strip_end):
			_spawn_landing_fx(live_layer, final_center, final_size, accent)
			_pulse_collapsed_strip(live_strip_end, accent)
	if is_instance_valid(live_board):
		_emit_landing_sfx(live_board, SfxIds.CARD_SET_HIDDEN if is_concealed else SfxIds.CARD_PLAY_SLAM)

	var live_root := instance_from_id(root_id) as Control
	if is_instance_valid(live_root):
		live_root.queue_free()
	_active_count = maxi(0, _active_count - 1)
