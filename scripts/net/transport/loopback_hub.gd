extends RefCounted

## 进程内回环中转（D90.19-111）：一个房主端 + 多个客机端，只管编号与包路由，不认识会话/规则。
## 与 ENet 服务端模型一致：房主编号恒为 1，客机编号从 2 起、不重用；客机在自己第一次 poll 时才被接入。
## 端点只被中转弱引用：端点都释放后中转随之释放，不会互相拉住不放。
const Peer = preload("res://scripts/net/transport/loopback_peer.gd")

var _host_ref: WeakRef = null
var _clients: Dictionary = {}
var _serial: int = 1
var refuse_clients: bool = false

## 创建房主端（只能一个；已有仍然存活的房主端时返回 null）。
func create_host():
	if _host_ref != null and _host_ref.get_ref() != null:
		return null
	var peer = Peer.new()
	peer.setup(self, 1, true)
	_host_ref = weakref(peer)
	return peer

## 创建客机端：编号立刻确定（会话要求客机编号 > 1），连接在它自己 poll 时才建立。
func create_client():
	_serial += 1
	var peer = Peer.new()
	peer.setup(self, _serial, false)
	_clients[_serial] = weakref(peer)
	return peer

func host_peer():
	return _host_ref.get_ref() if _host_ref != null else null

func client_ids() -> Array:
	var ids: Array = []
	for id in _clients.keys():
		var peer = _clients[id].get_ref()
		if peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			ids.append(int(id))
	ids.sort()
	return ids

## 端点第一次 poll 时请求接入：房主存在、没拒绝新连接、中转没禁止，才成功；成功则通知房主端有新连接。
func accept(client) -> bool:
	var host = host_peer()
	if host == null or host.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return false
	if refuse_clients or host.is_refusing_new_connections():
		return false
	host.post_event("connected", client.get_unique_id())
	return true

## 路由一个包。target：0＝对端全部（客机发给房主；房主发给全部客机）、>0＝指定、<0＝除该编号外全部（仅房主）。
func route(from, target: int, channel: int, mode: int, bytes: PackedByteArray) -> int:
	var from_id: int = from.get_unique_id()
	var receivers: Array = []
	if from_id == 1:
		var ids: Array = client_ids()
		if target == 0:
			receivers = ids
		elif target > 0:
			if not ids.has(target):
				return ERR_UNAVAILABLE
			receivers = [target]
		else:
			for id in ids:
				if id != -target:
					receivers.append(id)
		for id in receivers:
			var client = _clients[id].get_ref()
			if client != null:
				client.deliver(1, channel, mode, bytes)
		return OK
	if target != 0 and target != 1:
		return ERR_UNAVAILABLE
	var host = host_peer()
	if host == null or host.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return ERR_UNAVAILABLE
	host.deliver(from_id, channel, mode, bytes)
	return OK

## 房主踢掉一个客机：客机落为已断开，两端各在自己下一次 poll 里收到断开事件。
func drop_client(id: int) -> void:
	if not _clients.has(id):
		return
	var client = _clients[id].get_ref()
	_clients.erase(id)
	var host = host_peer()
	if client != null:
		client.mark_disconnected()
		client.post_event("disconnected", 1)
	if host != null:
		host.post_event("disconnected", id)

## 端点关闭：客机关闭＝房主收到断开；房主关闭＝所有客机落为已断开。
func release(peer) -> void:
	var id: int = peer.get_unique_id()
	if id == 1:
		for client_id in _clients.keys():
			var client = _clients[client_id].get_ref()
			if client != null:
				client.mark_disconnected()
				client.post_event("disconnected", 1)
		_clients.clear()
		_host_ref = null
		return
	if not _clients.has(id):
		return
	_clients.erase(id)
	var host = host_peer()
	if host != null:
		host.post_event("disconnected", id)
