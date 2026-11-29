extends RefCounted

const CloseCoordinator = preload("res://scripts/net/session/authority_close_coordinator.gd")
## 只做房主机器上的传输路由与进程监督；规则始终由现有 room worker 执行。
var gateway = preload("res://scripts/net/server/server_gateway.gd").new()
var room_id:String = ""
var error:String = ""
var _session:WeakRef
var _name:String = ""
var _joining:bool = false
var _owner_bound:bool = false
var _crash_waiting:bool = false
var _closing_target:Dictionary = {}
var _close_response:String = ""
var _close_request_id:String = ""
var _close_error_reported:bool = false
var _voted_close_id:String = ""
var _voted_close_requested:bool = false
# 保存、退出、释放是独立事实；只记录本 host 最近一次明确请求。
var _close_progress:Dictionary = {"request_id":"", "state":"not_requested", "reason":"尚未请求关闭", "saved":false, "room_state_saved":false, "exited":false, "released":false}
var _pending_joins:Dictionary = {}
var lan_identity = preload("res://scripts/net/identity/lan_identity_challenge.gd").new()
var _identity_bridge = preload("res://scripts/net/server/lan_supervisor_identity_bridge.gd").new()
var _archive_restore = preload("res://scripts/net/server/lan_archive_restore.gd").new()
var _restore_refusal = preload("res://scripts/net/server/lan_restore_refusal.gd").new()
var _restore_error_checked:String = ""

func _init() -> void:
	gateway.transport.message_received.disconnect(gateway._receive)
	gateway.transport.message_received.connect(_receive)
	gateway.transport.peer_disconnected.connect(_peer_disconnected)
	gateway.lan_identity = lan_identity
	gateway.lan_restore_loss_handler = _restore_route_lost
	gateway.accepting_rooms = false

func notify_lobby_departure() -> Array:
	var session = _session.get_ref() if _session != null else null
	if session == null or session.view.get("phase") != "lobby": return []
	var binding:Dictionary = gateway.manager.instance_binding(room_id)
	var instance:String = binding.get("instance_id", "")
	if instance.is_empty(): return []
	var sent:Array = []
	for peer in gateway.routes:
		var route:Dictionary = gateway.routes[peer]
		if route.get("attached") != true or route.get("room") != room_id or route.get("instance_id") != instance: continue
		if gateway.transport.send(peer, {"kind":"host_lobby_closed", "room":room_id, "instance_id":instance}, 0) == OK:
			sent.append(peer)
	return sent

func _peer_disconnected(peer:int) -> void:
	_pending_joins.erase(peer)
	lan_identity.forget(peer)

func start(session:RefCounted, name:String, settings:Dictionary, host_mode:String, port:int = 0, bind_address:String = "*", peer:MultiplayerPeer = null, storage_root:String = "user://authority_rooms", data_root:String = "") -> Error:
	if host_mode not in ["lan", "p2p"] or name.strip_edges().is_empty(): return ERR_INVALID_PARAMETER
	if host_mode == "p2p" and (peer == null or peer.get_unique_id() != 1): return ERR_INVALID_PARAMETER
	# 不开启注定无法完成 OS 所有权验证的监听，也不接管外部 P2P peer。
	if not gateway.manager.process_ownership_available():
		error = gateway.manager.PROCESS_OWNERSHIP_UNAVAILABLE
		return ERR_UNAVAILABLE
	if session.identity_profile.is_empty() or session.player_identity.public_key() != session.identity_profile.get("public_key"):
		error = "LAN/P2P 房主必须先配置密钥身份"
		return ERR_UNAUTHORIZED
	if not configure_deployment_data_root(deployment_data_root(data_root)):
		error = "房主本机批准数据目录无效或包含链接"
		return ERR_INVALID_PARAMETER
	_name = name
	_session = weakref(session)
	session.authority_host_mode = host_mode
	gateway.manager.authority_host_mode = host_mode
	gateway.manager.storage_root = storage_root # 本机调用方指定隔离目录，不接受网络 args。

	var result:Error = gateway.transport.listen(port, bind_address) if host_mode == "lan" else gateway.transport.attach_peer(peer)
	if result != OK:
		error = "房主直连监听失败：" + error_string(result)
		return result
	var authenticated_settings:Dictionary = settings.duplicate(true)
	authenticated_settings["_gateway_identity_required"] = true
	room_id = gateway.manager.create_room(name, authenticated_settings, gateway.data_root)
	if room_id.is_empty():
		error = gateway.manager.error
		gateway.transport.close()
		return ERR_CANT_CREATE
	return OK

## 本机组合根显式批准；不从房间 settings 或旧 config 反向取得权限。
static func deployment_data_root(explicit_root:String = "") -> String:
	return explicit_root if not explicit_root.is_empty() else LoadHelper.resolve_path(LoadHelper.DATA_DIR_NAME)

func configure_deployment_data_root(path:String) -> bool:
	var paths = preload("res://scripts/net/server/recovery_path_safety.gd")
	var root:String = paths.absolute(path)
	if root.is_empty() or not paths.checked(root, root): return false
	gateway.manager.approved_data_root = root
	gateway.data_root = root
	return true

## 仅供房主本机部署组合根在start前调用，不从session/settings/旧档取配置。
func configure_deployment_heartbeat(value:Variant) -> bool:
	return gateway.manager.configure_heartbeat_publication(value)

## 本机组合根在 start 前显式声明，manager 将其写入独立 worker 顶层启动配置。
## 不读取 UI Session、公开 settings、人数或历史配置来猜测消费者能力。
func configure_deployment_broadcast_confirmation(value:Variant) -> bool:
	if not value is bool or not room_id.is_empty(): return false
	return gateway.manager.configure_deployment_broadcast_confirmation(value)

func poll() -> void:
	if room_id.is_empty(): return
	var previous_binding:Dictionary = gateway.manager.instance_binding(room_id)
	gateway.poll()
	var session = _session.get_ref() if _session != null else null
	if session == null: return
	var target:Dictionary = gateway.manager.rooms.get(room_id, {})
	if target.is_empty():
		_fail(session, "权威房间登记丢失")
		return
	if not target.get("error", "").is_empty():
		var instance:String = str(target.get("instance_id", ""))
		if _restore_error_checked != instance:
			_restore_error_checked = instance
			_restore_refusal.observe(self, previous_binding)
		_restore_refusal.pump(self)
		if _restore_refusal.pending(): return
		# 监听和恢复登记保留；撤销旧实例的房主回环及该直连房间的客机连接。
		if not _crash_waiting:
			_crash_waiting = true
			for peer in gateway.transport._connected_peers.keys():
				gateway.transport.disconnect_peer(peer)
		if session.transport.is_connected_to_host() or session.transport.is_connecting(): session.transport.close()
		return
	if not _restore_refusal.binding.is_empty():
		_restore_refusal.pump(self)
		if not _restore_refusal.pending() and not _crash_waiting:
			_crash_waiting = true
			for peer in gateway.transport._connected_peers.keys(): gateway.transport.disconnect_peer(peer)
			if session.transport.is_connected_to_host() or session.transport.is_connecting(): session.transport.close()
		return
	if not gateway.manager.is_ready(room_id): return
	lan_identity.expire(Time.get_ticks_msec())
	if lan_identity.room_id.is_empty():
		if not lan_identity.configure(room_id, str(target.get("instance_id", ""))):
			_fail(session,"权威房间实例缺失")
			return
	elif lan_identity.instance_id != target.get("instance_id", ""):
		_fail(session,"权威房间实例已替换，请重新建立认证连接")
		return
	if not _joining:
		_joining = true
		# UI 不调用 host/host_peer、不持有规则执行权；只有回环连接进入 worker。
		# 恢复时保留 _prepare_reconnect 写入的原房主票据。
		session._hello["name"] = session.identity_profile.nickname
		session._hello["spectator"] = false
		lan_identity.profiles[session.player_identity.fingerprint(session.identity_profile.public_key)] = session.identity_profile.duplicate(true)
		session._join_endpoint = {"address":"127.0.0.1","port":target.port}
		var result:Error = session.transport.connect_to("127.0.0.1", target.port)
		if result != OK:
			_fail(session, "无法连接本机权威子进程：" + error_string(result))
			return
	# 房主先取得权威成员快照，再处理外来 join；不让首个客机抢占房主。
	_identity_bridge.poll(gateway,room_id,session)
	if not _owner_bound:
		if session.view.is_empty() or session.view.get("owner") != session.peer_id(): return
		_owner_bound = true
	for connection in _pending_joins.keys():
		if not gateway.routes.has(connection):
			gateway._attach(connection, room_id)
		elif gateway.routes[connection].attached:
			gateway._receive(connection, _pending_joins[connection])
			_pending_joins.erase(connection)

## 本机显式恢复同一登记，不从网络管理消息触发；原生 manager 校验退出及新实例。
func recover_worker() -> bool:
	var session = _session.get_ref() if _session != null else null
	if session == null or not session.has_resume_identity() or not _closing_target.is_empty(): return false
	var old:Dictionary = gateway.manager.instance_binding(room_id)
	if old.is_empty(): return false
	# manager.poll 已确认 EXITED 并 release 后 PID 为 -1；正 PID 仍须句柄证实退出。
	if old.pid > 0 and gateway.manager.process_state_for_binding(old) != 0: return false
	if old.pid != -1 and old.pid <= 0: return false
	var directory:String = str(gateway.manager.rooms[room_id].directory)
	var path:String = directory.path_join("recovery.json")
	if not preload("res://scripts/net/server/recovery_path_safety.gd").checked(gateway.manager.storage_root,path): return false
	var saved = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not saved is Dictionary or not preload("res://scripts/net/identity/member_identity_bindings.gd").valid_state(saved,true): return false
	var member:int = session.peer_id()
	var key:String = session.player_identity.fingerprint(session.player_identity.public_key())
	# 先验证密钥，再验证原房主稳定 member 及票据；拒绝首个持票客机夺权。
	if saved.member_identities.get(str(member)) != key or saved.room.owner != member: return false
	var proof:String = str(session._resume_ticket.get("token","")).sha256_text()
	if proof != saved.resume_hashes.get(str(member)) and proof != saved.resume_previous.get(str(member)): return false
	if not gateway.manager.recover_room(room_id,old.pid,old.instance_id):
		error = gateway.manager.error
		return false
	_restore_refusal.reset()
	_restore_error_checked = ""
	# 新世代只在显式、经原生 manager 确认的实例替换后建立，旧认证不能搬运。
	for peer in gateway.routes.keys():
		gateway._detach_route(peer,gateway.routes[peer])
	# gateway.poll 可能已删路由；仍须撤销所有旧外部活连接，要求真人新握手。
	for peer in gateway.transport._connected_peers.keys():
		gateway.transport.disconnect_peer(peer)
	_pending_joins.clear()
	lan_identity = preload("res://scripts/net/identity/lan_identity_challenge.gd").new()
	gateway.lan_identity = lan_identity
	_identity_bridge = preload("res://scripts/net/server/lan_supervisor_identity_bridge.gd").new()
	_joining = false
	_owner_bound = false
	_crash_waiting = false
	error = ""
	session._prepare_reconnect()
	session.view.clear()
	session.selection_view.clear()
	session.changed.emit()
	return true

func _receive(connection:int, message:Dictionary) -> void:
	if not _restore_refusal.binding.is_empty():
		_restore_refusal.receive(connection, message)
		return
	if _voted_close_requested: return # 保存态已转发；保留可靠通道，不再转发新的游戏请求。
	# LAN/P2P 保持普通 join 契约，不开放网关建房、选房或管理控制台。
	# worker 未就绪或新挑战未配置时拒绝授权，不接受旧实例 proof/join。
	if not gateway.manager.is_ready(room_id) or lan_identity.instance_id != gateway.manager.instance_binding(room_id).get("instance_id"):
		gateway._fail(connection,"权威新实例尚未完成认证准备，请重新连接")
		gateway.transport.disconnect_peer(connection)
		return
	if message.get("kind") in ["lan_identity_begin","lan_identity_proof"]:
		if message.get("v") != 1 or not message.get("seq") is int or message.seq <= 0 or not message.get("args") is Dictionary:
			gateway._fail(connection,"身份协议字段无效")
			return
		var response:Dictionary = lan_identity.begin(connection,message.args,Time.get_ticks_msec()) if message.kind == "lan_identity_begin" else lan_identity.prove(connection,message.args,Time.get_ticks_msec())
		if response.is_empty(): gateway._fail(connection,lan_identity.error)
		elif gateway.transport.send(connection,response) != OK:
			lan_identity.forget(connection)
			gateway.transport.disconnect_peer(connection)
		return
	if message.get("kind") == "join" and not lan_identity.authenticated.has(connection):
		gateway._fail(connection,"入房要求完成 LAN 密钥身份认证")
		return
	if message.get("kind") == "join" and not gateway.routes.has(connection):
		if _pending_joins.has(connection):
			gateway._fail(connection, "连接已有待处理的入房请求")
			return
		_pending_joins[connection] = message.duplicate(true)
		return
	if str(message.get("kind", "")).begins_with("server_") and message.get("kind") not in ["server_data_catalog", "server_data_prepare", "server_data_commit", "server_data_cancel"]:
		gateway._fail(connection, "直连房间不提供服务端管理入口")
		return
	if _pending_joins.has(connection):
		gateway._fail(connection, "权威房间尚未完成连接")
		return
	gateway._receive(connection, message)

func _restore_route_lost(_peer:int, route:Dictionary) -> bool:
	return _restore_refusal.observe(self, route)

func _fail(session, reason:String) -> void:
	if not error.is_empty(): return
	error = reason
	session.error = reason
	session.rejected.emit(reason)
	session.changed.emit()
	gateway.transport.close()

## 本机房主手选存档：只登记本机路径，经实例绑定私有 IPC 请求独立 worker 恢复。
## selected 为房主显式选择的 player_id→当前 member_id；恢复身份读自存档文件本身（D90.19-47）。
func restore_local_match(source:String, selected:Dictionary = {}) -> bool:
	var session = _session.get_ref() if _session != null else null
	if session == null: return false
	return await _archive_restore.submit(self,session,ProjectSettings.globalize_path(source),selected)

## 仅本机UI公开候选投影；不选择恢复座位，不返回身份键或恢复凭据。
func restore_member_candidates() -> Array:
	var session = _session.get_ref() if _session != null else null
	if session == null or not _identity_bridge.confirmed: return []
	var target:Dictionary = gateway.manager.instance_binding(room_id)
	var snapshot:Dictionary = _identity_bridge.snapshot_for(gateway, target, session)
	if snapshot.is_empty(): return []
	var members:Dictionary = {}
	for member in session.view.get("members", []):
		if member.get("connected") == true and member.get("spectator") == false:
			members[int(member.id)] = {"name":member.name}
	var identities:Dictionary = {}
	for connection in snapshot.connections.values():
		if members.has(connection.member): identities[str(connection.member)] = connection.key
	return preload("res://scripts/net/identity/player_registry.gd").public_member_labels(members, identities, snapshot.profiles)

func recent_archive_directory() -> String:
	var paths = preload("res://scripts/net/server/recovery_path_safety.gd")
	var root:String = paths.absolute(gateway.manager.storage_root)
	if root.is_empty() or not paths.checked(root,root) or not DirAccess.dir_exists_absolute(root): return ""
	var latest:int = -1
	var selected := root
	for id in DirAccess.get_directories_at(root):
		if not preload("res://scripts/net/server/server_console_channel.gd").valid_id(id): continue
		var directory := root.path_join(id).path_join("matches")
		if not paths.checked(root,directory) or not DirAccess.dir_exists_absolute(directory): continue
		for name in DirAccess.get_files_at(directory):
			if name.get_extension() != "fatesave": continue
			var path := directory.path_join(name)
			if not paths.checked(root,path) or FileAccess.file_exists(path+".restore-pending"): continue
			var changed := FileAccess.get_modified_time(path)
			if changed > latest:
				latest = changed
				selected = directory
	return selected

func archive_player_preview(saved:Dictionary) -> Dictionary:
	var session = _session.get_ref() if _session != null else null
	if session == null or not _identity_bridge.confirmed: return {}
	var target:Dictionary = gateway.manager.instance_binding(room_id)
	var snapshot:Dictionary = _identity_bridge.snapshot_for(gateway,target,session)
	if snapshot.is_empty(): return {}
	var identities := {}
	var members := {}
	for connection in snapshot.connections.values(): identities[int(connection.member)] = connection.key
	for row in session.view.get("members",[]): members[int(row.id)] = row
	return preload("res://scripts/net/identity/archive_player_match.gd").describe(saved,members,identities)

func diagnostics() -> Dictionary:
	var target:Dictionary = gateway.manager.rooms.get(room_id, {})
	return {"room_id":room_id,"pid":target.get("pid", -1),"instance_id":target.get("instance_id", ""),
		"authority_host_mode":gateway.manager.authority_host_mode,"worker_ready":gateway.manager.is_ready(room_id),
		"authenticated_context_delivered":_identity_bridge.confirmed,"identity_delivery_error":_identity_bridge.error,
		"archive_restore_available":true,"archive_restore_busy":_archive_restore.busy,"worker_crash_waiting":_crash_waiting,
		"game_forwarding_via_signaling":false,"error":error}

## 明确发起；重复未完成请求沿用原编号。
func request_voted_close(vote_id:String) -> Dictionary:
	var session = _session.get_ref() if _session != null else null
	if _voted_close_id.is_empty():
		var vote:Dictionary = session.read_actions().get("exit_vote", {}) if session != null else {}
		if vote.get("saved") != true or vote.get("vote_id") != vote_id or vote_id.is_empty():
			return {"state":"unknown", "request_id":"", "reason":"尚无本局已保存投票，未请求关闭"}
		_voted_close_id = vote_id
		_close_progress.reason = "已保存，等待向所有客机转发保存状态"
	ensure_close_pump()
	return close_progress()

func close_handoff_finished() -> bool:
	return _close_progress.get("released", false) and (_voted_close_id.is_empty() or gateway.transport._connected_peers.is_empty())

func request_close() -> Dictionary:
	close()
	return close_progress()

func ensure_close_pump() -> void:
	# 交接时即使请求发布失败，也维持原 manager 的监督；不自动重试。
	var tree = Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_drain_close): tree.process_frame.connect(_drain_close)

## 按原请求编号查询；未知编号不借用其它实例的结果。
func close_progress(request_id:String = "") -> Dictionary:
	if not request_id.is_empty() and request_id != _close_progress.request_id:
		return {"request_id":request_id, "state":"unknown", "reason":"关闭请求编号不匹配", "saved":false, "room_state_saved":false, "exited":false, "released":false}
	return _close_progress.duplicate(true)

func close() -> void:
	CloseCoordinator.close(self)

func _drain_close() -> void:
	CloseCoordinator.drain_close(self)
