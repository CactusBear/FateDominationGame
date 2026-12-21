extends MultiplayerPeerExtension

## 进程内回环连接端（D90.19-111）：不开网络，同一进程里的房主端与客机端经 LoopbackHub 互相收发。
## 只是一根「线」：不认识会话、规则、身份；时序按 ENet 的习惯：
##   房主端创建即「已连接」；客机端创建后处于「连接中」，第一次 poll 才变「已连接」，两端各自在自己的 poll 里收到 peer_connected。
##   任一端 close/断开，对端在它自己下一次 poll 里收到 peer_disconnected 且状态变「已断开」。
## 不得直接 new：由 LoopbackHub.create_host / create_client 创建（编号与路由归中转管）。
const MAX_PACKET_BYTES: int = 1 << 24

var _hub = null
var _id: int = 0
var _server: bool = false
var _status: int = MultiplayerPeer.CONNECTION_DISCONNECTED
var _target: int = 0
var _channel: int = 0
var _mode: int = MultiplayerPeer.TRANSFER_MODE_RELIABLE
var _refuse: bool = false
var _inbox: Array = []
var _events: Array = []
var _current_from: int = 0
var _current_channel: int = 0
var _current_mode: int = MultiplayerPeer.TRANSFER_MODE_RELIABLE

func setup(hub, id: int, is_server: bool) -> void:
	_hub = hub
	_id = id
	_server = is_server
	_status = MultiplayerPeer.CONNECTION_CONNECTED if is_server else MultiplayerPeer.CONNECTION_CONNECTING

## 中转调用：往本端投递一个包（已经确认收件端是本端）。
func deliver(from_id: int, channel: int, mode: int, bytes: PackedByteArray) -> void:
	_inbox.append({"from": from_id, "channel": channel, "mode": mode, "bytes": bytes})

## 中转调用：登记一个连接事件，在本端下一次 poll 里发出。kind: "connected" / "disconnected"。
func post_event(kind: String, other: int) -> void:
	_events.append([kind, other])

## 中转调用：对端已不存在，本端状态落为已断开（客机被房主踢出/房主关闭）。
func mark_disconnected() -> void:
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED

func _poll() -> void:
	if _hub == null:
		return
	if not _server and _status == MultiplayerPeer.CONNECTION_CONNECTING:
		if _hub.accept(self):
			_status = MultiplayerPeer.CONNECTION_CONNECTED
			peer_connected.emit(1)
		else:
			_status = MultiplayerPeer.CONNECTION_DISCONNECTED
		return
	var pending: Array = _events
	_events = []
	for item in pending:
		if item[0] == "connected":
			peer_connected.emit(int(item[1]))
		else:
			peer_disconnected.emit(int(item[1]))

func _put_packet_script(buffer: PackedByteArray) -> int:
	if _hub == null or _status != MultiplayerPeer.CONNECTION_CONNECTED:
		return ERR_UNCONFIGURED
	if buffer.size() > MAX_PACKET_BYTES:
		return ERR_OUT_OF_MEMORY
	return _hub.route(self, _target, _channel, _mode, buffer)

func _get_packet_script() -> PackedByteArray:
	if _inbox.is_empty():
		return PackedByteArray()
	var item: Dictionary = _inbox.pop_front()
	_current_from = int(item.from)
	_current_channel = int(item.channel)
	_current_mode = int(item.mode)
	return item.bytes

func _get_available_packet_count() -> int:
	return _inbox.size()

func _get_max_packet_size() -> int:
	return MAX_PACKET_BYTES

## 与 ENet 一致：取包前问的是「队首那个包」的发送方/通道/模式；队列空时才回落到上一个已取走的包。
func _get_packet_peer() -> int:
	return int(_inbox[0].from) if not _inbox.is_empty() else _current_from

func _get_packet_channel() -> int:
	return int(_inbox[0].channel) if not _inbox.is_empty() else _current_channel

func _get_packet_mode() -> int:
	return int(_inbox[0].mode) if not _inbox.is_empty() else _current_mode

func _set_transfer_channel(channel: int) -> void:
	_channel = channel

func _get_transfer_channel() -> int:
	return _channel

func _set_transfer_mode(mode: int) -> void:
	_mode = mode

func _get_transfer_mode() -> int:
	return _mode

func _set_target_peer(peer: int) -> void:
	_target = peer

func _is_server() -> bool:
	return _server

func _is_server_relay_supported() -> bool:
	return false

func _get_unique_id() -> int:
	return _id

func _set_refuse_new_connections(enable: bool) -> void:
	_refuse = enable

func _is_refusing_new_connections() -> bool:
	return _refuse

func _get_connection_status() -> int:
	return _status

func _disconnect_peer(peer: int, _force: bool) -> void:
	if _hub != null and _server:
		_hub.drop_client(peer)

func _close() -> void:
	var hub = _hub
	var was_connected: bool = _status != MultiplayerPeer.CONNECTION_DISCONNECTED
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED
	_inbox.clear()
	_events.clear()
	_hub = null
	if hub != null and was_connected:
		hub.release(self)
