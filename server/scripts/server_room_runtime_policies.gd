extends RefCounted

## 主管心跳脉冲发布/失联安全关闭状态机，以及专用服无人空闲房间自动回收策略。
## 单向依赖 server_room_process_ownership.gd，不反向 preload server_room_manager.gd。

const RecoveryPaths = preload("res://server/scripts/recovery_path_safety.gd")
const HeartbeatPolicy = preload("res://server/scripts/heartbeat_publication_policy.gd")
const HeartbeatChannel = preload("res://server/scripts/server_console_channel.gd")
const EmptyPolicy = preload("res://server/scripts/empty_room_policy.gd")
const ProcessOwnership = preload("res://server/scripts/server_room_process_ownership.gd")

## 配置仅来自本机组合根，不写入/读取历史房间配置，不在运行中清空故障累计。
static func configure_heartbeat_publication(manager, value:Variant) -> bool:
	if not manager.rooms.is_empty() or not HeartbeatPolicy.valid_config(value): return false
	manager._heartbeat_config = value.duplicate(true)
	return true

static func heartbeat_state(manager, id:String) -> Dictionary:
	var entry:Dictionary = manager._heartbeat_instances.get(id,{})
	if entry.is_empty() or not manager.rooms.has(id) or entry.binding.instance_id != manager.rooms[id].get("instance_id"): return {}
	return entry.projection.duplicate(true).merged({"close_status":entry.get("close_status","not_requested"),"close_request_id":entry.get("request_id",""),"close_error":entry.get("close_error","")})

static func heartbeat_instance(manager, binding:Dictionary) -> Dictionary:
	if not manager.binding_matches(binding) or binding.pid <= 0: return {}
	var entry:Dictionary = manager._heartbeat_instances.get(binding.room,{})
	if not entry.is_empty() and entry.binding == binding: return entry
	var policy = HeartbeatPolicy.new()
	if not policy.configure(binding,manager._heartbeat_config): return {}
	entry = {"binding":binding.duplicate(true),"policy":policy,"projection":policy.evaluate(binding,Time.get_ticks_msec())}
	manager._heartbeat_instances[binding.room] = entry
	return entry

static func heartbeat_ready(manager, binding:Dictionary) -> bool:
	var entry:Dictionary = manager._heartbeat_instances.get(binding.get("room",""),{})
	if entry.is_empty() or entry.binding != binding: return true
	return entry.projection.get("status") != "supervision_failed" and not entry.has("close_status")

static func poll_heartbeat(manager, normal_due:bool) -> void:
	for id in manager.rooms:
		var binding:Dictionary = manager.instance_binding(id)
		var entry:Dictionary = heartbeat_instance(manager, binding)
		if entry.is_empty(): continue
		entry.projection = entry.policy.evaluate(binding,Time.get_ticks_msec())
		if (normal_due or entry.projection.get("retry_due",false)) and (manager.rooms[id].error.is_empty() or manager.rooms[id].get("close_supervision",false)) and manager.process_state_for_binding(binding) == 1:
			manager._write_supervisor(manager.rooms[id])
			entry.projection = entry.policy.evaluate(binding,Time.get_ticks_msec())
		if entry.projection.get("status") == "supervision_failed" and not entry.has("close_status"):
			start_heartbeat_close(manager, entry)
		if entry.has("close_status"): poll_heartbeat_close(manager, entry)

static func start_heartbeat_close(manager, entry:Dictionary) -> void:
	var binding:Dictionary = entry.binding
	# 已有人工/全服请求由原消费者收尾，不创建竞争请求、不接管其保存结论。
	if manager.rooms[binding.room].get("close_supervision",false):
		entry.close_status = "existing_close_pending"
		return
	entry.request_id = Crypto.new().generate_random_bytes(16).hex_encode()
	entry.close_status = "request_unpublished_unknown"
	entry.close_error = "安全关闭请求尚未确认发布；保存/退出结果未知"
	if not manager.hold_process_supervision(binding.room,entry.request_id): return
	var directory:String = str(manager.rooms[binding.room].directory).path_join("control")
	entry.response_path = directory.path_join(entry.request_id+".response.json")
	if not RecoveryPaths.checked(manager.storage_root,directory,true) or DirAccess.make_dir_recursive_absolute(directory) != OK: return
	var request_path:String = directory.path_join(entry.request_id+".request.json")
	if not RecoveryPaths.checked(manager.storage_root,request_path,true): return
	if HeartbeatChannel.write_json(request_path,{"room":binding.room,"pid":binding.pid,"instance":binding.instance_id,"authority_host_mode":binding.authority_host_mode,"action":"close"}) != OK: return
	entry.close_status = "pending"
	entry.close_error = ""

static func poll_heartbeat_close(manager, entry:Dictionary) -> void:
	if entry.close_status in ["existing_close_pending","refused","completed"] or not entry.has("request_id"): return
	var binding:Dictionary = entry.binding
	if not manager.binding_matches(binding): return
	var response:Dictionary = {}
	var path:String = entry.get("response_path","")
	if not path.is_empty() and RecoveryPaths.checked(manager.storage_root,path) and FileAccess.file_exists(path):
		var parser := JSON.new()
		if parser.parse(FileAccess.get_file_as_string(path)) == OK and parser.data is Dictionary:
			var candidate:Dictionary = parser.data
			if candidate.get("room") == binding.room and candidate.get("pid") == binding.pid and candidate.get("instance") == binding.instance_id and candidate.get("authority_host_mode") == binding.authority_host_mode and candidate.get("request_id") == entry.request_id:
				response = candidate
	if response.get("ok") is bool and response.ok == false:
		manager.cancel_process_supervision(binding,entry.request_id)
		entry.close_status = "refused"
		entry.close_error = str(response.get("error","保存关闭被拒绝"))
		return
	if HeartbeatChannel.saved_close_receipt(response):
		entry.close_status = "saved_waiting_exit"
		if manager.process_state_for_binding(binding) == 0 and manager.release_process_for_binding(binding,entry.request_id):
			entry.close_status = "completed"
			entry.close_error = ""
	elif manager.process_state_for_binding(binding) == 0:
		entry.close_status = "exit_without_receipt_unknown"
		entry.close_error = "原实例已退出，尚无绑定保存回执；结果未知"
		# 原请求仍保留供迟到回执读取，不借退出伪造保存成功。

static func write_supervisor(manager, room:Dictionary) -> void:
	# 捕获调用所属实例，不能在完成采样时换成“当前binding”。
	var binding:Dictionary = {"room":room.id,"pid":room.pid,"instance_id":room.instance_id,"authority_host_mode":room.authority_host_mode}
	if not manager.binding_matches(binding) or not manager.process_identity_verified(binding): return
	var entry:Dictionary = heartbeat_instance(manager, binding)
	if entry.is_empty(): return
	manager._pulse_version += 1
	var path:String = room.directory.path_join("supervisor.json")
	var published:bool = ProcessOwnership.write_configuration(path, {"id":room.id, "pid":room.pid, "instance_id":room.instance_id, "version":manager._pulse_version})
	if not manager.binding_matches(binding) or manager._heartbeat_instances.get(room.id,{}) != entry: return
	entry.policy.observe(binding,published,Time.get_ticks_msec())
	entry.projection = entry.policy.evaluate(binding,Time.get_ticks_msec())

static func configure_room_runtime(manager, value:Variant) -> bool:
	if not EmptyPolicy.valid_config(value):
		manager.error = "无人房间等待配置无效"
		return false
	manager.room_runtime = value.duplicate(true)
	return true

static func valid_empty_close_receipt(binding:Dictionary, request_id:String, response:Dictionary) -> bool:
	if not ProcessOwnership.valid_instance_id(binding.get("room")) or not ProcessOwnership.valid_instance_id(binding.get("instance_id")) or not ProcessOwnership.valid_instance_id(request_id) or not binding.get("pid") is int or binding.pid <= 0 or binding.get("authority_host_mode") != "dedicated": return false
	if response.get("room") != binding.get("room") or response.get("pid") != binding.get("pid") or response.get("instance") != binding.get("instance_id") or response.get("authority_host_mode") != binding.get("authority_host_mode") or response.get("request_id") != request_id: return false
	if response.get("ok") != true or not response.get("result") is Dictionary: return false
	return response.result.get("closing") == true and (response.result.get("saved") == true or response.result.get("room_state_saved") == true)

## 当前实例状态只用于发请求；worker执行时再检查无人条件。失败不写room.error、不强杀。
static func poll_idle_rooms(manager, console) -> void:
	if manager.authority_host_mode != "dedicated" or console == null or manager.room_runtime.is_empty(): return
	var now:int = Time.get_ticks_msec()
	if now - manager._idle_poll_msec < 1000: return
	manager._idle_poll_msec = now
	console._poll_room_closes()
	for id in manager._idle_attempts.keys():
		var attempt:Dictionary = manager._idle_attempts[id]
		if not manager.rooms.has(id):
			manager._idle_attempts.erase(id)
			continue
		var current:Dictionary = manager.instance_binding(id)
		if current.get("instance_id") != attempt.binding.instance_id or current.get("authority_host_mode") != attempt.binding.authority_host_mode:
			manager._idle_attempts.erase(id)
			continue
		var response:Dictionary = console._room_result(PackedStringArray([id,attempt.request_id]))
		if not valid_empty_close_receipt(attempt.binding,attempt.request_id,response): continue
		# 保存/closing回执不是退出证据；只接受既有consumer确认EXITED/release后的绑定。
		var historical:Dictionary = attempt.binding.merged({"request_id":attempt.request_id})
		if manager.closed_binding_for_request(id,attempt.request_id) != historical and manager.retired_binding_for_request(id,attempt.request_id) != historical: continue
		if manager.rooms[id].pid != -1 or manager.rooms[id].get("process_token","") != "": continue
		# pid=-1分支只移除活动登记；配置、恢复状态、对局日志和认证不删除。
		if manager.stop_room(id,-1,attempt.binding.instance_id):
			manager._idle_attempts.erase(id)
			manager._retired_close_bindings.erase(attempt.request_id)
	for id in manager.rooms.keys():
		if not manager.is_ready(id) or manager.rooms[id].get("close_supervision",false): continue
		var binding:Dictionary = manager.instance_binding(id)
		var path:String = str(manager.rooms[id].directory).path_join("idle.json")
		if not RecoveryPaths.checked(manager.storage_root,path): continue
		var file := FileAccess.open(path,FileAccess.READ)
		if file == null: continue
		var text:String = file.get_as_text() if file.get_length() <= 4096 else ""
		file.close()
		var state = JSON.parse_string(text)
		if not state is Dictionary or state.size() != 6 or state.get("room") != binding.room or state.get("pid") != binding.pid or state.get("instance_id") != binding.instance_id or state.get("authority_host_mode") != binding.authority_host_mode or not state.get("eligible") is bool: continue
		if typeof(state.get("epoch")) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(state.epoch)) or state.epoch < 1 or state.epoch > 9007199254740991 or floor(float(state.epoch)) != state.epoch: continue
		if not state.eligible: continue
		var previous:Dictionary = manager._idle_attempts.get(id,{})
		# 同一次无人周期的拒绝不自动重发，避免填满控制请求预算；重连后新周期可重试。
		if previous.get("binding",{}).get("instance_id") == binding.instance_id and previous.get("epoch") == int(state.epoch): continue
		if not manager.binding_matches(binding,true) or not RecoveryPaths.checked(manager.storage_root,path): continue
		# 不接管人工close；关服入口共享既有pending close并继续按原请求监督。
		if console._closing_requests.has(id): continue
		var response:Dictionary = console._room_request(id,"close_empty")
		if response.get("ok") == true:
			manager._idle_attempts[id] = {"binding":binding,"epoch":int(state.epoch),"request_id":response.result.request_id}
