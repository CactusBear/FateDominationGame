extends RefCounted

## B 方案联机大厅的房间内渲染：房间码、席位网格、开局检核、阻塞卡与成员操作条。

const Style = preload("res://scripts/net/ui/lobby_style.gd")
const RoomCards = preload("res://scripts/net/ui/lobby_room_cards.gd")

var last_quick_action := ""
var _last_room_sig := ""
var _in_room := false

func reset() -> void:
	_in_room = false
	_last_room_sig = ""

func refresh(screen) -> void:
	var view: Dictionary = screen.session.view
	var net_mode := screen.get_node_or_null("%Protocol/NetworkMode") as OptionButton
	var mode_idx: int = net_mode.selected if net_mode != null else 1
	var sig := "%s|%d|%s|%d|%s|%s|%s|%d|%d|%s" % [
		str(view.get("revision", -1)),
		int(screen._selected_member),
		str(screen.session.data_revision),
		1 if screen._data_sync.running else 0,
		str(screen.session.server_room_code),
		str(view.get("phase", "")),
		str(screen._data_sync.error),
		int(view.get("settings", {}).get("ai_count", 0)),
		int(view.get("settings", {}).get("capacity", 0)),
		str(view.get("name", "")),
	]
	var room_code := ""
	if not screen.session.server_room_code.is_empty():
		room_code = screen.session.server_room_code
	else:
		var sig_room := screen.get_node_or_null("%P2P/Signaling/Room") as LineEdit
		if sig_room != null:
			room_code = sig_room.text.strip_edges()
	var code_card := screen.get_node_or_null("%RoomCodeCard") as Control
	var code_lbl := screen.get_node_or_null("%RoomCodeValue") as Label
	var renew_btn := screen.get_node_or_null("%RenewRoomCode") as Button
	if code_card != null:
		code_card.visible = not room_code.is_empty() or mode_idx in [1, 3]
	if code_lbl != null:
		code_lbl.text = room_code if not room_code.is_empty() else "待生成"
	if renew_btn != null:
		renew_btn.visible = mode_idx == 3 and screen._owner and not screen._signal.room_code.is_empty()

	var members: Array = view.get("members", [])
	var ai_count: int = int(view.get("settings", {}).get("ai_count", 0))
	var cap: int = int(view.get("settings", {}).get("capacity", 0))
	var occupied := ai_count
	for m in members:
		if m is Dictionary and not bool(m.get("spectator", false)):
			occupied += 1
	var seat_header := screen.get_node_or_null("%RoomSeatsTitle") as Label
	if seat_header != null:
		seat_header.text = "房间席位（%d / %d）" % [occupied, cap]
	var seat_mode := screen.get_node_or_null("%RoomModeText") as Label
	if seat_mode != null and screen.mode.selected >= 0 and screen.mode.selected < screen.modes.size():
		seat_mode.text = str(screen.modes[screen.mode.selected].get("name", ""))

	var data_btn := screen.get_node_or_null("%Data") as Button
	var sync_btn := screen.get_node_or_null("%Sync") as Button
	var ready_btn := screen.get_node_or_null("%Ready") as Button
	var start_btn := screen.get_node_or_null("%Start") as Button
	var begin_btn := screen.get_node_or_null("%BeginMatch") as Button
	var phase := str(view.get("phase", "lobby"))
	if ready_btn != null:
		ready_btn.visible = phase in ["lobby", "restoring"]
	if start_btn != null:
		start_btn.visible = screen._owner and phase == "lobby"
	if begin_btn != null:
		begin_btn.visible = screen._owner and phase == "selecting"
	if sync_btn != null:
		sync_btn.visible = (not screen._owner) or (not screen._data_sync.error.is_empty())
	if data_btn != null:
		data_btn.visible = phase == "lobby" and ((not screen.session._host) or screen._owner)

	var grid := screen.get_node_or_null("%SeatGrid") as GridContainer
	if grid != null and (not _in_room or sig != _last_room_sig):
		RoomCards.build_seat_grid(screen, grid, view, int(screen._selected_member))

	var check_list := screen.get_node_or_null("%CheckList") as VBoxContainer
	if check_list != null:
		var summary: Dictionary = RoomCards.refresh_checks(screen, check_list, view)
		var blocker_lbl := screen.get_node_or_null("%BlockerText") as Label
		var quick_btn := screen.get_node_or_null("%BlockerAction") as Button
		var blocker_card := screen.get_node_or_null("%BlockerCard") as Control
		last_quick_action = str(summary.get("quick_kind", ""))
		if blocker_lbl != null:
			blocker_lbl.text = str(summary.get("text", ""))
		if quick_btn != null:
			quick_btn.visible = not last_quick_action.is_empty()
			quick_btn.text = str(summary.get("quick_label", ""))
		if blocker_card != null:
			blocker_card.add_theme_stylebox_override("panel", Style.flat_box(
				Style.OK_BG if summary.get("ready", false) else Color(0.18, 0.13, 0.06, 0.86),
				Style.OK_BORDER if summary.get("ready", false) else Color(Style.GOLD, 0.56),
				1, 2, 14.0, 12.0
			))

	refresh_member_bar(screen, view)
	_in_room = true
	_last_room_sig = sig

func refresh_member_bar(screen, view: Dictionary) -> void:
	var bar := screen.get_node_or_null("%MemberActionBar") as Control
	if bar == null:
		return
	var target: Dictionary = {}
	for m in view.get("members", []):
		if m is Dictionary and int(m.get("id", -1)) == int(screen._selected_member):
			target = m
			break
	var is_other := not target.is_empty() and int(target.get("id", 0)) != int(screen.session.peer_id())
	bar.visible = screen._owner and is_other
	if not bar.visible:
		return
	var name_lbl := screen.get_node_or_null("%MemberBarName") as Label
	if name_lbl != null:
		var role := "观战" if bool(target.get("spectator", false)) else "参战玩家"
		var st := "已掉线" if not bool(target.get("connected", false)) else "在线"
		name_lbl.text = "已选：%s（%s · %s）" % [str(target.get("name", "")), role, st]
