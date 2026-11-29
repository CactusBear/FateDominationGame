extends RefCounted

# 有界保留可靠通道；收讫不是恢复成功，也不阻止房间最终退出。
const DELIVERY_MSEC:int = 5000
const RETRY_MSEC:int = 250
const Paths = preload("res://scripts/net/server/recovery_path_safety.gd")
var binding:Dictionary = {}
var waiting:Dictionary = {}
var deadline:int = 0
var next_send:int = 0

func observe(host, candidate:Dictionary) -> bool:
	if host.gateway.manager.authority_host_mode != "lan": return false
	if not binding.is_empty(): return candidate.get("room") == binding.room and candidate.get("instance_id") == binding.instance_id
	if candidate.get("room") != host.room_id or candidate.get("authority_host_mode") != "lan" or not candidate.get("pid") is int or candidate.pid <= 0: return false
	var instance = candidate.get("instance_id")
	if not host.gateway.manager.valid_instance_id(instance): return false
	var current:Dictionary = host.gateway.manager.rooms.get(host.room_id, {})
	if current.get("instance_id") != instance: return false
	var root:String = str(current.get("directory", ""))
	var path:String = root.path_join("control").path_join("restore-refused." + instance + ".json")
	if not Paths.checked(host.gateway.manager.storage_root, path) or not FileAccess.file_exists(path): return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return false
	var text:String = file.get_as_text() if file.get_length() <= 4096 else ""
	file.close()
	var value = JSON.parse_string(text)
	if not value is Dictionary or value.size() != 5 or value.get("room") != host.room_id or value.get("pid") != candidate.pid or value.get("instance_id") != instance or value.get("authority_host_mode") != "lan" or value.get("kind") != "lan_restore_refused": return false
	binding = {"room":host.room_id, "instance_id":instance}
	for peer in host.gateway.routes:
		var route:Dictionary = host.gateway.routes[peer]
		if route.get("attached") == true and route.get("room") == binding.room and route.get("instance_id") == binding.instance_id and host.gateway.transport._connected_peers.has(peer): waiting[peer] = false
	deadline = Time.get_ticks_msec() + DELIVERY_MSEC
	var session = host._session.get_ref() if host._session != null else null
	if session != null and session.has_method("accept_lan_restore_refusal"):
		session.accept_lan_restore_refusal(binding.room, binding.instance_id)
	pump(host)
	return true

func receive(peer:int, message:Dictionary) -> void:
	if not waiting.has(peer) or message.get("kind") != "lan_restore_seen" or not message.get("args") is Dictionary: return
	var args:Dictionary = message.args
	if args.size() == 2 and args.get("room") == binding.room and args.get("instance_id") == binding.instance_id: waiting.erase(peer)

func pump(host) -> void:
	if binding.is_empty(): return
	for peer in waiting.keys():
		if not host.gateway.transport._connected_peers.has(peer): waiting.erase(peer)
	var now:int = Time.get_ticks_msec()
	if now >= deadline:
		waiting.clear()
		return
	if now < next_send: return
	next_send = now + RETRY_MSEC
	for peer in waiting:
		if waiting[peer]: continue
		var message:Dictionary = {"kind":"lan_restore_refused", "room":binding.room, "instance_id":binding.instance_id}
		if host.gateway.transport.send(peer, message, 0) == OK: waiting[peer] = true

func pending() -> bool:
	return not binding.is_empty() and not waiting.is_empty() and Time.get_ticks_msec() < deadline

func reset() -> void:
	binding.clear()
	waiting.clear()
	deadline = 0
	next_send = 0
