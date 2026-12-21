extends Control

## 联机大厅全屏选人仪式控制器：
## 严格四阶段：3D 掷骰决序 -> 按骰子顺位轮流选主（不可同选）-> 从者召唤动画 -> 全员就绪自动进入战局。
## 每次进入新阶段自动展开全屏仪式，避免最小化导致跳过召唤动画。

signal choose_master_requested(seat: int, master_name: String)
signal summon_ready_requested()
signal roll_dice_requested(seat: int)
signal begin_match_requested()

const BACKGROUND_SCENE = preload("res://assets/scenes/selection_room/background.tscn")
const MASTER_SELECT_SCENE = preload("res://assets/scenes/selection_room/master_select.tscn")
const SUMMON_SCENE = preload("res://assets/scenes/selection_room/summoning.tscn")
const WAITING_SCENE = preload("res://assets/scenes/selection_room/waiting.tscn")
const DICE_ORDER_SCENE = preload("res://assets/scenes/selection_room/dice_order.tscn")
const ArtResolver = preload("res://scripts/selection/visual/selection_art_resolver.gd")

var _stage_host: Control
var _minimize_button: Button
var _active_mode := ""
var _active_view: Control = null
var _waiting_view: Control = null
var _minimized := false
var _was_selecting := false
var _last_stage := ""
var _dice_anim_done := false
var _summon_submitted := false
var _auto_begin_sent := false
var _current_seat := -1
var _last_master_sig := ""
var _last_sync: Dictionary = {}
var _bound_session = null

func bind_session(target_session) -> void:
	if _bound_session == target_session:
		return
	if _bound_session != null and _bound_session.has_signal("rejected") and _bound_session.rejected.is_connected(on_request_rejected):
		_bound_session.rejected.disconnect(on_request_rejected)
	_bound_session = target_session
	if _bound_session == null:
		return
	choose_master_requested.connect(func(seat: int, master_name: String):
		if _bound_session != null:
			_bound_session.request("choose_master", {"seat": seat, "name": master_name})
	)
	summon_ready_requested.connect(func():
		if _bound_session != null:
			_bound_session.request("summon_ready", {})
	)
	roll_dice_requested.connect(func(seat: int):
		if _bound_session != null:
			_bound_session.request("roll_dice", {"seat": seat})
	)
	if _bound_session.has_signal("rejected") and not _bound_session.rejected.is_connected(on_request_rejected):
		_bound_session.rejected.connect(on_request_rejected)

func on_request_rejected(_reason: String = "") -> void:
	if not _was_selecting:
		return
	_last_master_sig = ""
	_summon_submitted = false
	_auto_begin_sent = false
	if not _last_sync.is_empty():
		call_deferred("_resync_latest")

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 20
	visible = false

	var backdrop := ColorRect.new()
	backdrop.name = "OpaqueBackdrop"
	backdrop.color = Color(0.02, 0.03, 0.05, 1.0)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_stage_host = Control.new()
	_stage_host.name = "StageHost"
	add_child(_stage_host)
	_stage_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var top_bar := PanelContainer.new()
	top_bar.name = "TopBar"
	top_bar.anchor_left = 1.0
	top_bar.anchor_right = 1.0
	top_bar.offset_left = -210.0
	top_bar.offset_top = 20.0
	top_bar.offset_right = -20.0
	top_bar.offset_bottom = 68.0
	add_child(top_bar)

	_minimize_button = Button.new()
	_minimize_button.text = "查看大厅状态"
	_minimize_button.pressed.connect(func():
		_minimized = true
		visible = false
	)
	top_bar.add_child(_minimize_button)

func reopen() -> void:
	if _was_selecting:
		_minimized = false
		visible = true

func sync(room_view: Dictionary, selection_view: Dictionary, self_member_id: int, is_host: bool, busy: bool) -> void:
	var selecting: bool = str(room_view.get("phase", "")) == "selecting" and not selection_view.is_empty()
	if not selecting:
		if _was_selecting:
			_clear_stage()
		_was_selecting = false
		_minimized = false
		_last_stage = ""
		_dice_anim_done = false
		_summon_submitted = false
		_auto_begin_sent = false
		_last_sync.clear()
		visible = false
		return

	_last_sync = {
		"room_view": room_view,
		"selection_view": selection_view,
		"self_member_id": self_member_id,
		"is_host": is_host,
		"busy": busy,
	}

	var ritual: Dictionary = selection_view.get("ritual", {})
	var stage: String = str(ritual.get("stage", "dice"))
	if not _was_selecting:
		_was_selecting = true
		_minimized = false
		_last_stage = stage
		_dice_anim_done = (stage != "dice")
		_summon_submitted = false
		_auto_begin_sent = false
	elif stage != _last_stage:
		_last_stage = stage
		# 每次进入下一仪式阶段都自动展开全屏，防止跳过选主或召唤动画。
		_minimized = false
	if stage != "ready":
		_auto_begin_sent = false
	if stage != "summon":
		_summon_submitted = false
	visible = not _minimized

	var my_seats: Array = selection_view.get("seats", [])
	var choices: Array = selection_view.get("choices", [])
	var selected: Array = selection_view.get("selected", [])
	_current_seat = int(my_seats[0]) if not my_seats.is_empty() else -1

	# 最后一位玩家掷完骰子时权威已切到 master；先让 3D 骰子把落盘和 1.5 秒顺位展示播完再自动切入选主。
	if stage == "master" and _active_mode == "dice" and not _dice_anim_done:
		_sync_dice_stage(room_view, selected, my_seats, ritual)
		return

	match stage:
		"dice":
			_sync_dice_stage(room_view, selected, my_seats, ritual)
		"master":
			_sync_master_stage(room_view, choices, selected, my_seats, ritual)
		"summon":
			_sync_summon_stage(room_view, selected, my_seats, ritual)
		"ready":
			_sync_ready_stage(room_view, selected, ritual, is_host, busy)
		_:
			_sync_dice_stage(room_view, selected, my_seats, ritual)

func _sync_dice_stage(room_view: Dictionary, selected: Array, my_seats: Array, ritual: Dictionary) -> void:
	var dice_state: Dictionary = ritual.get("dice", {})
	if _active_mode != "dice":
		_dice_anim_done = false
		var view = DICE_ORDER_SCENE.instantiate()
		_mount_mode("dice", view)
		var players := _build_dice_players(room_view, selected)
		var local_seat := int(my_seats[0]) if not my_seats.is_empty() else -1
		view.configure(players, {
			"local_player_id": local_seat,
			"remote_mode": true,
			"can_proceed": false,
			"auto_proceed_seconds": 1.5,
		})
		view.roll_intent_requested.connect(func(_round_id: int, pid: int):
			roll_dice_requested.emit(pid)
		)
		view.proceed_requested.connect(func(_order: Array):
			_dice_anim_done = true
			if not _last_sync.is_empty():
				call_deferred("_resync_latest")
		)
	if _active_view != null and _active_view.has_method("sync_remote_state"):
		_active_view.sync_remote_state(dice_state)

func _resync_latest() -> void:
	if _last_sync.is_empty() or not is_inside_tree():
		return
	sync(_last_sync.room_view, _last_sync.selection_view, _last_sync.self_member_id, _last_sync.is_host, _last_sync.busy)

func _sync_master_stage(room_view: Dictionary, choices: Array, selected: Array, my_seats: Array, ritual: Dictionary) -> void:
	var seat_names := _seat_names_map(room_view)
	var pick_order: Array = ritual.get("pick_order", [])
	var current_picker: int = int(ritual.get("current_picker", -1))
	var taken_owners: Dictionary = {}
	var taken: Array = []
	var my_picked: Dictionary = {}
	for item in selected:
		var item_seat := int(item.get("seat", -1))
		var item_master := str(item.get("master", ""))
		if item_master.is_empty():
			continue
		taken.append(item_master)
		taken_owners[item_master] = str(seat_names.get(item_seat, "座位 %d" % (item_seat + 1)))
		if my_seats.has(item_seat):
			my_picked[item_seat] = item_master

	var is_my_turn := current_picker >= 0 and my_seats.has(current_picker) and not choices.is_empty()
	var entries := _build_master_entries()
	if is_my_turn:
		var selectable: Dictionary = {}
		for c in choices:
			if int(c.get("seat", -1)) == current_picker:
				selectable[str(c.get("name", ""))] = true
		for entry in entries:
			if not selectable.has(entry.id) and not taken.has(entry.id):
				taken.append(entry.id)

	var order_names: PackedStringArray = []
	for s in pick_order:
		var sid := int(s)
		var base := str(seat_names.get(sid, "座位 %d" % (sid + 1)))
		order_names.append(("▶ " + base) if sid == current_picker else base)
	var order_text := " → ".join(order_names)
	var picker_name := str(seat_names.get(current_picker, "座位 %d" % (current_picker + 1))) if current_picker >= 0 else ""

	var title_text := "联机选人 · 按顺位轮流选主"
	var sub_text := ("选主顺位：" + order_text) if not order_text.is_empty() else "按骰子顺位轮流选取御主"
	var hint_text := ""
	var locked_btn := ""
	if is_my_turn:
		hint_text = "轮到你选取御主！已选御主不可重复选取。"
	elif not my_picked.is_empty():
		hint_text = "你已完成御主选取，当前轮到 %s 选取（可预览剩余御主）" % picker_name if not picker_name.is_empty() else "你已完成御主选取，等待其他玩家…"
		locked_btn = "已锁定 · 等待 %s…" % picker_name if not picker_name.is_empty() else "已锁定 · 等待其他玩家…"
	elif not picker_name.is_empty():
		hint_text = "当前轮到 %s 选取御主，请等待轮到你的顺位…" % picker_name
		locked_btn = "等待 %s 选取御主…" % picker_name
	else:
		hint_text = "等待其他玩家完成御主选取…"
		locked_btn = "等待中…"

	var sig := "%d|%s|%s|%s" % [current_picker, str(is_my_turn), ",".join(PackedStringArray(taken)), hint_text]
	if _active_mode != "master_pick":
		var view = MASTER_SELECT_SCENE.instantiate()
		_mount_mode("master_pick", view)
		_last_master_sig = sig
		view.configure(entries, taken, {
			"title": title_text,
			"subtitle": sub_text,
			"hint": hint_text,
			"taken_owners": taken_owners,
			"locked": not is_my_turn,
			"locked_button_text": locked_btn,
		})
		view.master_selected.connect(func(master_id: String):
			if _active_view != null and _active_view.has_method("set_locked"):
				_active_view.set_locked(true, "正在提交御主选择…", "提交中…")
			var target_seat: int = int(_last_sync.get("selection_view", {}).get("ritual", {}).get("current_picker", _current_seat))
			choose_master_requested.emit(target_seat, master_id)
		)
	elif sig != _last_master_sig and _active_view != null:
		_last_master_sig = sig
		if _active_view.has_method("set_taken_owners"):
			_active_view.set_taken_owners(taken_owners)
		else:
			_active_view.set_taken_master_ids(taken)
		if _active_view.has_method("set_header"):
			_active_view.set_header(title_text, sub_text, hint_text)
		if _active_view.has_method("set_locked"):
			_active_view.set_locked(not is_my_turn, hint_text, locked_btn)

func _sync_summon_stage(room_view: Dictionary, selected: Array, my_seats: Array, ritual: Dictionary) -> void:
	var ready_seats: Array = ritual.get("summon_ready", [])
	var need_local_summon := false
	for seat_var in my_seats:
		if not ready_seats.has(int(seat_var)):
			need_local_summon = true
			break
	if need_local_summon and not _summon_submitted:
		if _active_mode != "summon":
			var view = SUMMON_SCENE.instantiate()
			_mount_mode("summon", view)
			var my_sv: Dictionary = ritual.get("my_servant", {})
			var sv_obj = _find_servant_by_name(str(my_sv.get("name", "")))
			var tex: Texture2D = ArtResolver.resolve_servant_portrait_texture(sv_obj)
			var sv_title := ""
			if not my_sv.is_empty():
				sv_title = "%s · %s" % [str(my_sv.get("servant_class", "")).capitalize(), str(my_sv.get("shown_name", my_sv.get("name", "")))]
			view.configure({
				"servant_texture": tex,
				"servant_title": sv_title,
				"status_text": "全员御主选定完毕 · 点击召唤你的从者",
				"auto_transition_to_waiting": true,
				"reveal_hold_seconds": 1.6,
				"waiting_players": _build_waiting_players(room_view, selected),
				"waiting_arrived": ready_seats,
				"waiting_status_text": "等待其他玩家完成从者召唤",
			})
			view.summoning_finished.connect(func():
				if not _summon_submitted:
					_summon_submitted = true
					summon_ready_requested.emit()
			)
		elif _active_view != null and _active_view.has_method("update_waiting_arrivals"):
			_active_view.update_waiting_arrivals(ready_seats)
	else:
		_show_waiting_stage(room_view, selected, ready_seats, "等待其他玩家完成从者召唤")

func _sync_ready_stage(room_view: Dictionary, selected: Array, ritual: Dictionary, is_host: bool, busy: bool) -> void:
	var ready_seats: Array = ritual.get("summon_ready", [])
	_show_waiting_stage(room_view, selected, ready_seats, "全员从者召唤完成 · 正在自动进入圣杯战争…")
	if is_host and not busy and not _auto_begin_sent:
		_auto_begin_sent = true
		call_deferred("_emit_auto_begin")

func _emit_auto_begin() -> void:
	if is_inside_tree() and _was_selecting and _last_stage == "ready":
		begin_match_requested.emit()

func _show_waiting_stage(room_view: Dictionary, selected: Array, arrived: Array, message: String) -> void:
	if _active_mode != "waiting":
		var wrapper := Control.new()
		var bg := BACKGROUND_SCENE.instantiate()
		wrapper.add_child(bg)
		var waiting := WAITING_SCENE.instantiate()
		wrapper.add_child(waiting)
		_mount_mode("waiting", wrapper)
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		waiting.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_waiting_view = waiting
		_waiting_view.configure_waiting(_build_waiting_players(room_view, selected), arrived, message)
	elif is_instance_valid(_waiting_view):
		_waiting_view.configure_waiting(_build_waiting_players(room_view, selected), arrived, message)

func _mount_mode(mode: String, node: Control) -> void:
	_clear_stage()
	_active_mode = mode
	_active_view = node
	_stage_host.add_child(node)
	node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _clear_stage() -> void:
	_active_mode = ""
	_waiting_view = null
	_last_master_sig = ""
	if is_instance_valid(_active_view):
		_active_view.queue_free()
	_active_view = null

func _build_master_entries() -> Array:
	var result: Array = []
	for m in GameStart.get_masters_can_use():
		result.append({
			"id": str(m._name),
			"name": str(m.get_shown_name()),
			"avatar": ArtResolver.resolve_master_avatar_texture(m),
			"portrait": ArtResolver.resolve_master_portrait_texture(m),
		})
	return result

func _find_master_by_name(master_name: String):
	for m in GameStart.get_masters_can_use():
		if str(m._name) == master_name:
			return m
	return null

func _find_servant_by_name(servant_name: String):
	for sv in GameStart.get_servants_can_use():
		if str(sv._name) == servant_name:
			return sv
	return null

func _seat_names_map(room_view: Dictionary) -> Dictionary:
	var names: Dictionary = {}
	var seat := 0
	for m in room_view.get("members", []):
		if not m is Dictionary or bool(m.get("spectator", false)):
			continue
		names[seat] = str(m.get("name", "玩家 %d" % (seat + 1)))
		seat += 1
	var settings: Dictionary = room_view.get("settings", {})
	var total := maxi(int(settings.get("player_count", 0)), seat + int(settings.get("ai_count", 0)))
	var ai_num := 1
	while seat < total:
		names[seat] = "AI %d" % ai_num
		ai_num += 1
		seat += 1
	return names

func _build_waiting_players(room_view: Dictionary, selected: Array) -> Array:
	var seat_names := _seat_names_map(room_view)
	var chosen_by_seat: Dictionary = {}
	for item in selected:
		chosen_by_seat[int(item.get("seat", -1))] = str(item.get("master", ""))
	var seats: Array = seat_names.keys()
	for s in chosen_by_seat:
		if not seats.has(s):
			seats.append(s)
	seats.sort()
	var players: Array = []
	for s in seats:
		var m_obj = _find_master_by_name(str(chosen_by_seat.get(s, "")))
		var tex: Texture2D = ArtResolver.resolve_master_avatar_texture(m_obj)
		var m_label := str(m_obj.get_shown_name()) if m_obj != null else "选主中"
		players.append({
			"id": int(s),
			"name": "%s (%s)" % [str(seat_names.get(s, "座位 %d" % (int(s) + 1))), m_label],
			"avatar_texture": tex,
		})
	return players

func _build_dice_players(room_view: Dictionary, selected: Array) -> Array:
	var seat_names := _seat_names_map(room_view)
	var chosen_by_seat: Dictionary = {}
	for item in selected:
		chosen_by_seat[int(item.get("seat", -1))] = str(item.get("master", ""))
	var seats: Array = seat_names.keys()
	for s in chosen_by_seat:
		if not seats.has(s):
			seats.append(s)
	seats.sort()
	var result: Array = []
	for s in seats:
		var m_obj = _find_master_by_name(str(chosen_by_seat.get(s, "")))
		var base_name := str(seat_names.get(s, "座位 %d" % (int(s) + 1)))
		var label := "%s (%s)" % [base_name, m_obj.get_shown_name()] if m_obj != null else base_name
		result.append({
			"player_id": int(s),
			"name": label,
			"ai": false,
		})
	return result
