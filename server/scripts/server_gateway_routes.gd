extends RefCounted

const Dissolution = preload("res://server/scripts/lobby_room_dissolution.gd")

static func service_existing_route_native(gw) -> bool:
	var captured:Array[Dictionary] = []
	for peer in gw.routes.keys():
		if not gw.routes.has(peer): return false
		var route:Dictionary = gw.routes[peer]
		if not route_is_current(gw, peer, route): return false
		captured.append({"peer":peer,"route":route.duplicate()})
	for item in captured:
		var peer:int = item.peer
		var route:Dictionary = item.route
		if not route_is_current(gw, peer, route): return false
		if not route.link.keep_alive(): return false
		if not route_is_current(gw, peer, route): return false
	return true


static func recovery_maintenance(gw, peer:int, native:MultiplayerPeer, identity:String, identity_required:bool) -> bool:
	if not is_same(gw.transport._peer, native): return false
	if not gw.transport.keep_alive(): return false
	if not service_existing_route_native(gw): return false
	if not is_same(gw.transport._peer, native) or not gw.accepting_rooms or gw._deferred_peer_detaches.has(peer) or not gw.transport._connected_peers.has(peer): return false
	if identity_required != (not gw.identity_registry.path.is_empty()): return false
	return not identity_required or (gw.authenticated_identities.get(peer, "") == identity and gw.identity_registry.can_access(identity))


static func public_room_request(source: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var kind = source.get("kind")
	if not kind is String: return {}
	var fields: Array = ["v", "kind", "seq", "args"]
	if kind == "join":
		fields = ["v", "kind", "seq", "args", "program"]
	if kind == "feedback_request":
		fields = ["kind", "id"]
	elif kind in ["catalog_part", "server_data_catalog_part"]:
		fields = ["kind", "request_id", "revision", "index", "total", "part"]
	elif kind == "blob_chunk":
		fields = ["kind", "key", "offset", "bytes"]
	elif kind == "provider_blob_error":
		fields = ["kind", "key"]
	for field in fields:
		if source.has(field): result[field] = source[field]
	result = result.duplicate(true)
	if fields.has("args"):
		if not source.get("args") is Dictionary: return {}
		var allowed_args: Array = []
		match kind:
			"match_finished_lobby", "broadcast_confirm_absent":
				result["args"] = source.args.duplicate(true)
				return result
			"join": allowed_args = ["name", "spectator", "password", "resume"]
			"identity_inherit": allowed_args = ["target_member", "successor_member", "revision"]
			"archive_list": pass
			"archive_inspect": allowed_args = ["id"]
			"archive_restore": allowed_args = ["id", "bindings", "revision"]
			"room_password": allowed_args = ["password"]
			"room_nickname": allowed_args = ["name"]
			"identity_ack": allowed_args = ["token"]
			"catalog": allowed_args = ["entries"]
			"data_ack": allowed_args = ["revision"]
			"preview_group": allowed_args = ["request_id", "view_seq", "cards", "hidden"]
			"match_command": allowed_args = ["view_seq", "command", "params"]
			"match_exit_start", "match_save_start", "match_discard_start", "match_exit_answer", "match_exit_cancel":
				result["args"] = source.args.duplicate(true)
				return result
			"match_owner_force_exit": pass
			"match_chat": allowed_args = ["text"]
			"guard_continue", "guard_skip", "guard_restart", "guard_lobby": allowed_args = ["view_seq"]
			"blob_request": allowed_args = ["key", "offset"]
			"ready": allowed_args = ["ready"]
			"settings": allowed_args = ["changes"]
			"choose_master": allowed_args = ["seat", "name"]
			"roll_dice": allowed_args = ["seat"]
			"transfer", "kick": allowed_args = ["target"]
			"server_data_prepare": allowed_args = ["catalog_revision", "selected"]
			"server_data_commit", "server_data_cancel": allowed_args = ["request_id"]
			"identity_candidates", "server_data_catalog", "begin_match", "start", "summon_ready", "room_dissolve": pass
			_: return {}
		result["args"] = {}
		for field in allowed_args:
			if source.args.has(field): result.args[field] = source.args[field]
	return result.duplicate(true)


static func attach(gw, peer: int, id: String, binding:Dictionary = {}) -> void:
	if not gw.identity_registry.path.is_empty() and not gw.identity_registry.can_access(gw.authenticated_identities.get(peer, "")):
		gw._fail(peer, "该密钥身份已被封禁或未获白名单授权")
		return
	if binding.is_empty(): binding = gw.manager.instance_binding(id)
	if binding.get("room") != id or not gw.manager.binding_matches(binding, true):
		gw._fail(peer, "房间实例已更换或缺少可信进程句柄验证")
		return
	var link = preload("res://scripts/net/transport/enet_transport.gd").new()
	var route:Dictionary = binding.duplicate(true)
	route.merge({"link":link, "route_id":Crypto.new().generate_random_bytes(16).hex_encode(), "attached":false, "deadline":Time.get_ticks_msec()+10000})
	link.message_received.connect(func(sender: int, message: Dictionary):
		gw._room_response(peer, route, sender, message))
	link.packet_rejected.connect(func(sender:int, _reason:String):
		gw._room_packet_rejected(peer, route, sender))
	link.peer_disconnected.connect(func(_id: int):
		gw._room_disconnected(peer, route))
	if link.connect_to("127.0.0.1", gw.manager.rooms[id].port) != OK:
		gw._fail(peer, "无法连接内部房间")
		close_route_link(link)
		return
	if not gw.manager.binding_matches(binding, true):
		close_route_link(link)
		gw._fail(peer, "连接期间房间实例已更换")
		return
	gw.routes[peer] = route
	recovery_route_sample(gw, peer, route, "route_created")


static func same_route(gw, peer:int, route:Dictionary) -> bool:
	if not gw.routes.has(peer) or not route.has("link"): return false
	var current:Dictionary = gw.routes[peer]
	return is_same(current.get("link"), route.link) and current.get("room") == route.get("room") and current.get("pid") == route.get("pid") and current.get("instance_id") == route.get("instance_id") and current.get("authority_host_mode") == route.get("authority_host_mode")


static func route_is_current(gw, peer:int, route:Dictionary) -> bool:
	return same_route(gw, peer, route) and gw.manager.binding_matches(route, true)


static func room_response(gw, peer:int, route:Dictionary, sender:int, message:Dictionary) -> void:
	if sender != 1 or not route_is_current(gw, peer, route): return
	if message.get("kind") == "room_dissolved":
		Dissolution.forward(gw, route)
		return
	var creator:Dictionary = gw._creators.get(route.room, {})
	if message.get("kind") == "room" and creator.get("peer") == peer and gw.manager.binding_matches(creator, true) and not message.get("state", {}).get("members", []).is_empty():
		gw._creators.erase(route.room)
	if gw._send_client(peer, message, gw._channel(str(message.get("kind", ""))), "room_response") != OK:
		gw._fail(peer, "权威房间回复发送失败；执行状态未确认，请先刷新状态", message, gw.last_send_failure)
	else:
		gw.match_exit_close.observe(gw, route, message)


static func room_disconnected(gw, peer:int, route:Dictionary) -> void:
	recovery_route_sample(gw, peer, route, "route_disconnect_callback")
	if not route_is_current(gw, peer, route): return
	queue_route_disconnect(gw, peer, route, true)


static func queue_route_disconnect(gw, peer:int, route:Dictionary, notify:bool = false) -> void:
	if not same_route(gw, peer, route): return
	for callback in gw._disconnected_routes:
		if callback.peer == peer and is_same(callback.route.link, route.link):
			callback.notify = callback.get("notify", false) or notify
			return
	gw._disconnected_routes.append({"peer":peer, "route":route.duplicate(), "notify":notify})


static func release_creator(gw, peer:int, binding:Dictionary) -> void:
	var id:String = binding.get("room", "")
	var creator:Dictionary = gw._creators.get(id, {})
	if creator.get("peer") == peer and creator.get("pid") == binding.get("pid") and creator.get("instance_id") == binding.get("instance_id") and creator.get("authority_host_mode") == binding.get("authority_host_mode"):
		gw._creators.erase(id)


static func detach_route(gw, peer:int, route:Dictionary) -> void:
	if not same_route(gw, peer, route): return
	recovery_route_sample(gw, peer, route, "route_detach")
	gw.routes.erase(peer)
	release_creator(gw, peer, route)
	close_route_link(route.link)


static func close_route_link(link) -> void:
	for route_signal in [link.message_received, link.packet_rejected, link.peer_disconnected]:
		for connection in route_signal.get_connections():
			route_signal.disconnect(connection.callable)
	link.close()


static func detach(gw, peer: int, stop_owned_room: bool = true) -> void:
	gw._identity_admin_flags.erase(peer)
	gw._admin_sequences.erase(peer)
	gw._identity_challenges.erase(peer)
	gw.authenticated_identities.erase(peer)
	var pending_binding:Dictionary = gw._pending.get(peer, {})
	gw._pending.erase(peer)
	var owned:Array[Dictionary] = []
	for id in gw._creators.keys():
		if gw._creators[id].get("peer") == peer:
			owned.append(gw._creators[id])
			gw._creators.erase(id)
	if gw.routes.has(peer): detach_route(gw, peer, gw.routes[peer])
	for binding in owned:
		if stop_owned_room and startup_failure_cleanup_allowed(gw, binding, pending_binding):
			gw.manager.stop_room(binding.room, binding.pid, binding.instance_id)


static func startup_failure_cleanup_allowed(gw, binding:Dictionary, pending_binding:Dictionary = {}) -> bool:
	if binding.is_empty() or pending_binding.is_empty() or binding.get("room") != pending_binding.get("room") or binding.get("pid") != pending_binding.get("pid") or binding.get("instance_id") != pending_binding.get("instance_id") or binding.get("authority_host_mode") != pending_binding.get("authority_host_mode"): return false
	if not gw.manager.rooms.has(binding.get("room", "")): return false
	var room:Dictionary = gw.manager.rooms[binding.room]
	if room.get("ready", false) or room.get("ever_ready", false): return false
	if not room.get("error", "") is String or room.error.is_empty(): return false
	if gw.manager.process_state_for_binding(binding) != 0: return false
	return not gw.manager.binding_matches(binding, true)


static func record_send_failure(gw, peer:int, channel:int, stage:String, result:Error, message:Dictionary = {}) -> void:
	gw.last_send_failure = diagnostic_context(gw, peer, message)
	gw.last_send_failure.merge({"channel":channel, "stage":stage, "error_code":int(result), "queued":false, "code":"send_failed"})
	gw.send_failed.emit(gw.last_send_failure.duplicate(true))


static func diagnostic_context(gw, peer:int, message:Dictionary = {}, binding:Dictionary = {}) -> Dictionary:
	if binding.is_empty(): binding = gw.routes.get(peer, gw._pending.get(peer, {}))
	var room:Variant = binding.get("room", "")
	var instance:Variant = binding.get("instance_id", "")
	var sequence:Variant = message.get("request_seq", message.get("seq", -1))
	return {"connection":peer,
		"room":room if gw.manager.valid_instance_id(room) else "",
		"pid":binding.get("pid", -1) if binding.get("pid", -1) is int else -1,
		"instance_id":instance if gw.manager.valid_instance_id(instance) else "",
		"request_seq":sequence if sequence is int and sequence >= 0 else -1}


static func record_packet_rejection(gw, peer:int, rejection:Dictionary, stage:String, binding:Dictionary = {}) -> void:
	var diagnostic:Dictionary = diagnostic_context(gw, peer, {}, binding)
	diagnostic.merge({"stage":stage, "channel":rejection.get("channel", -1), "code":rejection.get("code", "packet_rejected"), "error_code":int(ERR_INVALID_DATA), "queued":false})
	gw._log_transport_diagnostic(diagnostic)
	gw._send_client(peer, {"kind":"error", "reason":"网络消息被拒绝；请刷新状态，不要自动重复提交操作", "request_seq":-1, "diagnostic":diagnostic}, 0, "error_receipt")


static func recovery_route_sample(gw, peer:int, route:Dictionary, stage:String) -> void:
	if not route.link._recovery_probe.enabled(): return
	var context:Dictionary = {"external_peer":peer, "internal_peer":route.link.peer_id(),
		"room":route.get("room", ""), "instance_id":route.get("instance_id", ""),
		"worker_pid":route.get("pid", -1), "attached":route.get("attached", false)}
	route.link._recovery_probe.sample(route.link, stage, 1, context)


static func build_public_room_list(manager) -> Array:
	var ownership = preload("res://server/scripts/server_room_process_ownership.gd")
	var visible:Array = []
	for room in manager.rooms.values():
		if Dissolution.recorded(room.directory): continue
		var summary:Dictionary = ownership.read_room_summary(manager, room)
		visible.append({
			"id": room.id,
			"code": manager.room_code(room.id),
			"name": room.name,
			"ready": manager.is_ready(room.id),
			"failed": not room.error.is_empty(),
			"owner_name": summary.owner_name,
			"player_count": summary.player_count,
			"capacity": summary.capacity,
			"spectator_count": summary.spectator_count,
			"password_required": summary.password_required,
			"phase": summary.phase,
		})
	return visible
