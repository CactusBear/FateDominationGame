extends Control

## 联机大厅全屏选人仪式控制器：
## 串联 御主选取 -> 从者召唤 -> 沙漏等待 -> 3D 掷骰决序，支持随时最小化回大厅与重新展开。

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
var _summon_submitted := false
var _current_seat := -1
var _last_taken_sig := ""

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 20
	visible = false

	_stage_host = Control.new()
	_stage_host.name = "StageHost"
	_stage_host.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_stage_host)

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

func sync(room_view: Dictionary, selection_view: Dictionary, _self_member_id: int, is_host: bool, busy: bool) -> void:
	var selecting: bool = str(room_view.get("phase", "")) == "selecting" and not selection_view.is_empty()
	if not selecting:
		if _was_selecting:
			_clear_stage()
		_was_selecting = false
		_minimized = false
		_summon_submitted = false
		visible = false
		return
	if not _was_selecting:
		_was_selecting = true
		_minimized = false
		_summon_submitted = false
	visible = not _minimized

	var ritual: Dictionary = selection_view.get("ritual", {})
	var stage: String = str(ritual.get("stage", "master"))
	var my_seats: Array = selection_view.get("seats", [])
	var choices: Array = selection_view.get("choices", [])
	var selected: Array = selection_view.get("selected", [])
	_current_seat = int(my_seats[0]) if not my_seats.is_empty() else -1

	match stage:
		"master":
			_sync_master_stage(room_view, choices, selected)
		"summon":
			_sync_summon_stage(room_view, selected, my_seats, ritual)
		"dice":
			_sync_dice_stage(room_view, selected, my_seats, ritual, is_host, busy)
		_:
			_sync_master_stage(room_view, choices, selected)

func _sync_master_stage(room_view: Dictionary, choices: Array, selected: Array) -> void:
	if not choices.is_empty():
		var seat := int(choices[0].get("seat", _current_seat))
		var selectable: Dictionary = {}
		for c in choices:
			if int(c.get("seat", -1)) == seat:
				selectable[str(c.get("name", ""))] = true
		var taken: Array = []
		var my_picked_master := ""
		for item in selected:
			var item_seat := int(item.get("seat", -1))
			var item_master := str(item.get("master", ""))
			if item_seat == seat:
				my_picked_master = item_master
			else:
				taken.append(item_master)
		var entries := _build_master_entries()
		for entry in entries:
			if not selectable.has(entry.id) and not taken.has(entry.id):
				taken.append(entry.id)
		var sig := "%d|%s|%s" % [seat, my_picked_master, ",".join(PackedStringArray(taken))]
		var sub_text := "已选取御主 · 等待其他玩家选取（可改选）" if not my_picked_master.is_empty() else "ONLINE MASTER SELECTION  /  SEAT %d" % (seat + 1)
		var btn_text := "改选御主" if not my_picked_master.is_empty() else "确认御主"
		if _active_mode != "master_pick":
			_mount_mode("master_pick", MASTER_SELECT_SCENE.instantiate())
			_last_taken_sig = sig
			_active_view.configure(entries, taken, {
				"title": "联机选人 · 御主选取",
				"subtitle": sub_text,
				"confirm_text": btn_text,
			})
			_active_view.master_selected.connect(func(master_id: String):
				choose_master_requested.emit(seat, master_id)
			)
		elif sig != _last_taken_sig:
			_last_taken_sig = sig
			_active_view.set_taken_master_ids(taken)
			if _active_view.has_node("Stage/Subtitle"):
				_active_view.get_node("Stage/Subtitle").text = sub_text
			if _active_view.has_node("Stage/ConfirmButton"):
				_active_view.get_node("Stage/ConfirmButton").text = btn_text
	else:
		var arrived: Array = []
		for item in selected:
			arrived.append(int(item.get("seat", -1)))
		_show_waiting_stage(room_view, selected, arrived, "等待其他玩家完成御主选取")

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

func _sync_dice_stage(room_view: Dictionary, selected: Array, my_seats: Array, ritual: Dictionary, is_host: bool, busy: bool) -> void:
	var dice_state: Dictionary = ritual.get("dice", {})
	if _active_mode != "dice":
		var view = DICE_ORDER_SCENE.instantiate()
		_mount_mode("dice", view)
		var players := _build_dice_players(room_view, selected)
		var local_seat := int(my_seats[0]) if not my_seats.is_empty() else -1
		view.configure(players, {
			"local_player_id": local_seat,
			"remote_mode": true,
			"can_proceed": is_host and not busy,
			"proceed_text": "进入战局" if is_host else "等待房主开启战局",
		})
		view.roll_intent_requested.connect(func(_round_id: int, pid: int):
			roll_dice_requested.emit(pid)
		)
		view.proceed_requested.connect(func(_order: Array):
			begin_match_requested.emit()
		)
	if _active_view != null and _active_view.has_method("sync_remote_state"):
		_active_view.sync_remote_state(dice_state)
		_active_view.set_can_proceed(is_host and not busy, "进入战局" if is_host else "等待房主开启战局")

func _show_waiting_stage(room_view: Dictionary, selected: Array, arrived: Array, message: String) -> void:
	if _active_mode != "waiting":
		var wrapper := Control.new()
		wrapper.set_anchors_preset(Control.PRESET_FULL_RECT)
		var bg := BACKGROUND_SCENE.instantiate()
		wrapper.add_child(bg)
		var waiting := WAITING_SCENE.instantiate()
		wrapper.add_child(waiting)
		_mount_mode("waiting", wrapper)
		_waiting_view = waiting
		_waiting_view.configure_waiting(_build_waiting_players(room_view, selected), arrived, message)
	elif is_instance_valid(_waiting_view):
		_waiting_view.configure_waiting(_build_waiting_players(room_view, selected), arrived, message)

func _mount_mode(mode: String, node: Control) -> void:
	_clear_stage()
	_active_mode = mode
	_active_view = node
	_stage_host.add_child(node)

func _clear_stage() -> void:
	_active_mode = ""
	_waiting_view = null
	_last_taken_sig = ""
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
