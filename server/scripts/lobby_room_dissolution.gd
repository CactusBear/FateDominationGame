extends RefCounted

const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const Files = preload("res://server/scripts/server_console_channel.gd")

static func recorded(directory: String) -> bool:
	return FileAccess.file_exists(directory.path_join("lobby-dissolved.json"))

static func poll_worker(worker, now: int) -> void:
	if worker.session.room.phase != "dissolved" or worker._authority_host_mode != "dedicated": return
	# 继续泵送可靠通道，让网关转发权威通知后再正常退出。
	if worker._dissolution_deadline == 0: worker._dissolution_deadline = now + 2000
	elif now >= worker._dissolution_deadline: worker._shutdown_after_control()

static func request(session, actor: int, sequence: int) -> void:
	if session.room.phase != "lobby" or session.room.owner != actor or session.match_authority.started:
		session._fail(actor, "只有大厅房主可以解散房间", sequence)
		return
	var directory: String = session.recovery_state_path.get_base_dir()
	var marker := directory.path_join("lobby-dissolved.json")
	if directory.is_empty() or not Paths.checked(directory, marker, true) or not Paths.checked(directory, marker + ".tmp", true) or Files.write_json(marker, {"dissolved":true}) != OK:
		session._fail(actor, "无法记录房间解散，请重试", sequence)
		return
	session.room.phase = "dissolved"
	for member in session._peers:
		session._send(member, {"kind":"room_dissolved"})

static func forward(gateway, source: Dictionary) -> void:
	var room: Dictionary = gateway.manager.rooms[source.room]
	if not recorded(room.directory): return
	for peer in gateway.routes.keys():
		var route: Dictionary = gateway.routes[peer]
		if route.get("attached") != true or route.instance_id != source.instance_id or route.get("dissolution_delivered", false): continue
		var notice := {"kind":"room_dissolved", "room":route.room, "route_id":route.route_id, "instance_id":route.instance_id}
		if gateway._send_client(peer, notice, 0, "room_dissolved") == OK:
			route["dissolution_delivered"] = true

static func accept(session, message: Dictionary) -> void:
	if session.view.get("phase") != "lobby": return
	var generation: int = session._request_generation
	if session.authority_host != null:
		var gateway = session.authority_host.gateway
		var peers: Array = gateway.routes.keys()
		var tree := Engine.get_main_loop() as SceneTree
		var deadline := Time.get_ticks_msec() + 1800
		# 客机收到通知会断开，房主在此之前维持外部路由。
		while generation == session._request_generation and Time.get_ticks_msec() < deadline and peers.any(func(peer): return gateway.routes.has(peer)):
			await tree.process_frame
	elif not session._server_request.is_empty():
		if session._server_peer_id <= 1 or message.get("route_id") != session._server_route_id or message.get("room") != session.server_room_id: return
	elif not session.identity_authenticated or message.get("room") != session._lan_identity_context.get("room") or message.get("instance_id") != session._lan_identity_context.get("instance"):
		return
	session._finish_lobby_departure.call_deferred(generation)
