extends VBoxContainer

const Discovery = preload("res://scripts/net/session/lan_room_discovery.gd")
var discovery = Discovery.new()
var _hosting := ""
var _title := ""
var _bind := ""
var _visible_last := false
var _retained := false
var _selected: Dictionary = {}
@onready var _refresh: Button = $Rooms/Box/Header/Refresh
@onready var _summary: Label = $Rooms/Box/Header/Summary
@onready var _rows: VBoxContainer = $Rooms/Box/Rows

func _ready() -> void:
	_refresh.pressed.connect(_scan)

func host_room(settings: Dictionary) -> Error:
	_bind = %Settings/BindAddress.text
	_title = %QuickRoomName.text.strip_edges().strip_escapes().left(128)
	if _title.is_empty(): _title = "圣杯战争"
	var port := int(%LanPortInput.value)
	# 仅局域网快速开房允许回退，手动加入和专用服务器始终使用填写的端口。
	var probe := PacketPeerUDP.new()
	if probe.bind(port, _bind) != OK and probe.bind(0, _bind) == OK:
		port = probe.get_local_port()
	probe.close()
	var result: Error = owner.session.host_authority(port, _title, settings, _bind)
	if result == OK: %LanPortInput.value = port
	return result

func _process(_delta: float) -> void:
	var session = owner.session
	var host = session.authority_host
	var room_id: String = ""
	if host != null and session.authority_host_mode == "lan" and session.view.get("phase") == "lobby" and host.gateway.manager.is_ready(host.room_id):
		room_id = host.room_id
	if room_id != _hosting:
		discovery.close()
		_hosting = room_id
		_visible_last = false
		if not room_id.is_empty():
			if discovery.advertise(room_id, _title, host.gateway.transport.bound_port, _bind) != OK:
				owner.status.text = "无法发布局域网房间，请使用 IP 和端口加入"
	var shown := is_visible_in_tree()
	var retained: bool = not session.view.is_empty()
	if shown and (not _visible_last or retained != _retained): _scan()
	_retained = retained
	_visible_last = shown
	var scanning: bool = discovery.scanning
	discovery.poll()
	if scanning and not discovery.scanning: _render()

func _scan() -> void:
	for row in _rows.get_children(): row.queue_free()
	_refresh.disabled = discovery.refresh() == OK
	_summary.text = "正在搜索局域网房间…" if _refresh.disabled else "搜索失败，请手动输入地址"

func _render() -> void:
	_refresh.disabled = false
	_summary.text = "局域网房间  ·  %d" % discovery.rooms.size() if not discovery.rooms.is_empty() else "未发现房间，请刷新或手动输入地址"
	for room in discovery.rooms:
		var btn := Button.new()
		btn.text = "%s     %s:%d" % [room.name, room.address, room.port]
		btn.tooltip_text = btn.text
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.clip_text = true
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.disabled = not owner.session.view.is_empty()
		btn.text = ("当前房间   " if room.id == _current_id() else ("" if btn.disabled else "加入   ")) + btn.text
		btn.pressed.connect(_join.bind(room))
		_rows.add_child(btn)

func _join(room: Dictionary) -> void:
	if not owner.session.view.is_empty() or owner.session.authority_host != null: return
	_selected = room.duplicate()
	%LanAddressInput.text = room.address
	%LanPortInput.value = room.port
	%LanJoinButton.pressed.emit()

func _current_id() -> String:
	var host = owner.session.authority_host
	return host.room_id if host != null else owner.session._lan_identity_context.get("room", "")

func current_title() -> String:
	if owner.session.authority_host != null: return _title
	return _selected.name if _selected.get("id") == _current_id() else "局域网房间"

func _exit_tree() -> void:
	discovery.close()
