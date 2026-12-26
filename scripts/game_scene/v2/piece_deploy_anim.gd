extends RefCounted
## 棋子部署与移动动效控制器（纯视觉层，不接触规则状态）。
## 监听战板刷新后的各玩家位置快照 diff：
## - 未部署(0) -> 任意战区席位/混战区：从玩家头像区起飞，经抛物弧落入目标席位并激发金/魔力涟漪冲击波。
## - 战区 A -> 战区 B（或同战区换席）：从旧席位实际全局坐标飞向新席位并落定。
## - 飞行期间隐藏目标真实头像，落位后平滑显现；支持收起竖条与展开主图两种形态。

const DEPLOY_FLY_SECONDS := 0.50
const MOVE_FLY_SECONDS := 0.44
const RIPPLE_SECONDS := 0.46
const ARC_HEIGHT_DEPLOY := 92.0
const ARC_HEIGHT_MOVE := 64.0
const TOKEN_SIZE := Vector2(54.0, 54.0)
const LAYER_Z := 82

var _layer: Control = null
var _observer_id: int = -2
var _initialized: bool = false
var _last_state: Dictionary = {}   # pid -> {"area_id": int, "loc_id": int, "center": Vector2}
var _flights: Dictionary = {}  # pid -> 当前飞行记录


func is_busy() -> bool:
	return not _flights.is_empty()


func reset() -> void:
	_initialized = false
	_last_state.clear()
	for pid in _flights.keys():
		_cancel_flight(pid)
	if _layer != null and is_instance_valid(_layer):
		for child in _layer.get_children():
			child.queue_free()


func sync_view(board: Control, view: Dictionary) -> void:
	if board == null or not is_instance_valid(board):
		return
	if view.is_empty():
		reset()
		return
	var observer := int(view.get("observer", -1))
	if observer != _observer_id:
		_observer_id = observer
		reset()
	var current_map := _collect_locations(board, view)
	if not _initialized:
		_last_state = current_map
		_initialized = true
		return
	if bool(view.get("game_over", false)):
		for pid in _flights.keys():
			_cancel_flight(pid)
		_last_state = current_map
		return

	var transitions: Array[Dictionary] = []
	for pid_var in current_map.keys():
		var pid: int = int(pid_var)
		var now_info: Dictionary = current_map[pid]
		var now_loc: int = int(now_info.get("loc_id", 0))
		var now_area: int = int(now_info.get("area_id", 0))
		var prev_info: Dictionary = _last_state.get(pid, {})
		var prev_loc: int = int(prev_info.get("loc_id", 0))
		var prev_area: int = int(prev_info.get("area_id", 0))
		if now_loc <= 0 or (now_loc == prev_loc and now_area == prev_area):
			continue
		transitions.append({
			"pid": pid,
			"is_deploy": prev_loc <= 0,
			"prev_center": prev_info.get("center", Vector2.ZERO),
			"area_id": now_area,
			"loc_id": now_loc,
			"player": now_info.get("player", {}),
		})

	_last_state = current_map
	for pid in _flights.keys():
		var flight: Dictionary = _flights[pid]
		var destination: Dictionary = current_map.get(pid, {})
		if destination.get("area_id") != flight.area_id or destination.get("loc_id") != flight.loc_id:
			_cancel_flight(pid)
		else:
			_restore_flight_target(flight)
	for flight in _flights.values():
		_bind_flight_target(board, flight)
	if transitions.is_empty():
		return
	_ensure_layer(board)
	for i in range(transitions.size()):
		var tr: Dictionary = transitions[i]
		_launch_transition(board, tr, float(i) * 0.08)


func _ensure_layer(board: Control) -> void:
	if _layer != null and is_instance_valid(_layer):
		return
	_layer = Control.new()
	_layer.name = "PieceAnimLayer"
	_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.z_index = LAYER_Z
	board.add_child(_layer)


func _collect_locations(board: Control, view: Dictionary) -> Dictionary:
	var players_by_id: Dictionary = {}
	for p in view.get("players", []):
		if p is Dictionary:
			players_by_id[int(p.get("id", -1))] = p

	var result: Dictionary = {}
	for area in view.get("areas", []):
		if not (area is Dictionary):
			continue
		var area_id := int(area.get("id", 0))
		for loc in area.get("locations", []):
			if not (loc is Dictionary):
				continue
			var loc_id := int(loc.get("id", 0))
			for pid_var in loc.get("players", []):
				var pid := int(pid_var)
				var target_avatar := _find_seat_avatar(board, area_id, pid)
				var center := target_avatar.get_global_rect().get_center() if target_avatar != null else _strip_center(board, area_id)
				result[pid] = {
					"area_id": area_id,
					"loc_id": loc_id,
					"center": center,
					"player": players_by_id.get(pid, {}),
				}
	for pid_var in players_by_id.keys():
		var pid := int(pid_var)
		if not result.has(pid):
			result[pid] = {"area_id": 0, "loc_id": 0, "center": Vector2.ZERO, "player": players_by_id[pid]}
	return result


func _find_seat_avatar(board: Control, area_id: int, pid: int) -> Control:
	var strips := board.get_node_or_null("Strips") as Control
	if strips == null:
		return null
	for strip in strips.get_children():
		if not (strip is Control) or int(strip.get_meta("area_id", 0)) != area_id:
			continue
		for path in ["Seats/SeatScroll/Row", "Seats/MeleeScroll/Row"]:
			var row := strip.get_node_or_null(path) as Control
			if row == null:
				continue
			for child in row.get_children():
				var av := child.get_node_or_null("Seat/Avatar") as Control
				if av == null:
					av = child.get_node_or_null("Avatar") as Control
				if av != null and av.visible and int(av.get_meta("seat_player", -1)) == pid:
					return av
	return null


func _strip_center(board: Control, area_id: int) -> Vector2:
	var strips := board.get_node_or_null("Strips") as Control
	if strips == null:
		return board.size * 0.5
	for strip in strips.get_children():
		if strip is Control and int(strip.get_meta("area_id", 0)) == area_id:
			return (strip as Control).get_global_rect().get_center()
	return board.size * 0.5


func _origin_center(board: Control, tr: Dictionary) -> Vector2:
	if not bool(tr.get("is_deploy", true)):
		var prev: Vector2 = tr.get("prev_center", Vector2.ZERO)
		if prev != Vector2.ZERO:
			return prev
	var pid: int = int(tr.get("pid", -1))
	if pid == int(board._local_player_id):
		var self_panel := board.get_node_or_null("Self") as Control
		if self_panel != null and self_panel.visible:
			var av := self_panel.get_node_or_null("Me/Avatar") as Control
			if av != null and av.is_visible_in_tree():
				return av.get_global_rect().get_center()
			return self_panel.get_global_rect().get_center()
	var rivals := board.get_node_or_null("Rivals") as Control
	if rivals != null:
		for rival in rivals.get_children():
			if rival is Control and int(rival.get_meta("turn_order_player_id", -1)) == pid:
				return rival.get_global_rect().get_center()
	return Vector2(board.size.x * 0.5, 110.0)


func _restore_flight_target(flight: Dictionary) -> void:
	var avatar := instance_from_id(int(flight.get("target_id", 0))) as Control
	if is_instance_valid(avatar):
		avatar.modulate.a = flight.target_alpha
	flight.target_id = 0


func _bind_flight_target(board: Control, flight: Dictionary) -> void:
	var avatar := _find_seat_avatar(board, flight.area_id, flight.pid)
	var target_id := avatar.get_instance_id() if avatar != null else 0
	if target_id == flight.get("target_id", 0):
		return
	_restore_flight_target(flight)
	if avatar != null:
		flight.target_id = target_id
		flight.target_alpha = avatar.modulate.a
		avatar.modulate.a = 0.0


func _cancel_flight(pid: int) -> void:
	var flight: Dictionary = _flights[pid]
	_restore_flight_target(flight)
	var token := instance_from_id(int(flight.get("token_id", 0))) as Control
	if is_instance_valid(token):
		token.hide()
		token.queue_free()
	_flights.erase(pid)


func _launch_transition(board: Control, tr: Dictionary, delay: float) -> void:
	var pid: int = int(tr.get("pid", -1))
	var area_id: int = int(tr.get("area_id", 0))
	var is_deploy: bool = bool(tr.get("is_deploy", true))
	var player: Dictionary = tr.get("player", {})
	var start_center := _origin_center(board, tr)
	var board_id := board.get_instance_id()
	tr.target_id = 0
	_flights[pid] = tr
	# 刷新席位后立刻隐藏目标，布局完成后再读取坐标。
	_bind_flight_target(board, tr)

	# 等待本帧布局/卷轴坐标更新稳定再读目标席位中心。
	await board.get_tree().process_frame
	if not is_same(_flights.get(pid), tr):
		return
	if not is_instance_valid(instance_from_id(board_id)) or not is_instance_valid(_layer):
		_cancel_flight(pid)
		return

	_bind_flight_target(board, tr)
	var target_av := instance_from_id(int(tr.target_id)) as Control
	var end_center := target_av.get_global_rect().get_center() if target_av != null else _strip_center(board, area_id)
	var is_self := pid == int(board._local_player_id)

	if _last_state.has(pid):
		_last_state[pid]["center"] = end_center

	var token := _build_token(board, player, is_self)
	_layer.add_child(token)
	var end_size := target_av.get_global_rect().size if (target_av != null and target_av.get_global_rect().size.x >= 16.0) else TOKEN_SIZE
	var start_size := TOKEN_SIZE * (1.28 if is_deploy else 1.08)
	token.size = start_size
	token.pivot_offset = start_size * 0.5
	token.global_position = start_center - start_size * 0.5
	token.scale = Vector2(0.45, 0.45) if is_deploy else Vector2(0.95, 0.95)
	token.modulate.a = 0.0 if is_deploy else 1.0

	var duration := DEPLOY_FLY_SECONDS if is_deploy else MOVE_FLY_SECONDS
	var arc_h := ARC_HEIGHT_DEPLOY if is_deploy else ARC_HEIGHT_MOVE
	var token_id := token.get_instance_id()
	tr.token_id = token_id
	# 顺便把刚落子的玩家高亮一瞬：若玩家在当前未展开竖条中，同时在其竖条位置激发定位脉冲。
	var tw := token.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
	tw.tween_method(func(t: float) -> void:
		var tk := instance_from_id(token_id) as Control
		var bd := instance_from_id(board_id) as Control
		if not is_instance_valid(tk) or not is_instance_valid(bd):
			return
		var live_target := instance_from_id(int(tr.target_id)) as Control
		var dest := live_target.get_global_rect().get_center() if is_instance_valid(live_target) else end_center
		var dest_sz := live_target.get_global_rect().size if (is_instance_valid(live_target) and live_target.get_global_rect().size.x >= 16.0) else end_size
		var eased := 1.0 - pow(1.0 - t, 3.0)
		var pos := start_center.lerp(dest, eased)
		pos.y -= sin(t * PI) * arc_h
		var sz := start_size.lerp(dest_sz, eased)
		tk.size = sz
		tk.pivot_offset = sz * 0.5
		tk.global_position = pos - sz * 0.5
		var launch_scale := 0.45 if is_deploy else 0.95
		var lift_scale := lerpf(launch_scale, 1.0, smoothstep(0.0, 0.22, t)) + sin(t * PI) * (0.28 if is_deploy else 0.20)
		tk.scale = Vector2.ONE * lift_scale
	, 0.0, 1.0, duration)
	if is_deploy:
		tw.parallel().tween_property(token, "modulate:a", 1.0, 0.09)
	tw.finished.connect(_finish_flight.bind(tr, board_id, end_center, is_self))


func _finish_flight(tr: Dictionary, board_id: int, end_center: Vector2, is_self: bool) -> void:
	var pid: int = tr.pid
	if not is_same(_flights.get(pid), tr):
		return

	var final_center := end_center
	var live_end := instance_from_id(int(tr.target_id)) as Control
	_cancel_flight(pid)
	if is_instance_valid(live_end):
		final_center = live_end.get_global_rect().get_center()
		if _last_state.has(pid):
			_last_state[pid]["center"] = final_center
		# 落子回弹反馈
		live_end.pivot_offset = live_end.size * 0.5
		live_end.scale = Vector2(1.24, 0.84)
		var bounce := live_end.create_tween()
		bounce.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		bounce.tween_property(live_end, "scale", Vector2.ONE, 0.24)
	var is_deploy: bool = tr.is_deploy
	if _layer != null and is_instance_valid(_layer):
		_spawn_landing_ripple(final_center, is_self, is_deploy)
	var live_board := instance_from_id(board_id) as Control
	if is_instance_valid(live_board):
		_emit_landing_sfx(live_board, SfxIds.PIECE_DEPLOY if is_deploy else SfxIds.PIECE_MOVE)


func _emit_landing_sfx(board: Control, sfx_id: String) -> void:
	if board == null or not is_instance_valid(board) or sfx_id.is_empty():
		return
	var bridge := board.get_node_or_null("BattleSfxBridge")
	if bridge != null and bridge.has_method("emit_anim_landing_sfx"):
		bridge.call("emit_anim_landing_sfx", sfx_id)
		return
	var sfx := board.get_node_or_null("/root/SfxManager")
	if sfx != null and sfx.has_method("play"):
		sfx.call("play", sfx_id)


func _build_token(board: Control, player: Dictionary, is_self: bool) -> Control:
	var panel := Panel.new()
	panel.name = "FlyingPiece"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.12, 0.96)
	style.border_color = Color(0.36, 0.80, 1.0, 0.98) if is_self else Color(0.96, 0.80, 0.42, 0.98)
	style.set_border_width_all(3)
	style.set_corner_radius_all(32)
	style.shadow_color = Color(0.20, 0.68, 1.0, 0.55) if is_self else Color(0.95, 0.72, 0.25, 0.55)
	style.shadow_size = 16
	panel.add_theme_stylebox_override("panel", style)

	var tpl_avatar := board.get_node_or_null("Templates/SeatSlot/Seat/Avatar/Img") as TextureRect
	var img := TextureRect.new()
	img.name = "Img"
	img.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	img.offset_left = 3.0
	img.offset_top = 3.0
	img.offset_right = -3.0
	img.offset_bottom = -3.0
	img.mouse_filter = Control.MOUSE_FILTER_IGNORE
	img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	if tpl_avatar != null and tpl_avatar.material != null:
		img.material = tpl_avatar.material
	panel.add_child(img)
	var avatar_path := str(player.get("avatar", ""))
	if not avatar_path.is_empty():
		board._set_img(panel, "Img", avatar_path)
	return panel


func _spawn_landing_ripple(center: Vector2, is_self: bool, is_deploy: bool) -> void:
	var accent := Color(0.36, 0.84, 1.0, 0.92) if is_self else Color(0.98, 0.82, 0.42, 0.92)
	var rings := 2 if is_deploy else 1
	for idx in range(rings):
		var ring := Panel.new()
		ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var base_d := 48.0
		ring.size = Vector2(base_d, base_d)
		ring.pivot_offset = Vector2(base_d * 0.5, base_d * 0.5)
		ring.global_position = center - ring.pivot_offset
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(accent.r, accent.g, accent.b, 0.16 if idx == 0 else 0.0)
		sb.border_color = accent
		sb.set_border_width_all(3 if idx == 0 else 2)
		sb.set_corner_radius_all(48)
		ring.add_theme_stylebox_override("panel", sb)
		ring.scale = Vector2(0.55, 0.55)
		_layer.add_child(ring)

		var target_scale := 2.25 if idx == 0 else 2.85
		var delay := float(idx) * 0.08
		var tw := ring.create_tween().set_parallel(true)
		tw.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(ring, "scale", Vector2.ONE * target_scale, RIPPLE_SECONDS).set_delay(delay)
		tw.tween_property(ring, "modulate:a", 0.0, RIPPLE_SECONDS).set_delay(delay)
		tw.set_parallel(false)
		tw.tween_callback(ring.queue_free)
