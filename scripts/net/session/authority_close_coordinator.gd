extends RefCounted


static func close(host) -> void:
	if not host._closing_target.is_empty():
		var retired:Dictionary = host.gateway.manager.retired_binding_for_request(host.room_id, host._close_request_id)
		if retired.is_empty() or host.gateway.manager.instance_binding(host.room_id).get("instance_id") == host._closing_target.instance_id:
			return
		host._closing_target.clear()
		host._close_request_id = ""
		host._close_response = ""
	var target:Dictionary = host.gateway.manager.rooms.get(host.room_id, {})
	if not target.is_empty() and target.get("pid", -1) > 0:
		var binding:Dictionary = host.gateway.manager.instance_binding(host.room_id)
		var id:String = Crypto.new().generate_random_bytes(16).hex_encode()
		if not host.gateway.manager.hold_process_supervision(host.room_id, id):
			host._close_progress = {"request_id":"", "state":"unknown", "reason":"权威关闭句柄不可用", "saved":false, "room_state_saved":false, "exited":false, "released":false}
			push_warning("权威关闭句柄不可用；保留子进程与目录，不伪报已关闭")
			return
		var directory:String = str(target.directory).path_join("control")
		if DirAccess.make_dir_recursive_absolute(directory) != OK:
			host.gateway.manager.cancel_process_supervision(binding, id)
			host._close_progress = {"request_id":id, "state":"unknown", "reason":"权威关闭管理目录不可写", "saved":false, "room_state_saved":false, "exited":false, "released":false}
			push_warning("权威关闭管理目录不可写；保留连接，允许重试")
			return
		host._closing_target = target.duplicate(true)
		host._closing_target["room"] = host.room_id
		host._closing_target["binding"] = binding
		host._close_request_id = id
		host._close_error_reported = false
		host._close_response = directory.path_join(id + ".response.json")
		var result:Error = preload("res://scripts/net/server/server_console_channel.gd").write_json(directory.path_join(id + ".request.json"),
			{"room":host.room_id, "pid":target.pid, "instance":target.instance_id, "authority_host_mode":target.authority_host_mode, "action":"close"})
		if result != OK:
			host.gateway.manager.cancel_process_supervision(binding, id)
			host._close_progress = {"request_id":id, "state":"unknown", "reason":"权威关闭请求未落盘", "saved":false, "room_state_saved":false, "exited":false, "released":false}
			host._closing_target.clear()
			host._close_request_id = ""
			host._close_response = ""
			push_warning("权威关闭请求未落盘；保留连接，允许重试")
			return
		host._close_progress = {"request_id":id, "binding":binding.duplicate(true), "state":"processing", "reason":"等待保存回执", "saved":false, "room_state_saved":false, "exited":false, "released":false}
		var tree = Engine.get_main_loop() as SceneTree
		if tree != null and not tree.process_frame.is_connected(host._drain_close):
			tree.process_frame.connect(host._drain_close)
	else:
		host._close_progress = {"request_id":"", "state":"unknown", "reason":"没有可确认的原进程绑定", "saved":false, "room_state_saved":false, "exited":false, "released":false}
	if not host._voted_close_id.is_empty():
		if host.gateway.transport._peer != null: host.gateway.transport._peer.refuse_new_connections = true
		return
	host.gateway.transport.close()
	for route in host.gateway.routes.values():
		host.gateway._close_route_link(route.link)
	host.gateway.routes.clear()
	host._pending_joins.clear()
	host._session = null


static func drain_close(host) -> void:
	if not host._voted_close_id.is_empty():
		_pump_voted_connections(host)
		if not host._voted_close_requested: return
	host.gateway.manager.poll()
	if host._closing_target.is_empty():
		if host._close_progress.get("state") in ["rejected", "unknown"]:
			return
		var tree = Engine.get_main_loop() as SceneTree
		if not host._voted_close_id.is_empty() and not host.close_handoff_finished(): return
		if tree != null and tree.process_frame.is_connected(host._drain_close):
			tree.process_frame.disconnect(host._drain_close)
		return
	if not FileAccess.file_exists(host._close_response):
		var state:int = host.gateway.manager.process_state_for_binding(host._closing_target.binding)
		if state == 0:
			host._close_progress.exited = true
			host._close_progress.released = host.gateway.manager.retire_unconfirmed_close(host._closing_target.binding, host._close_request_id)
			host._close_progress.state = "unknown"
			host._close_progress.reason = "原进程已退出，尚无保存回执"
		elif state < 0 and not host._close_progress.exited:
			host._close_progress.state = "unknown"
			host._close_progress.reason = "原进程状态未知，等待原绑定"
		return
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(host._close_response)) != OK or not parser.data is Dictionary:
		host._close_progress.state = "unknown"
		host._close_progress.reason = "关闭回执无效"
		if host.gateway.manager.process_state_for_binding(host._closing_target.binding) == 0:
			host.gateway.manager.retire_unconfirmed_close(host._closing_target.binding, host._close_request_id)
		return
	var response:Dictionary = parser.data
	if not response.get("room") is String or not (response.get("pid") is int or response.get("pid") is float) or not response.get("instance") is String or not response.get("authority_host_mode") is String or not response.get("request_id") is String:
		host._close_progress.state = "unknown"
		host._close_progress.reason = "关闭回执绑定类型无效"
		return
	if response.get("room") != host._closing_target.room or response.get("pid") != host._closing_target.pid or response.get("instance") != host._closing_target.instance_id or response.get("authority_host_mode") != host._closing_target.authority_host_mode or response.get("request_id") != host._close_request_id:
		host._close_progress.state = "unknown"
		host._close_progress.reason = "关闭回执与原绑定不一致"
		if host.gateway.manager.process_state_for_binding(host._closing_target.binding) == 0:
			host.gateway.manager.retire_unconfirmed_close(host._closing_target.binding, host._close_request_id)
		return
	if response.get("ok") == false:
		host._close_progress.state = "rejected"
		host._close_progress.reason = str(response.get("error", "未确认"))
		host.gateway.manager.cancel_process_supervision(host._closing_target.binding, host._close_request_id)
		push_warning("权威安全关闭被拒，子进程保留，可重试：" + str(response.get("error", "未确认")))
		host._closing_target.clear()
		host._close_request_id = ""
		host._close_response = ""
		return
	if response.get("ok") != true:
		host._close_progress.state = "unknown"
		host._close_progress.reason = "关闭回执缺少明确结果"
		return
	if not preload("res://scripts/net/server/server_console_channel.gd").saved_close_receipt(response):
		host._close_progress.state = "unknown"
		host._close_progress.reason = "关闭回执缺少保存成功证据"
		if not host._close_error_reported:
			host._close_error_reported = true
			push_warning("权威关闭回执缺少保存成功证据，未确认保存，继续等待原请求")
		return
	var result:Dictionary = response.get("result", {})
	host._close_progress.saved = result.get("saved") is bool and result.get("saved") == true
	host._close_progress.room_state_saved = result.get("room_state_saved") is bool and result.get("room_state_saved") == true
	host._close_progress.state = "saved" if host._close_progress.saved else "room_state_saved"
	host._close_progress.reason = "对局已保存，等待进程退出" if host._close_progress.saved else "房间状态已保存，等待进程退出"
	var historical:Dictionary = host._closing_target.binding.merged({"request_id": host._close_request_id})
	var retired:bool = host.gateway.manager.retired_binding_for_request(host.room_id, host._close_request_id) == historical
	var process_state:int = 0 if retired else host.gateway.manager.process_state_for_binding(host._closing_target.binding)
	if process_state < 0:
		host._close_progress.state = "unknown"
		host._close_progress.reason = "保存回执已确认，但原进程状态未知"
		if not host._close_error_reported:
			host._close_error_reported = true
			push_warning("权威关闭回执成功但原生句柄不可用，仍收取原请求并等待句柄恢复")
		return
	if process_state != 0:
		return
	host._close_progress.exited = true
	host._close_progress.state = "exited"
	host._close_progress.reason = "进程已退出，等待原绑定 release"
	if not retired and not host.gateway.manager.release_process_for_binding(host._closing_target.binding, host._close_request_id):
		host._close_progress.reason = "原生所有权释放失败"
		push_warning("权威进程已退出但原生所有权释放失败，未确认完整关闭")
		return
	host._close_progress.released = true
	host._close_progress.state = "released"
	host._close_progress.reason = "对局保存、退出和原绑定释放已确认" if host._close_progress.saved else "房间状态保存、退出和原绑定释放已确认"
	if not host._voted_close_id.is_empty(): _pump_voted_connections(host)
	var tree_done = Engine.get_main_loop() as SceneTree
	if host.close_handoff_finished() and tree_done != null and tree_done.process_frame.is_connected(host._drain_close):
		tree_done.process_frame.disconnect(host._drain_close)
	var current_instance:String = str(host.gateway.manager.instance_binding(host.room_id).get("instance_id", ""))
	if current_instance == host._closing_target.instance_id:
		host.room_id = ""
	host._closing_target.clear()
	host._close_response = ""
	host._close_request_id = ""

## 仅游戏投票关闭保留外部可靠通道；原管理员 close 不进入此分支。
static func _pump_voted_connections(host) -> void:
	if not host._voted_close_requested:
		host.gateway.poll()
		var binding:Dictionary = host.gateway.manager.instance_binding(host.room_id)
		if binding.is_empty(): return
		var attempt:Dictionary = {"binding":binding, "vote_id":host._voted_close_id}
		if not host.gateway.match_exit_close.saved_views_forwarded(host.gateway, attempt): return
		host._voted_close_requested = true
		close(host)
		return
	host.gateway.transport.poll()
	var detached:Array = host.gateway._deferred_peer_detaches.duplicate()
	host.gateway._deferred_peer_detaches.clear()
	for peer in detached: host.gateway._detach(peer)
	if host._close_progress.get("released") != true or not host.gateway.transport._connected_peers.is_empty(): return
	host.gateway.transport.close()
	for route in host.gateway.routes.values(): host.gateway._close_route_link(route.link)
	host.gateway.routes.clear()
	host._pending_joins.clear()
	host._session = null

