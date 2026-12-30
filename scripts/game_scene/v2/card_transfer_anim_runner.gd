extends "res://scripts/game_scene/v2/card_play_anim_fx.gd"
## 抽牌/回收/弃牌飞行演出（纯视觉层，复用 card_play_anim_fx 的阴影/光晕/尾迹/涟漪/回弹/音效）。
## 提供构建飞行体、牌堆回弹、星芒微粒与手牌槽位认领/兜底恢复辅助，避免单文件超限。

const TRANSFER_DRAW_SECONDS := 0.50
const TRANSFER_RECYCLE_SECONDS := 0.46
const TRANSFER_DISCARD_SECONDS := 0.42
const TRANSFER_INTERVAL := 0.055
const TRANSFER_GHOST_INTERVAL := 0.050
const TRANSFER_MAX_TILT := 15.0
const ACCENT_DRAW := Color(0.56, 0.86, 1.0, 0.88)
const ACCENT_RECYCLE := Color(0.98, 0.84, 0.44, 0.90)

var _active_count := 0
var _active_hand_ids: Dictionary = {}


func _fly(board: Control, from: Rect2, to: Rect2, start_path: String, delay: float, mode: String, flip_to_path: String = "", index: int = 0, opts: Dictionary = {}) -> void:
	if not from.has_area() or not to.has_area() or start_path.is_empty() or not LoadHelper.texture_exists(start_path):
		return
	var layer: Control = board._fly_layer
	if not is_instance_valid(layer):
		return
	var start_tex := LoadHelper.load_texture(start_path)
	if start_tex == null:
		return
	var flip_tex: Texture2D = LoadHelper.load_texture(flip_to_path) if not flip_to_path.is_empty() and LoadHelper.texture_exists(flip_to_path) else null

	_ensure_textures()
	_active_count += 1

	var is_draw := mode == "draw"
	var is_recycle := mode == "recycle"
	var is_hidden_discard := mode == "discard_hidden"
	var is_incoming := is_draw or is_recycle
	var duration := TRANSFER_DRAW_SECONDS if is_draw else (TRANSFER_RECYCLE_SECONDS if is_recycle else TRANSFER_DISCARD_SECONDS)
	var fallback_end_accent: Color = opts.get("end_accent", ACCENT_ATTACK)
	var start_accent: Color = ACCENT_DRAW if is_draw else (ACCENT_RECYCLE if is_recycle else (ACCENT_CONCEALED if is_hidden_discard else fallback_end_accent))
	var end_accent: Color = ACCENT_CONCEALED if is_hidden_discard else opts.get("end_accent", ACCENT_REVEALED if flip_tex != null else start_accent)

	# 固定基准渲染尺寸，全程以 scale 驱动变换，避免逐帧重算纹理尺寸抖动
	var start_w := clampf(from.size.x, 40.0, 124.0)
	var end_w := clampf(to.size.x, 40.0, 124.0)
	var base_w := maxf(start_w, end_w)
	var card_size := Vector2(base_w, base_w * 1.4)
	var start_scale := start_w / base_w
	var end_scale := end_w / base_w
	var peak_scale := maxf(start_scale, end_scale) * (1.16 if is_incoming else 1.10)

	var actor := _build_transfer_actor(card_size, start_tex, start_accent)
	actor.hide()
	layer.add_child(actor)

	var inv := layer.get_global_transform().affine_inverse()
	var start := inv * from.get_center()
	var finish := inv * to.get_center()
	var target_card_id := int(opts.get("target_card_id", 0))
	var target_node: Control = opts.get("target_node", null)
	var origin_node: Control = opts.get("origin_node", null)
	var target_node_id := target_node.get_instance_id() if is_instance_valid(target_node) else 0
	var origin_node_id := origin_node.get_instance_id() if is_instance_valid(origin_node) else 0

	var claimed := _claim_hand_slot(board, target_card_id)
	var claimed_slot_id: Array[int] = [claimed.slot_id]
	var claimed_seq: Array[int] = [claimed.seq]

	var fan_wave := (float(index % 4) - 1.5) * 20.0
	var arc_h := clampf((finish - start).length() * (0.21 if is_incoming else 0.16), 56.0, 174.0) + (float(index % 3) * 14.0)
	var side_bias := clampf((finish - start).x * 0.11, -60.0, 60.0) + fan_wave
	var bend_offset := Vector2(side_bias, -arc_h)
	var live_end: Array[Vector2] = [finish]
	var live_end_scale: Array[float] = [end_scale]
	var end_global: Array[Vector2] = [to.get_center()]

	var img := actor.get_node("Img") as TextureRect
	var shadow := actor.get_node("Shadow") as Control
	var glow := actor.get_node("Glow") as Control
	var sheen := actor.get_node("Sheen") as Control
	var frame := actor.get_node("Frame") as Panel
	var frame_sb := frame.get_theme_stylebox("panel") as StyleBoxFlat
	var active_tex: Array[Texture2D] = [start_tex]
	var flipped: Array[bool] = [false]
	var last_ghost: Array[float] = [-TRANSFER_GHOST_INTERVAL]
	var board_id := board.get_instance_id()
	var layer_id := layer.get_instance_id()
	var actor_id := actor.get_instance_id()
	var img_id := img.get_instance_id()
	var shadow_id := shadow.get_instance_id()
	var glow_id := glow.get_instance_id()
	var sheen_id := sheen.get_instance_id()
	var start_global := from.get_center()

	var tween := actor.create_tween()
	if delay > 0.0:
		tween.tween_interval(delay)
	tween.tween_callback(func() -> void:
		var ly := instance_from_id(layer_id) as Control
		var og := instance_from_id(origin_node_id) as Control if origin_node_id != 0 else null
		var burst_pt := og.get_global_rect().get_center() if is_instance_valid(og) and og.is_visible_in_tree() else start_global
		if is_instance_valid(ly):
			_spawn_burst_ring(ly, burst_pt, start_w * 0.36, Color(start_accent.r, start_accent.g, start_accent.b, 0.48), 0.20)
		if is_instance_valid(og) and is_incoming:
			_play_pile_impact(og, 0.94, 1.04)
		var bd := instance_from_id(board_id) as Control
		if is_instance_valid(bd) and is_incoming and index < 2:
			_emit_landing_sfx(bd, SfxIds.CARD_DRAW, {"volume_db": -float(index) * 2.5})
	)
	tween.tween_method(func(raw: float) -> void:
		var live := instance_from_id(actor_id) as Control
		var bd := instance_from_id(board_id) as Control
		if not is_instance_valid(live):
			return
		var tracked_slot := _track_target_slot(bd, target_card_id, target_node_id, claimed_slot_id, claimed_seq)
		var ly := instance_from_id(layer_id) as Control
		if tracked_slot != null and is_instance_valid(ly):
			var rect := tracked_slot.get_global_rect()
			if rect.has_area():
				live_end[0] = live_end[0].lerp(ly.get_global_transform().affine_inverse() * rect.get_center(), 0.35)
				end_global[0] = rect.get_center()
				live_end_scale[0] = lerpf(live_end_scale[0], clampf(rect.size.x, 40.0, 124.0) / base_w, 0.35)

		var t := _ease_flight(raw)
		var lift := sin(raw * PI)
		var end_pt: Vector2 = live_end[0]
		var bend: Vector2 = (start + end_pt) * 0.5 + bend_offset
		var pos: Vector2 = _quad_bezier(start, bend, end_pt, t)
		var end_sc: float = live_end_scale[0]
		var sc := lerpf(start_scale, peak_scale, raw / 0.44) if raw < 0.44 else lerpf(peak_scale, end_sc, pow((raw - 0.44) / 0.56, 1.8))

		var flip_scale_x := 1.0
		if flip_tex != null and raw >= 0.28 and raw <= 0.58:
			var u := (raw - 0.28) / 0.30
			flip_scale_x = maxf(0.06, absf(cos(u * PI)))
			var l_shn := instance_from_id(sheen_id) as Control
			if is_instance_valid(l_shn):
				l_shn.modulate.a = sin(u * PI) * 0.52
			if u >= 0.5 and not flipped[0]:
				flipped[0] = true
				active_tex[0] = flip_tex
				var l_img := instance_from_id(img_id) as TextureRect
				if is_instance_valid(l_img):
					l_img.texture = flip_tex
				if frame_sb != null:
					frame_sb.border_color = Color(end_accent.r, end_accent.g, end_accent.b, 0.92)
					frame_sb.shadow_color = Color(end_accent.r, end_accent.g, end_accent.b, 0.45)
				var l_gl := instance_from_id(glow_id) as Control
				if is_instance_valid(l_gl):
					l_gl.modulate = Color(end_accent.r, end_accent.g, end_accent.b, 0.40)
				if is_instance_valid(ly):
					var flip_global := ly.get_global_transform() * pos
					_spawn_burst_ring(ly, flip_global, card_size.x * sc * 0.42, Color(end_accent.r, end_accent.g, end_accent.b, 0.65), 0.22)
					_spawn_sparks(ly, flip_global, card_size.x * sc * 0.45, end_accent, 4, 0.22)
				if is_instance_valid(bd) and index < 2:
					_emit_landing_sfx(bd, SfxIds.CARD_FLIP, {"volume_db": -3.5 - float(index) * 2.0})
		elif flip_tex != null:
			var l_shn2 := instance_from_id(sheen_id) as Control
			if is_instance_valid(l_shn2):
				l_shn2.modulate.a = 0.0

		live.position = pos - card_size * 0.5
		live.scale = Vector2(sc * flip_scale_x, sc)
		var tangent: Vector2 = _quad_bezier_tangent(start, bend, end_pt, t)
		var norm_x := tangent.x / maxf(180.0, tangent.length())
		live.rotation_degrees = clampf(norm_x * TRANSFER_MAX_TILT * 1.45, -TRANSFER_MAX_TILT, TRANSFER_MAX_TILT) * (1.0 - smoothstep(0.68, 1.0, raw))
		live.modulate.a = clampf(raw / 0.08, 0.0, 1.0) * (1.0 if claimed_slot_id[0] != 0 else (1.0 - smoothstep(0.90, 1.0, raw)))
		live.show()

		var sh := instance_from_id(shadow_id) as Control
		if is_instance_valid(sh):
			sh.position = Vector2(3.0 + lift * 13.0, 5.0 + lift * 22.0)
			sh.modulate.a = 0.24 + lift * 0.28
		var gl := instance_from_id(glow_id) as Control
		if is_instance_valid(gl):
			gl.modulate.a = 0.16 + lift * 0.28

		if raw > 0.07 and raw < 0.88 and (raw - last_ghost[0]) >= TRANSFER_GHOST_INTERVAL and is_instance_valid(ly):
			last_ghost[0] = raw
			var g_accent: Color = end_accent if flipped[0] else start_accent
			_spawn_ghost(ly, active_tex[0], ly.get_global_transform() * pos, card_size, sc, live.rotation_degrees, g_accent)
	, 0.0, 1.0, duration)
	tween.tween_callback(func() -> void:
		var ly := instance_from_id(layer_id) as Control
		var bd := instance_from_id(board_id) as Control
		var slot_landed := false
		if claimed_slot_id[0] != 0:
			var slot_end := instance_from_id(claimed_slot_id[0]) as Control
			if is_instance_valid(slot_end) and int(slot_end.get_meta("transfer_anim_seq", 0)) == claimed_seq[0]:
				_play_slot_landing_bounce(slot_end, end_accent, true)
				end_global[0] = slot_end.get_global_rect().get_center()
				slot_landed = true
		if is_instance_valid(ly):
			var land_r := end_w * (0.48 if is_incoming else 0.44)
			_spawn_burst_ring(ly, end_global[0], land_r, Color(end_accent.r, end_accent.g, end_accent.b, 0.62 if is_incoming else 0.50), 0.26)
			if not is_hidden_discard and (not slot_landed or is_recycle):
				_spawn_sparks(ly, end_global[0], land_r * 0.92, end_accent, 4, 0.24)
		if target_node_id != 0:
			var tn := instance_from_id(target_node_id) as Control
			if is_instance_valid(tn):
				_play_pile_impact(tn, 1.06, 0.92)
		if is_instance_valid(bd) and not is_incoming and index == 0:
			_emit_landing_sfx(bd, SfxIds.CARD_SET_HIDDEN if is_hidden_discard else SfxIds.CARD_HOVER_SELECT)
		_release_hand_claim(target_card_id)
		var live := instance_from_id(actor_id) as Control
		if is_instance_valid(live):
			live.queue_free()
		_active_count = maxi(0, _active_count - 1)
	)


func _claim_hand_slot(board: Control, target_card_id: int) -> Dictionary:
	if target_card_id <= 0:
		return {"slot_id": 0, "seq": 0}
	_active_hand_ids[target_card_id] = int(_active_hand_ids.get(target_card_id, 0)) + 1
	var slot := _find_hand_slot(board, target_card_id)
	if slot == null:
		return {"slot_id": 0, "seq": 0}
	var seq := int(slot.get_meta("transfer_anim_seq", 0)) + 1
	slot.set_meta("transfer_anim_seq", seq)
	slot.set_meta("transfer_anim_card_id", target_card_id)
	slot.modulate.a = 0.0
	return {"slot_id": slot.get_instance_id(), "seq": seq}


func _release_hand_claim(target_card_id: int) -> void:
	if target_card_id <= 0:
		return
	var left := int(_active_hand_ids.get(target_card_id, 0)) - 1
	if left <= 0:
		_active_hand_ids.erase(target_card_id)
	else:
		_active_hand_ids[target_card_id] = left


func _track_target_slot(bd: Control, target_card_id: int, target_node_id: int, claimed_slot_id: Array[int], claimed_seq: Array[int]) -> Control:
	if target_card_id > 0 and is_instance_valid(bd):
		if claimed_slot_id[0] != 0:
			var candidate := instance_from_id(claimed_slot_id[0]) as Control
			if is_instance_valid(candidate) and int(bd._held_action_card_id(candidate.get_meta("card", null))) == target_card_id:
				return candidate
			claimed_slot_id[0] = 0
		var found := _find_hand_slot(bd, target_card_id)
		if found != null:
			claimed_seq[0] = int(found.get_meta("transfer_anim_seq", 0)) + 1
			found.set_meta("transfer_anim_seq", claimed_seq[0])
			found.set_meta("transfer_anim_card_id", target_card_id)
			found.modulate.a = 0.0
			claimed_slot_id[0] = found.get_instance_id()
			return found
	elif target_node_id != 0:
		var tn := instance_from_id(target_node_id) as Control
		if is_instance_valid(tn) and tn.is_visible_in_tree():
			return tn
	return null


func _find_hand_slot(board: Control, card_id: int) -> Control:
	if card_id <= 0 or board == null or not is_instance_valid(board) or board._hand == null:
		return null
	for child in board._hand.get_children():
		if child is Control and int(board._held_action_card_id(child.get_meta("card", null))) == card_id:
			return child as Control
	return null


func _restore_orphaned_hand_slots(board: Control) -> void:
	if board == null or not is_instance_valid(board) or board._hand == null:
		return
	for child in board._hand.get_children():
		if not (child is Control) or not child.has_meta("transfer_anim_card_id"):
			continue
		var cid := int(child.get_meta("transfer_anim_card_id", 0))
		if cid > 0 and _active_hand_ids.has(cid):
			continue
		if (child as Control).modulate.a < 0.99:
			(child as Control).modulate.a = 1.0
		child.remove_meta("transfer_anim_card_id")


func _play_pile_impact(target: Control, sx: float, sy: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	var base_scale: Vector2 = target.get_meta("transfer_base_scale", target.scale)
	if not target.has_meta("transfer_base_scale"):
		target.set_meta("transfer_base_scale", base_scale)
	var seq := int(target.get_meta("transfer_pile_seq", 0)) + 1
	target.set_meta("transfer_pile_seq", seq)
	target.pivot_offset = target.size * 0.5
	target.scale = Vector2(base_scale.x * sx, base_scale.y * sy)
	var tid := target.get_instance_id()
	var tw := target.create_tween()
	tw.tween_property(target, "scale", Vector2(base_scale.x * 0.98, base_scale.y * 1.03), 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(target, "scale", base_scale, 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_callback(func() -> void:
		var node := instance_from_id(tid) as Control
		if is_instance_valid(node) and int(node.get_meta("transfer_pile_seq", 0)) == seq:
			node.scale = base_scale
	)


func _spawn_sparks(layer: Control, center: Vector2, base_r: float, accent: Color, count: int, duration: float) -> void:
	for i in range(count):
		var angle := TAU * float(i) / float(maxi(1, count)) + 0.40
		var dir := Vector2(cos(angle), sin(angle))
		var spark := ColorRect.new()
		spark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		spark.size = Vector2(11.0, 2.5)
		spark.pivot_offset = spark.size * 0.5
		spark.rotation = angle
		spark.color = Color(1.0, 0.96, 0.84, 0.94) if i % 2 == 0 else accent
		spark.global_position = center + dir * (base_r * 0.25) - spark.size * 0.5
		spark.z_index = LAYER_Z + 1
		layer.add_child(spark)
		var dist := base_r * (0.98 if i % 2 == 0 else 0.74)
		var stw := spark.create_tween()
		stw.tween_property(spark, "global_position", center + dir * dist - spark.size * 0.5, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		stw.parallel().tween_property(spark, "scale:x", 0.15, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		stw.parallel().tween_property(spark, "modulate:a", 0.0, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		stw.chain()
		stw.tween_callback(spark.queue_free)


static func _quad_bezier_tangent(p0: Vector2, p1: Vector2, p2: Vector2, t: float) -> Vector2:
	return 2.0 * (1.0 - t) * (p1 - p0) + 2.0 * t * (p2 - p1)


func _build_transfer_actor(card_size: Vector2, tex: Texture2D, accent: Color) -> Control:
	var root := Control.new()
	root.name = "TransferActor"
	root.size = card_size
	root.pivot_offset = card_size * 0.5
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.z_index = LAYER_Z

	var shadow := Panel.new()
	shadow.name = "Shadow"
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shadow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shadow.position = Vector2(6.0, 10.0)
	var sh_sb := StyleBoxFlat.new()
	sh_sb.bg_color = Color(0.0, 0.0, 0.0, 0.46)
	sh_sb.set_corner_radius_all(6)
	sh_sb.shadow_color = Color(0.0, 0.0, 0.0, 0.42)
	sh_sb.shadow_size = 14
	shadow.add_theme_stylebox_override("panel", sh_sb)
	root.add_child(shadow)

	var glow := TextureRect.new()
	glow.name = "Glow"
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.texture = _glow_tex
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glow.offset_left = -18.0
	glow.offset_top = -18.0
	glow.offset_right = 18.0
	glow.offset_bottom = 18.0
	glow.modulate = Color(accent.r, accent.g, accent.b, 0.24)
	glow.z_index = -1
	root.add_child(glow)

	var backing := Panel.new()
	backing.name = "Backing"
	backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backing.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backing.z_index = 0
	var bk_sb := StyleBoxFlat.new()
	bk_sb.bg_color = Color(0.02, 0.03, 0.05, 1.0)
	bk_sb.set_corner_radius_all(4)
	backing.add_theme_stylebox_override("panel", bk_sb)
	root.add_child(backing)

	var img := TextureRect.new()
	img.name = "Img"
	img.texture = tex
	img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	img.mouse_filter = Control.MOUSE_FILTER_IGNORE
	img.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	img.z_index = 1
	root.add_child(img)

	var sheen := ColorRect.new()
	sheen.name = "Sheen"
	sheen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheen.color = Color(1.0, 0.97, 0.88, 1.0)
	sheen.modulate.a = 0.0
	sheen.z_index = 2
	root.add_child(sheen)

	var frame := Panel.new()
	frame.name = "Frame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.z_index = 3
	var fr_sb := StyleBoxFlat.new()
	fr_sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	fr_sb.border_color = Color(accent.r, accent.g, accent.b, 0.86)
	fr_sb.set_border_width_all(1)
	fr_sb.set_expand_margin_all(1.0)
	fr_sb.set_corner_radius_all(4)
	fr_sb.shadow_color = Color(accent.r, accent.g, accent.b, 0.36)
	fr_sb.shadow_size = 6
	frame.add_theme_stylebox_override("panel", fr_sb)
	root.add_child(frame)
	return root
