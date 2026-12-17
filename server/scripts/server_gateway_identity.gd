extends RefCounted


static func room_inheritance_context(gw, peer:int) -> Dictionary:
	if gw.identity_registry.path.is_empty() or not gw.routes.has(peer) or not gw.routes[peer].attached or not gw._route_is_current(peer, gw.routes[peer]):
		return {}
	var actor_key:String = gw.authenticated_identities.get(peer, "")
	if not gw.identity_registry.can_access(actor_key):
		return {}
	var profiles:Dictionary = {}
	for connection in gw.routes:
		if gw.routes[connection].room != gw.routes[peer].room or not gw.routes[connection].attached or not gw._route_is_current(connection, gw.routes[connection]):
			continue
		var key:String = gw.authenticated_identities.get(connection, "")
		if not gw.identity_registry.can_access(key):
			continue
		var record:Dictionary = gw.identity_registry.users[key]
		profiles[key] = {"username":record.username, "nickname":record.nickname}
	return {"actor_key":actor_key, "profiles":profiles}


static func valid_room_resume(gw, id:String, ticket:Variant, peer:int = 0) -> bool:
	if not gw.manager.rooms.has(id): return false
	if ticket != null:
		if not ticket is Dictionary or not ticket.get("member") is int or ticket.member <= 0 or not ticket.get("token") is String or ticket.token.length() != 64: return false
		for character in ticket.token:
			if character not in "0123456789abcdef": return false
	var path:String = str(gw.manager.rooms[id].directory).path_join("recovery.json")
	if not FileAccess.file_exists(path): return false
	var state = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not state is Dictionary or not state.get("resume_hashes") is Dictionary or not state.get("resume_previous", {}) is Dictionary: return false
	if not preload("res://scripts/net/identity/member_identity_bindings.gd").valid_state(state, not gw.identity_registry.path.is_empty()): return false
	if ticket == null:
		var identity:String = gw.authenticated_identities.get(peer, "")
		if gw.identity_registry.path.is_empty() or not gw.identity_registry.can_access(identity) or not state.get("identity_binding_required", false): return false
		var matches:Array = []
		for candidate in state.member_identities:
			if state.member_identities[candidate] == identity: matches.append(candidate)
		return matches.size() == 1 and preload("res://scripts/net/identity/player_registry.gd").valid_id(state.resume_hashes.get(matches[0], ""))
	var member:String = str(ticket.member)
	if not gw.identity_registry.path.is_empty() or state.get("identity_binding_required", false):
		var identity:String = gw.authenticated_identities.get(peer, "")
		if gw.identity_registry.path.is_empty() or not gw.identity_registry.can_access(identity) or not state.get("member_identities") is Dictionary or state.member_identities.get(member) != identity: return false
	var proof:String = ticket.token.sha256_text()
	return proof == state.resume_hashes.get(member, "") or proof == state.get("resume_previous", {}).get(member, "")


static func receive_identity(gw, peer:int, message:Dictionary) -> void:
	if gw.identity_registry.path.is_empty() or message.get("v") != 1 or not message.get("args") is Dictionary:
		gw._fail(peer, "身份认证配置或请求无效")
		return
	var args:Dictionary = message.args
	if message.kind == "server_identity_begin":
		if gw._identity_challenges.has(peer):
			gw._fail(peer, "身份认证正在进行")
			return
		if args.size() != 3 or not args.get("public_key") is String or not args.get("username") is String or not args.get("nickname") is String:
			gw._fail(peer, "身份登记字段无效")
			return
		var reason:String = preload("res://scripts/net/identity/player_name_rules.gd").username_error(args.username)
		if not reason.is_empty(): gw._fail(peer, reason); return
		if args.public_key.to_utf8_buffer().size() > 4096 or var_to_bytes(args).size() > mini(gw.identity_profile_max_bytes, gw.transport.max_packet_bytes):
			gw._fail(peer, "身份登记超过消息预算")
			return
		var now:int = Time.get_ticks_msec()
		if now - gw._identity_window_msec >= 1000:
			gw._identity_window_msec = now
			gw._identity_attempts = 0
		if gw._identity_attempts >= gw.identity_attempts_per_second:
			gw._fail(peer, "身份认证请求超过速率预算，请稍后重试")
			return
		gw._identity_attempts += 1
		var challenge:PackedByteArray = Crypto.new().generate_random_bytes(32)
		if challenge.size() != 32: gw._fail(peer, "无法创建认证挑战"); return
		gw._identity_challenges[peer] = {"challenge":challenge, "profile":args.duplicate(true), "deadline":Time.get_ticks_msec()+int(gw.identity_timeout_seconds*1000)}
		if gw._send_client(peer, {"kind":"server_identity_challenge", "challenge":challenge}, 0, "identity_challenge") != OK:
			gw._identity_challenges.erase(peer)
			gw._fail(peer, "认证挑战发送失败，请重新连接")
		return
	if not gw._identity_challenges.has(peer) or not args.get("signature") is PackedByteArray:
		gw._fail(peer, "没有可用的身份挑战")
		return
	var pending:Dictionary = gw._identity_challenges[peer]
	gw._identity_challenges.erase(peer)
	var profile:Dictionary = pending.profile
	var context:String = JSON.stringify([profile.public_key, profile.username, profile.nickname])
	var identity = preload("res://scripts/net/identity/player_identity.gd")
	if Time.get_ticks_msec() > pending.deadline or not identity.verify_challenge(profile.public_key, pending.challenge, args.signature, context):
		gw._fail(peer, "密钥身份认证失败")
		return
	var id:String = identity.fingerprint(profile.public_key)
	if gw.authenticated_identities.has(peer) and gw.authenticated_identities[peer] != id:
		gw._fail(peer, "连接不能替换已有密钥身份")
		return
	var result:Dictionary = gw.identity_registry.register_authenticated(id, profile.username, profile.nickname)
	if not result.ok: gw._fail(peer, result.error); return
	gw.authenticated_identities[peer] = id
	if gw._send_client(peer, {"kind":"server_identity_ready", "identity":id, "username":profile.username, "nickname":profile.nickname}, 0, "identity_ready") != OK:
		gw._detach(peer, false)
		gw.transport.disconnect_peer(peer)


static func room_join_message(gw, peer:int, message:Dictionary) -> Dictionary:
	if not message.get("args") is Dictionary:
		gw._fail(peer, "房间加入参数无效")
		return {}
	var result:Dictionary = message.duplicate(true)
	if gw.lan_identity != null:
		var key:String = gw.lan_identity.authenticated.get(peer, "")
		if key.is_empty() or not gw.lan_identity.profiles.has(key):
			gw._fail(peer, "LAN 连接缺少密钥认证")
			return {}
		result.args.erase("gateway_identity")
		result.args.name = gw.lan_identity.profiles[key].nickname
		return result
	var required:bool = not gw.identity_registry.path.is_empty()
	var identity:String = gw.authenticated_identities.get(peer, "") if required else ""
	if required and not gw.identity_registry.can_access(identity):
		gw._fail(peer, "该密钥身份已被封禁或未获白名单授权")
		return {}
	result.args["gateway_identity"] = {"required":required, "key":identity}
	if required: result.args.name = gw.identity_registry.users[identity].nickname
	return result


static func console_legacy_migration(gw, room_id:String, pid:int, instance_id:String, legacy_approved:bool, selected:Dictionary) -> Dictionary:
	var migration = preload("res://scripts/net/identity/legacy_identity_migration.gd")
	if not gw.manager.rooms.has(room_id): return migration.failure("房间不存在")
	var room:Dictionary = gw.manager.rooms[room_id]
	if not gw.manager.matches_instance(room, pid, instance_id): return migration.failure("房间 PID 或 instance_id 已改变")
	if pid > 0 and OS.is_process_running(pid): return migration.failure("必须先停止房间工作进程，迁移不得并发覆盖")
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(str(room.directory).path_join("config.json"))) != OK or not parser.data is Dictionary:
		return migration.failure("房间配置不可读")
	if parser.data.get("id") != room_id or parser.data.get("instance_id") != instance_id or parser.data.get("authority_host_mode") != room.get("authority_host_mode"):
		return migration.failure("房间磁盘配置与实例登记不一致")
	var path:String = str(room.directory).path_join("recovery.json")
	var loaded:Dictionary = migration.read_legacy(path)
	if not loaded.ok: return loaded
	var members:Array = loaded.state.room.members.keys()
	if not legacy_approved:
		print("LEGACY_MIGRATION action=reject operator=local-console members=", members)
		return {"ok":true, "result":{"status":"rejected", "members":members, "operator":"local-console"}}
	if gw.identity_registry.path.is_empty() or selected.size() != members.size(): return migration.failure("必须显式绑定全部旧成员并启用认证登记")
	var approved:Dictionary = {}
	var profiles:Dictionary = {}
	var used_connections:Dictionary = {}
	var used_keys:Dictionary = {}
	for member in members:
		var connection = selected.get(member)
		if not connection is int or connection <= 1 or used_connections.has(connection): return migration.failure("旧成员绑定缺失或认证连接重复")
		if gw.routes.has(connection) and gw.routes[connection].room != room_id: return migration.failure("认证连接属于其他房间")
		if gw._pending.has(connection) and gw._pending[connection].room != room_id: return migration.failure("认证连接正在加入其他房间")
		var key:String = gw.authenticated_identities.get(connection, "")
		if not gw.identity_registry.can_access(key) or used_keys.has(key): return migration.failure("身份未认证、已禁用或重复绑定")
		approved[member] = key
		profiles[key] = {}
		used_connections[connection] = true
		used_keys[key] = true
	var prepared:Dictionary = migration.prepare(loaded.state, approved, profiles)
	if not prepared.ok: return prepared
	var committed:Dictionary = migration.commit(path, loaded.bytes, prepared.state)
	if not committed.ok: return committed
	print("LEGACY_MIGRATION action=approve operator=local-console members=", members)
	var failed:int = 0
	for member in members:
		var connection:int = selected[member]
		if gw.authenticated_identities.get(connection) != approved[member] or not gw.identity_registry.can_access(approved[member]):
			failed += 1
		elif gw._send_client(connection, prepared.private_tickets[member], 0, "legacy_ticket") != OK:
			failed += 1
	return {"ok":failed == 0, "result":{"status":"migrated", "persisted":true, "members":members, "operator":"local-console", "delivery_failed":failed, "delivery_confirmed":false}}


static func receive_admin_command(gw, peer:int, message:Dictionary) -> void:
	var id:String = gw.authenticated_identities.get(peer, "")
	if gw.identity_registry.path.is_empty() or not gw.identity_registry.can_access(id) or not gw.identity_registry.users.get(id, {}).get("admin", false):
		gw._fail(peer, "当前密钥身份没有管理员权限")
		return
	if gw.admin_console == null or message.get("v") != 1 or not message.get("seq") is int or message.seq <= int(gw._admin_sequences.get(peer, 0)) or not message.get("args") is Dictionary or not message.args.get("command") is String:
		gw._fail(peer, "管理员命令无效或重复")
		return
	gw._admin_sequences[peer] = message.seq
	var response:Dictionary = gw.admin_console.execute(message.args.command, false)
	if gw._send_client(peer, {"kind":"server_admin_result", "request_seq":message.seq, "response":response}, 0, "admin_result") != OK:
		gw._send_client(peer, {"kind":"server_admin_result", "request_seq":message.seq, "response":{"ok":false, "error":"管理员命令已返回，但完整结果发送失败；请查询实际状态，不要重复提交写命令", "result":{"execution_returned":true, "result_available":false}}}, 0, "admin_result_fallback")
