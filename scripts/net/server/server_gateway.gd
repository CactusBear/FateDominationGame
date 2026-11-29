class_name ServerGateway
extends RefCounted

const Routes = preload("res://scripts/net/server/server_gateway_routes.gd")
const IdentityOps = preload("res://scripts/net/server/server_gateway_identity.gd")

var transport = preload("res://scripts/net/transport/enet_transport.gd").new()
var manager = preload("res://scripts/net/server/server_room_manager.gd").new()
var routes: Dictionary = {}
var error: String = ""
## 本地诊断只含固定阶段和错误码，绝不包含消息载荷。
signal send_failed(diagnostic: Dictionary)
var last_send_failure: Dictionary = {}
var max_clients: int = 96
var accepting_rooms:bool = true
var data_root: String = ""
var server_name:String = ""
var motd:String = ""
var identity_registry = preload("res://scripts/net/identity/player_registry.gd").new()
var authenticated_identities:Dictionary = {}
var _identity_challenges:Dictionary = {}
## 仅房主直连适配器设置；dedicated 保持 null。
var lan_identity:RefCounted
var identity_timeout_seconds:float = 30.0
var identity_attempts_per_second:int = 16
var identity_profile_max_bytes:int = 16384
var _identity_window_msec:int = 0
var _identity_attempts:int = 0
var match_exit_close = preload("res://scripts/net/server/server_match_exit_close.gd").new()
var admin_console
var _admin_sequences:Dictionary = {}
var _identity_admin_flags:Dictionary = {}
var _pending: Dictionary = {}
var _creators: Dictionary = {}
var _disconnected_routes: Array[Dictionary] = []
var lan_restore_loss_handler:Callable
var _deferred_peer_detaches: Array[int] = []
var _close_requested:bool = false

func _init() -> void:
	transport.message_received.connect(_receive)
	transport.peer_disconnected.connect(_queue_peer_detach)
	transport.packet_rejected.connect(_client_packet_rejected)
	send_failed.connect(_log_transport_diagnostic)

func listen(port: int, address: String, root: String) -> Error:
	# 旧实例或保存监督未结束时，不能替换仍需泵送的传输、绕过管理关停。
	var closed:Dictionary = close()
	if not closed.get("ok",false):
		error = "房间仍需安全关闭监督，不能重新监听"
		return ERR_BUSY
	if not DirAccess.dir_exists_absolute(root):
		error = "服务端本机数据目录不存在"
		return ERR_INVALID_PARAMETER
	data_root = root
	var result:Error = transport.listen(port, address, max_clients)
	if result == OK:
		# 只有显式调用且真实监听成功，才开始新的入房生命周期。
		error = ""
		_close_requested = false
		accepting_rooms = true
	return result

func poll() -> void:
	transport.poll()
	var peer_detaches:Array[int] = _deferred_peer_detaches.duplicate()
	_deferred_peer_detaches.clear()
	for peer in peer_detaches:
		_detach(peer)
	for peer in authenticated_identities.keys():
		var id:String = authenticated_identities[peer]
		var admin:bool = identity_registry.users.get(id,{}).get("admin",false) and identity_registry.can_access(id)
		if _identity_admin_flags.get(peer) != admin:
			if _send_client(peer,{"kind":"server_identity_permissions","admin":admin},0,"identity_permissions") == OK:
				_identity_admin_flags[peer] = admin
			else:
				_identity_admin_flags.erase(peer)
		if (routes.has(peer) or _pending.has(peer)) and not identity_registry.can_access(id): kick_connection(peer)
	for peer in _identity_challenges.keys():
		if Time.get_ticks_msec() > _identity_challenges[peer].deadline:
			_identity_challenges.erase(peer)
			_fail(peer,"身份认证超时")
	manager.poll()
	match_exit_close.poll(self)
	for peer in _pending.keys():
		var binding:Dictionary = _pending[peer]
		if not manager.binding_matches(binding) or not manager.rooms[binding.room].error.is_empty():
			_fail(peer, "所选房间实例已停止或更换，请重新连接")
			_pending.erase(peer)
			_release_creator(peer,binding)
		elif manager.rooms[binding.room].ready and not manager.process_identity_verified(binding):
			_fail(peer,"房间缺少可信 OS 进程句柄验证，拒绝连接")
			_pending.erase(peer)
			_release_creator(peer,binding)
		elif manager.binding_matches(binding,true):
			_attach(peer, binding.room, binding)
			_pending.erase(peer)
			if not routes.has(peer): _release_creator(peer,binding)
	for peer in routes.keys():
		if not routes.has(peer):
			continue
		var route: Dictionary = routes[peer]
		if match_exit_close.holds(route):
			route.link.poll()
			continue
		if not _route_is_current(peer,route):
			if route.get("exit_close_notice", {}).get("released", false):
				_detach_route(peer,route)
				continue
			_report_route_loss(peer, route, "所选房间已经停止或实例校验失败")
			_detach_route(peer,route)
			continue
		_recovery_route_sample(peer,route,"route_poll")
		route.link.poll()
		# poll 可能同步触发旧回调或清理；后续不得再操作失效路由。
		if not _route_is_current(peer,route): continue
		if not route.attached and route.link.is_connected_to_host():
			var notice:Dictionary = {"kind": "server_attached", "route_id":route.route_id, "room": route.room, "code": manager.room_code(route.room), "peer_id": route.link.peer_id()}
			if manager.authority_host_mode == "lan": notice["instance_id"] = route.instance_id
			if _send_client(peer, notice, 0, "attach_notice") == OK:
				route.attached = true
			else:
				_fail(peer, "房间绑定通知发送失败，请重新连接")
				_queue_route_disconnect(peer,route)
		elif not route.attached and Time.get_ticks_msec() > route.deadline:
			_fail(peer, "内部房间连接超时")
			_detach_route(peer,route)
	var disconnected:Array[Dictionary] = _disconnected_routes.duplicate()
	_disconnected_routes.clear()
	for callback in disconnected:
		if not _same_route(callback.peer,callback.route): continue
		if match_exit_close.holds(callback.route): continue
		if callback.get("notify",false) and not callback.route.get("exit_close_notice",{}).get("released",false):
			_report_route_loss(callback.peer,callback.route,"房间连接已断开")
		_detach_route(callback.peer,callback.route)

func _report_route_loss(peer:int, route:Dictionary, reason:String) -> void:
	if lan_restore_loss_handler.is_valid() and lan_restore_loss_handler.call(peer, route): return
	if not route.attached:
		_fail(peer, reason)
		return
	var diagnostic := _diagnostic_context(peer, {}, route)
	diagnostic.merge({"code":"room_route_lost", "route_id":route.route_id})
	_fail(peer, reason, {}, diagnostic)

func _receive(peer: int, message: Dictionary) -> void:
	var kind = message.get("kind")
	if kind in ["server_identity_begin","server_identity_proof"]:
		_receive_identity(peer,message)
		return
	if not identity_registry.path.is_empty() and kind != "server_list" and not authenticated_identities.has(peer):
		_fail(peer,"请先完成密钥身份认证")
		return
	if not identity_registry.path.is_empty() and kind != "server_list" and not identity_registry.can_access(authenticated_identities.get(peer,"")):
		_fail(peer,"该密钥身份已被封禁或未获白名单授权")
		return
	if not kind is String:
		_fail(peer, "服务端请求格式无效")
		return
	if kind == "server_admin_command":
		_receive_admin_command(peer,message)
		return
	if kind not in ["server_list", "server_create", "server_join"]:
		# 仅协议信封允许的字段可转发；可信上下文只能在下方由网关添加。
		message = _public_room_request(message)
		if message.is_empty():
			_fail(peer, "房间请求字段无效")
			return
		if kind in ["identity_candidates","identity_inherit"] and lan_identity == null:
			message["gateway_inheritance"] = _room_inheritance_context(peer)
			if message.gateway_inheritance.is_empty():
				_fail(peer,"身份继承要求已认证房间连接")
				return
		if kind in ["archive_list","archive_inspect","archive_restore"]:
			message["gateway_archive"] = _room_inheritance_context(peer) if lan_identity == null else {}
			if message.gateway_archive.is_empty():
				_fail(peer,"服务端选档要求当前已认证房间连接")
				return
		if routes.has(peer) and routes[peer].attached and _route_is_current(peer,routes[peer]):
			if kind == "join":
				message = _room_join_message(peer,message)
				if message.is_empty(): return
			var channel:int = _channel(kind)
			var result:Error = routes[peer].link.send(1, message, channel)
			if result != OK:
				_record_send_failure(peer, channel, "room_request", result, message)
				_fail(peer, "请求未能完整入队到权威房间；执行状态未确认，请先刷新状态", message, last_send_failure)
		else:
			_fail(peer, "尚未加入服务器房间")
		return
	if message.get("v") != 1 or not message.get("args") is Dictionary:
		_fail(peer, "服务端管理请求格式无效")
		return
	var args: Dictionary = message.args
	if kind == "server_list":
		var visible: Array = []
		for room in manager.rooms.values():
			visible.append({"id": room.id, "code": manager.room_code(room.id), "name": room.name, "ready": manager.is_ready(room.id), "failed": not room.error.is_empty()})
		if _send_client(peer, {"kind": "server_rooms", "rooms": visible, "server_name":server_name, "motd":motd}, 0, "room_list") != OK:
			_fail(peer, "房间列表发送失败")
		return
	if routes.has(peer) or _pending.has(peer):
		_fail(peer, "连接已经绑定房间")
		return
	if kind == "server_create":
		if not accepting_rooms:
			_fail(peer,"服务端正在关闭，不再创建房间")
			return
		if not args.get("name") is String or args.name.length() > 64 or not args.get("settings") is Dictionary:
			_fail(peer, "房间创建参数无效")
			return
		# 内部策略由网关覆盖，不能接受创建者自报的认证开关。
		var settings:Dictionary = args.settings.duplicate(true)
		settings["_gateway_identity_required"] = not identity_registry.path.is_empty()
		var id: String = manager.create_room(args.name, settings, data_root)
		if id.is_empty():
			# 本机管理员日志保留失败原因；公开响应仍不泄漏路径或内部策略。
			print("SERVER_ROOM_CREATE_FAILED ", JSON.stringify({"error":manager.error}))
			_fail(peer, "服务端房间操作失败，请联系管理员检查房间状态", message)
		else:
			var binding:Dictionary = manager.instance_binding(id)
			var creator:Dictionary = binding.duplicate(true)
			creator["peer"] = peer
			_creators[id] = creator
			_pending[peer] = binding
	elif kind == "server_join":
		if not args.get("room") is String or args.room.strip_edges().is_empty():
			_fail(peer, "请输入房间码")
			return
		args = args.duplicate(true)
		args.room = manager.resolve_room(args.room.strip_edges())
		if not accepting_rooms:
			_fail(peer,"服务端正在关闭，不再接受加入")
			return
		manager.poll()
		if not args.get("room") is String or not manager.rooms.has(args.room):
			_fail(peer, "所选房间不存在或尚未就绪")
			return
		if _creators.has(args.room) and not manager.binding_matches(_creators[args.room]):
			_creators.erase(args.room)
		if _creators.has(args.room):
			_fail(peer, "房间创建者尚未完成连接")
			return
		var binding:Dictionary = manager.instance_binding(args.room)
		if binding.is_empty():
			_fail(peer,"房间实例绑定无效")
			return
		if not manager.binding_matches(binding,true):
			if (args.has("resume") and args.resume == null) or not _valid_room_resume(args.room, args.get("resume"),peer):
				_fail(peer, "未就绪房间只能由原成员凭据恢复")
				return
			# 生命周期 poll 负责确认退出并登记 pid=-1，不能靠裸 PID 存活决定恢复。
			var native:MultiplayerPeer = transport._peer
			var identity:String = authenticated_identities.get(peer,"")
			var identity_required:bool = not identity_registry.path.is_empty()
			var maintenance:Callable = _recovery_maintenance.bind(peer,native,identity,identity_required)
			if binding.pid <= 0 and not manager.recover_room(args.room,binding.pid,binding.instance_id,maintenance):
				_fail(peer, "服务端房间操作失败，请联系管理员检查房间状态", message)
				return
			# A disconnect callback only queues detach; reject before restoring old authorization.
			if not maintenance.call(): return
			_pending[peer] = manager.instance_binding(args.room)
		else:
			_attach(peer, args.room,binding)
	else:
		_fail(peer, "未知服务端请求")

func _service_existing_route_native() -> bool:
	return Routes.service_existing_route_native(self)

func _recovery_maintenance(peer:int, native:MultiplayerPeer, identity:String, identity_required:bool) -> bool:
	return Routes.recovery_maintenance(self, peer, native, identity, identity_required)

static func _public_room_request(source: Dictionary) -> Dictionary:
	return Routes.public_room_request(source)

func _room_inheritance_context(peer:int) -> Dictionary:
	return IdentityOps.room_inheritance_context(self, peer)

func _valid_room_resume(id:String,ticket:Variant,peer:int = 0) -> bool:
	return IdentityOps.valid_room_resume(self, id, ticket, peer)

func _attach(peer: int, id: String, binding:Dictionary = {}) -> void:
	Routes.attach(self, peer, id, binding)

func _same_route(peer:int,route:Dictionary) -> bool:
	return Routes.same_route(self, peer, route)

func _route_is_current(peer:int,route:Dictionary) -> bool:
	return Routes.route_is_current(self, peer, route)

func _room_response(peer:int,route:Dictionary,sender:int,message:Dictionary) -> void:
	Routes.room_response(self, peer, route, sender, message)

func _room_disconnected(peer:int,route:Dictionary) -> void:
	Routes.room_disconnected(self, peer, route)

func _queue_route_disconnect(peer:int,route:Dictionary,notify:bool = false) -> void:
	Routes.queue_route_disconnect(self, peer, route, notify)

func _queue_peer_detach(peer:int) -> void:
	transport._recovery_probe.sample(transport,"external_disconnect",peer)
	if not _deferred_peer_detaches.has(peer):
		_deferred_peer_detaches.append(peer)

func _release_creator(peer:int,binding:Dictionary) -> void:
	Routes.release_creator(self, peer, binding)

func _detach_route(peer:int,route:Dictionary) -> void:
	Routes.detach_route(self, peer, route)

func _close_route_link(link) -> void:
	Routes.close_route_link(link)

func _detach(peer: int, stop_owned_room: bool = true) -> void:
	Routes.detach(self, peer, stop_owned_room)

func _startup_failure_cleanup_allowed(binding:Dictionary,pending_binding:Dictionary = {}) -> bool:
	return Routes.startup_failure_cleanup_allowed(self, binding, pending_binding)

## OK 仅证明本机发送入队；不证明客机收到或业务执行完成。
func _send_client(peer:int, message:Dictionary, channel:int = 0, stage:String = "client_response") -> Error:
	var result:Error = transport.send(peer, message, channel)
	if result != OK: _record_send_failure(peer, channel, stage, result, message)
	return result

func _record_send_failure(peer:int, channel:int, stage:String, result:Error, message:Dictionary = {}) -> void:
	Routes.record_send_failure(self, peer, channel, stage, result, message)

func _diagnostic_context(peer:int, message:Dictionary = {}, binding:Dictionary = {}) -> Dictionary:
	return Routes.diagnostic_context(self, peer, message, binding)

func _log_transport_diagnostic(diagnostic:Dictionary) -> void:
	print("NET_DIAGNOSTIC ", JSON.stringify(diagnostic))

func _client_packet_rejected(peer:int, _reason:String) -> void:
	_record_packet_rejection(peer, transport.last_packet_rejection, "client_packet")

func _room_packet_rejected(peer:int, route:Dictionary, sender:int) -> void:
	if sender != 1 or not _route_is_current(peer, route): return
	_record_packet_rejection(peer, route.link.last_packet_rejection, "room_packet", route)

func _record_packet_rejection(peer:int, rejection:Dictionary, stage:String, binding:Dictionary = {}) -> void:
	Routes.record_packet_rejection(self, peer, rejection, stage, binding)

func _fail(peer: int, reason: String, request:Dictionary = {}, diagnostic:Dictionary = {}) -> void:
	# 错误回执失败不可递归产生新的错误回执。
	var context:Dictionary = _diagnostic_context(peer,request) if diagnostic.is_empty() else diagnostic.duplicate(true)
	_send_client(peer, {"kind": "error", "reason": reason,"request_seq":context.request_seq,"diagnostic":context}, 0, "error_receipt")

func kick_connection(peer:int) -> Dictionary:
	if not transport._connected_peers.has(peer): return {"ok":false,"error":"连接不存在"}
	var notice_result:Error = _send_client(peer,{"kind":"server_notice","text":"管理员已断开你的服务端连接"},0,"kick_notice")
	_detach(peer,false)
	transport.disconnect_peer(peer)
	return {"ok":true,"result":{"connection":peer,"disconnect_requested":true,"notice_queued":notice_result == OK,"notice_error_code":int(notice_result)}}

func broadcast_notice(text:String) -> Dictionary:
	var message:Dictionary = {"kind":"server_notice","text":text}
	if text.strip_edges().is_empty() or var_to_bytes(message).size() > transport.max_packet_bytes:
		return {"ok":false,"error":"通知为空或超过消息预算"}
	var queued:int = 0
	var failed:int = 0
	for peer in transport._connected_peers:
		if _send_client(peer,message,0,"broadcast_notice") == OK: queued += 1
		else: failed += 1
	return {"ok":failed == 0,"result":{"queued":queued,"failed":failed}}

func _channel(kind: String) -> int:
	return 2 if kind in ["room_files", "room_files_part", "blob_request", "blob_chunk", "blob_error", "provider_blob_request", "provider_blob_error", "server_data_catalog", "server_data_catalog_part", "server_data_status"] else 0

func close() -> Dictionary:
	accepting_rooms = false
	_close_requested = true
	admin_console = null
	_identity_admin_flags.clear()
	_admin_sequences.clear()
	_identity_challenges.clear()
	_identity_window_msec = 0
	_identity_attempts = 0
	authenticated_identities.clear()
	for peer in routes.keys():
		_detach(peer,false)
	_pending.clear()
	_creators.clear()
	_disconnected_routes.clear()
	_deferred_peer_detaches.clear()
	var active:bool = false
	for id in manager.rooms:
		var binding:Dictionary = manager.instance_binding(id)
		var state:int = manager.process_state_for_binding(binding)
		# 已保存、确认退出并 release 后句柄已撤销；只能由当前实例的关闭历史证明完成。
		# 无句柄/裸 pid=-1 本身仍是 UNKNOWN，不能据此放宽关闭安全门。
		var recorded = manager.rooms[id].get("closed_process_binding")
		var confirmed_closed:bool = false
		if recorded is Dictionary and recorded.get("request_id") is String and manager.has_method("closed_binding_for_request"):
			var closed_binding:Dictionary = manager.closed_binding_for_request(id,recorded.request_id)
			confirmed_closed = not closed_binding.is_empty() and closed_binding.get("room") == id and closed_binding.get("instance_id") == binding.get("instance_id") and closed_binding.get("authority_host_mode") == binding.get("authority_host_mode")
		if manager.rooms[id].get("close_supervision",false) or (state != 0 and not confirmed_closed):
			active = true
	if active:
		# 不能绕过 manager 持有的 close request；保留 transport 供 console/shutdown poll。
		return {"ok":false,"error":"房间仍需安全关闭监督","result":{"status":"pending","pumpable":true}}
	transport.close()
	manager.close()
	return {"ok":true,"result":{"status":"closed","pumpable":false}}

func _receive_identity(peer:int,message:Dictionary) -> void:
	IdentityOps.receive_identity(self, peer, message)

func _room_join_message(peer:int,message:Dictionary) -> Dictionary:
	return IdentityOps.room_join_message(self, peer, message)

func console_legacy_migration(room_id:String, pid:int, instance_id:String, legacy_approved:bool, selected:Dictionary) -> Dictionary:
	return IdentityOps.console_legacy_migration(self, room_id, pid, instance_id, legacy_approved, selected)

func _receive_admin_command(peer:int,message:Dictionary) -> void:
	IdentityOps.receive_admin_command(self, peer, message)

func _recovery_route_sample(peer:int,route:Dictionary,stage:String) -> void:
	Routes.recovery_route_sample(self, peer, route, stage)
