extends RefCounted

## 只接受原 worker 的已保存投票状态；客户端没有调用此能力的协议入口。
## 复用既有 console 关闭监督，不复制 manager、不强杀、不删除任何档案。
var _attempts:Dictionary = {}

func observe(gw, route:Dictionary, message:Dictionary) -> void:
	if message.get("kind") != "match_view": return
	var actions = message.get("actions")
	if not actions is Dictionary: return
	var vote = actions.get("exit_vote")
	if not vote is Dictionary or vote.get("state") != "saved" or vote.get("saved") != true or not vote.get("vote_id") is String or vote.vote_id.is_empty(): return
	var binding:Dictionary = gw.manager.instance_binding(route.room)
	if not gw.manager.binding_matches(binding, true) or binding.instance_id != route.instance_id: return
	route["exit_saved_vote"] = vote.vote_id
	if gw.manager.authority_host_mode != "dedicated": return
	var key:String = binding.instance_id
	if _attempts.has(key): return
	_attempts[key] = {"binding":binding.duplicate(true),"vote_id":vote.vote_id,"request_id":"","started":false,"done":false,"reason":""}

func holds(route:Dictionary) -> bool:
	var attempt:Dictionary = _attempts.get(route.get("instance_id", ""), {})
	return not attempt.is_empty() and attempt.binding.room == route.get("room") and not attempt.done

func poll(gw) -> void:
	for attempt in _attempts.values():
		if attempt.done: continue
		var binding:Dictionary = attempt.binding
		if gw.admin_console == null:
			_publish(gw, attempt, false, "本机关闭监督不可用；已保存，退出尚未确认")
			continue
		if not attempt.started:
			# 原worker的保存投影须先转发给各条仍连接的路由，再请求关闭。
			# 网关继续持有外部连接，可靠通道会按序送达保存态和关闭回执。
			if not saved_views_forwarded(gw, attempt): continue
			attempt.started = true
			if gw.manager.instance_binding(binding.room) != binding:
				attempt.reason = "房间实例已更换；旧投票不授权关闭新实例"
				_publish(gw, attempt, false, attempt.reason)
				continue
			var requested:Dictionary = gw.admin_console._room_request(binding.room, "close")
			if not requested.get("ok", false):
				attempt.reason = str(requested.get("error", "关闭请求未确认"))
			else:
				attempt.request_id = requested.result.get("request_id", "")
		if attempt.request_id.is_empty():
			_publish(gw, attempt, false, attempt.reason)
			continue
		gw.admin_console._poll_room_closes()
		var result:Dictionary = gw.admin_console._room_result(PackedStringArray([binding.room, attempt.request_id]))
		var historical:Dictionary = binding.merged({"request_id":attempt.request_id})
		var closed:bool = gw.manager.closed_binding_for_request(binding.room, attempt.request_id) == historical
		if closed and preload("res://scripts/net/server/server_console_channel.gd").saved_close_receipt(result):
			attempt.done = _publish(gw, attempt, true, "保存、进程退出和原绑定释放已确认")
		elif result.get("ok") == false:
			_publish(gw, attempt, false, str(result.get("error", "退出结果未知")))

func saved_views_forwarded(gw, attempt:Dictionary) -> bool:
	for route in gw.routes.values():
		if route.room == attempt.binding.room and route.instance_id == attempt.binding.instance_id and route.get("exit_saved_vote", "") != attempt.vote_id:
			return false
	return true

func _publish(gw, attempt:Dictionary, released:bool, reason:String) -> bool:
	var delivered:bool = true
	var message:Dictionary = {"kind":"match_exit_close", "vote_id":attempt.vote_id, "saved":true,
		"exited":released,"released":released,"reason":reason if released else "本局已保存，退出尚未确认；请房主或管理员检查原关闭回执"}
	for peer in gw.routes.keys():
		var route:Dictionary = gw.routes[peer]
		if route.room != attempt.binding.room or route.instance_id != attempt.binding.instance_id: continue
		if route.get("exit_close_notice", {}) == message: continue
		if gw._send_client(peer, message, 1, "match_exit_close") == OK:
			route["exit_close_notice"] = message.duplicate(true)
		else:
			delivered = false
	return delivered
