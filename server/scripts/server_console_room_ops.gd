extends RefCounted

const RequestCodec = preload("res://server/scripts/server_admin_request_codec.gd")

## 房间子进程控制请求投递、单房间关闭监督生命周期、消费确认与紧急强停审计。
## 不反向 preload server_console_channel.gd，通过传入的 channel 实例读写状态与协议工具。

## 独立于正常保存关断；只有本机显式确认风险的命令进入此函数。
## 意图落盘且读回后才执行；退出不是保存，原回执/存档/登记均保留。
static func emergency_stop(channel, args:PackedStringArray) -> Dictionary:
	var warning:String = "紧急强停可能丢失未保存进度；未确认保存成功，不视为已保存"
	if args[3] != "--confirm-unsaved-risk" or args[4].strip_edges().is_empty():
		return {"ok":false,"error":"必须显式确认未保存风险并提供原因；"+warning}
	if channel.directory.is_empty(): return {"ok":false,"error":"本机审计目录未配置；未执行强停"}
	if not RequestCodec.valid_integer(args[1],true) or not RequestCodec.valid_id(args[2]):
		return {"ok":false,"error":"必须提供当前 PID 与实例编号；未执行强停"}
	var binding:Dictionary = channel.gateway.manager.instance_binding(args[0])
	if binding.is_empty() or binding.pid != args[1].to_int() or binding.instance_id != args[2] or not channel.gateway.manager.process_identity_verified(binding):
		return {"ok":false,"error":"进程实例或原生所有权未确认；未执行强停"}
	var audit_id:String = Crypto.new().generate_random_bytes(16).hex_encode()
	var audit_root:String = channel.directory.path_join("emergency-stop")
	if DirAccess.make_dir_recursive_absolute(audit_root) != OK: return {"ok":false,"error":"审计目录不可写；未执行强停"}
	var intent_path:String = audit_root.path_join(audit_id+".intent.json")
	var audit_path:String = audit_root.path_join(audit_id+".result.json")
	var intent:Dictionary = {"audit_id":audit_id,"stage":"intent","action":"room emergency-stop","source":"trusted_local_console","binding":binding,"reason":args[4],"confirmed_unsaved_risk":true,"saved":false,"save_confirmed":false,"warning":warning,"requested_at_unix":Time.get_unix_time_from_system()}
	if channel.write_json(intent_path,intent) != OK: return {"ok":false,"error":"强停意图审计写入失败；未执行强停"}
	if FileAccess.get_file_as_string(intent_path) != JSON.stringify(intent): return {"ok":false,"error":"强停意图审计读回失败；未执行强停"}
	print("SERVER_EMERGENCY_STOP_INTENT ",JSON.stringify(intent))
	var terminated:bool = channel.gateway.manager.terminate_process_for_binding(binding)
	var exited:bool = channel.gateway.manager.process_state_for_binding(binding) == 0
	var outcome:Dictionary = intent.duplicate(true)
	outcome.stage = "result"
	outcome["termination_confirmed"] = terminated
	outcome["process_exited"] = exited
	outcome["completed_at_unix"] = Time.get_unix_time_from_system()
	outcome["intent_path"] = intent_path
	outcome["audit_path"] = audit_path
	print("SERVER_EMERGENCY_STOP_RESULT ",JSON.stringify(outcome))
	if channel.write_json(audit_path,outcome) != OK: return {"ok":false,"error":"强停结果审计写入失败；"+warning,"result":outcome}
	if FileAccess.get_file_as_string(audit_path) != JSON.stringify(outcome): return {"ok":false,"error":"强停结果审计读回失败；"+warning,"result":outcome}
	if not terminated or not exited: return {"ok":false,"error":"未确认强停完成；保留原生所有权和证据；"+warning,"result":outcome}
	return {"ok":true,"result":outcome}

## 常规 console 泵送承担单房间 close 的生命周期，不依赖 server_shutdown。
static func poll_room_closes(channel) -> void:
	for room_id in channel._closing_requests.keys():
		var request:Dictionary = channel._closing_requests[room_id]
		var response:Dictionary = room_result(channel, PackedStringArray([room_id,request.request_id]))
		# 本地读错、pending、错实例都不是 worker 的最终拒绝。
		if not RequestCodec.response_matches(response,request.binding.room,request.request_id,request.binding):
			if channel.gateway.manager.process_state_for_binding(request.binding) == 0 and channel.gateway.manager.retire_unconfirmed_close(request.binding,request.request_id): channel._closing_requests.erase(room_id)
			continue
		if response.get("ok") == false:
			if channel.gateway.manager.cancel_process_supervision(request.binding,request.request_id): channel._closing_requests.erase(room_id)
			continue
		if not channel.saved_close_receipt(response): continue
		if channel.gateway.manager.closed_binding_for_request(room_id,request.request_id) == request.binding.merged({"request_id":request.request_id}):
			channel._closing_requests.erase(room_id)
		elif channel.gateway.manager.process_state_for_binding(request.binding) == 0 and channel.gateway.manager.release_process_for_binding(request.binding,request.request_id):
			channel._closing_requests.erase(room_id)

static func room_request(channel, room_id:String, action:String) -> Dictionary:
	if action in ["close","close_empty"]:
		poll_room_closes(channel)
		if channel._closing_requests.has(room_id): return {"ok":true,"result":{"status":"pending","request_id":channel._closing_requests[room_id].request_id}}
	if not channel.gateway.manager.rooms.has(room_id) or not channel.gateway.manager.is_ready(room_id): return {"ok":false,"error":"房间不存在或未就绪"}
	var room:Dictionary = channel.gateway.manager.rooms[room_id]
	var ready_path:String = str(room.directory).path_join("ready.json")
	if not FileAccess.file_exists(ready_path): return {"ok":false,"error":"房间就绪报告不可读"}
	var decoded_ready:Dictionary = RequestCodec.parse_object(FileAccess.get_file_as_string(ready_path))
	if not decoded_ready.ok:
		return {"ok":false,"error":"房间就绪报告不可读"}
	if not RequestCodec.ready_matches(decoded_ready.value,room_id,room.pid):
		return {"ok":false,"error":"房间实例不匹配，不提交管理请求"}
	var instance:String = decoded_ready.value.instance
	var root:String = str(room.directory).path_join("control")
	if DirAccess.make_dir_recursive_absolute(root) != OK: return {"ok":false,"error":"无法建立房间管理目录"}
	var requests:Dictionary = {}
	for filename in DirAccess.get_files_at(root):
		for suffix in [".request.json",".response.json"]:
			if filename.ends_with(suffix):
				var existing:String = filename.trim_suffix(suffix)
				if RequestCodec.valid_id(existing): requests[existing] = true
	if requests.size() >= channel.max_room_requests: return {"ok":false,"error":"房间管理请求已达预算，请先清理已完成回执"}
	var id:String = Crypto.new().generate_random_bytes(16).hex_encode()
	var binding:Dictionary = channel.gateway.manager.instance_binding(room_id)
	if action in ["close","close_empty"] and not channel.gateway.manager.hold_process_supervision(room_id,id): return {"ok":false,"error":"无法持有关闭监督；未提交关闭请求"}
	if channel.write_json(root.path_join(id+".request.json"),{"room":room_id,"pid":room.pid,"instance":instance,"authority_host_mode":room.get("authority_host_mode",""),"action":action}) != OK:
		if action in ["close","close_empty"]: channel.gateway.manager.cancel_process_supervision(binding,id)
		return {"ok":false,"error":"无法提交房间管理请求"}
	if action in ["close","close_empty"]: channel._closing_requests[room_id] = {"binding":binding,"request_id":id}
	# 只登记本通道实际提交的 close；落账失败不升级为清理许可，关闭监督继续。
	if action in ["close","close_empty"] and channel._cleanup_ledger != null:
		var registered:Dictionary = channel._cleanup_ledger.register_close(id,binding,root)
		if not registered.ok: print("TEMPORARY_LEDGER registration refused: ",registered.get("error",""))
	var result:Dictionary = {"status":"pending","request_id":id}
	if action == "save": result["saved"] = false
	return {"ok":true,"result":result}

static func room_result(channel, args:PackedStringArray) -> Dictionary:
	if not channel.gateway.manager.rooms.has(args[0]) or not RequestCodec.valid_id(args[1]): return {"ok":false,"error":"房间或请求编号无效"}
	var room:Dictionary = channel.gateway.manager.rooms[args[0]]
	var root:String = str(room.directory).path_join("control")
	var path:String = root.path_join(args[1]+".response.json")
	if not FileAccess.file_exists(path):
		var process_state:int = channel.gateway.manager.process_state_for_binding(channel.gateway.manager.instance_binding(args[0]))
		if process_state != 1: return {"ok":false,"error":"原生句柄不可用或房间已退出，未确认操作成功"}
		return {"ok":true,"result":{"status":"pending"}} if FileAccess.file_exists(root.path_join(args[1]+".request.json")) else {"ok":false,"error":"房间管理请求不存在"}
	var decoded_response:Dictionary = RequestCodec.parse_object(FileAccess.get_file_as_string(path))
	if not decoded_response.ok or decoded_response.value.get("request_id") != args[1]: return {"ok":false,"error":"房间保存回执无效"}
	var response:Dictionary = decoded_response.value
	var binding:Dictionary = channel.gateway.manager.instance_binding(args[0])
	var retired:Dictionary = channel.gateway.manager.retired_binding_for_request(args[0],args[1])
	if not retired.is_empty(): binding = retired
	var closed:Dictionary = channel.gateway.manager.closed_binding_for_request(args[0],args[1])
	if not closed.is_empty():
		if not channel.saved_close_receipt(response): return {"ok":false,"error":"最终关闭回执缺少保存成功证据"}
		binding = closed
	if not RequestCodec.binding_matches(response,args[0],binding): return {"ok":false,"error":"房间保存回执的进程实例不匹配"}
	var request_path:String = root.path_join(args[1]+".request.json")
	if FileAccess.file_exists(request_path):
		var decoded_request:Dictionary = RequestCodec.parse_object(FileAccess.get_file_as_string(request_path))
		if not decoded_request.ok: return {"ok":false,"error":"房间管理请求无效"}
		var request:Dictionary = decoded_request.value
		if not RequestCodec.binding_matches(request,args[0],binding): return {"ok":false,"error":"房间管理请求的进程实例不匹配"}
	return response

## 摘要只为显式消费确认提供绑定，不把结果读取当作确认。
static func room_result_for_admin(channel, args:PackedStringArray) -> Dictionary:
	var response:Dictionary = room_result(channel, args)
	if not channel.saved_close_receipt(response): return response
	var delivered:Dictionary = response.duplicate(true)
	var response_path:String = str(channel.gateway.manager.rooms[args[0]].directory).path_join("control").path_join(args[1]+".response.json")
	delivered["consumption_sha256"] = FileAccess.get_sha256(response_path)
	return delivered

## 显式确认已经消费结果；result 返回/内部泵送本身不授权删除。
static func room_consumed(channel, args:PackedStringArray) -> Dictionary:
	return acknowledge_close_result(channel, PackedStringArray([args[0],args[1]]),args[2],int(Time.get_unix_time_from_system()))

static func acknowledge_close_result(channel, args:PackedStringArray, expected_sha256:String, consumed_at:int) -> Dictionary:
	if channel._cleanup_ledger == null: return {"ok":false,"error":"cleanup_not_configured"}
	if args.size() != 2: return {"ok":false,"error":"invalid_consumption_arguments"}
	var response:Dictionary = room_result(channel, args)
	if not channel.saved_close_receipt(response): return {"ok":false,"error":"save_unconfirmed"}
	var response_path:String = str(channel.gateway.manager.rooms[args[0]].directory).path_join("control").path_join(args[1]+".response.json")
	if expected_sha256.length() != 64 or FileAccess.get_sha256(response_path) != expected_sha256: return {"ok":false,"error":"consumption_digest_mismatch"}
	var closed:Dictionary = channel.gateway.manager.closed_binding_for_request(args[0],args[1])
	return channel._cleanup_ledger.consume_close(args[1],response,closed,consumed_at)

static func room_forget(channel, args:PackedStringArray) -> Dictionary:
	if not channel.gateway.manager.rooms.has(args[0]) or not RequestCodec.valid_id(args[1]): return {"ok":false,"error":"房间或请求编号无效"}
	var root:String = str(channel.gateway.manager.rooms[args[0]].directory).path_join("control")
	if FileAccess.file_exists(root.path_join(args[1]+".request.json")): return {"ok":false,"error":"请求尚未清理完成，不能删除回执"}
	var response_path:String = root.path_join(args[1]+".response.json")
	if not FileAccess.file_exists(response_path): return {"ok":false,"error":"已完成回执不存在"}
	if DirAccess.remove_absolute(response_path) != OK: return {"ok":false,"error":"回执删除失败"}
	channel.gateway.manager._retired_close_bindings.erase(args[1])
	return {"ok":true,"result":"已清理管理回执，对局存档未删除"}
