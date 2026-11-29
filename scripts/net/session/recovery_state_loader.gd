extends RefCounted

## 只读取并校验私有恢复文件；不写任何 Session 字段，通过后把解码结果交还调用方写回。
## 错误文字、拒绝条件与顺序与搬出前的 MatchLobbySession.load_recovery_state 完全一致。
const Room = preload("res://scripts/net/session/room_state.gd")
const Seats = preload("res://scripts/net/session/recovery_seat_json.gd")
const MemberBindings = preload("res://scripts/net/identity/member_identity_bindings.gd")
const RoomPassword = preload("res://scripts/net/identity/room_password.gd")
const DataAssembler = preload("res://scripts/net/content/room_data_assembler.gd")

## 批准数据快照：形状与版本严格，空清单只允许 revision=0。
static func decode_approved(value:Variant, version_expected:int, max_file_bytes:int) -> Dictionary:
	if not value is Dictionary or value.size() != 3: return {"ok":false}
	var version:Dictionary = Seats.integer(value.get("version"), version_expected)
	var revision:Dictionary = Seats.integer(value.get("revision"), 2147483646)
	if not version.ok or version.value != version_expected or not revision.ok or not value.get("files") is Array: return {"ok":false}
	var files:Array = []
	for item in value.files:
		if not item is Dictionary or item.size() != 3 or not item.get("path") is String or not item.get("hash") is String: return {"ok":false}
		var size:Dictionary = Seats.integer(item.get("size"), max_file_bytes)
		if not size.ok: return {"ok":false}
		files.append({"path":item.path, "hash":item.hash, "size":size.value})
	# 未批准的初始大厅明确 revision=0、files=[]；不能让该表示恢复活动对局。
	if files.is_empty():
		if revision.value != 0: return {"ok":false}
	elif revision.value <= 0 or not DataAssembler.new().validate(files, max_file_bytes): return {"ok":false}
	return {"ok":true, "snapshot":{"version":version.value, "revision":revision.value, "files":files}}

## 返回 {ok, error, ...解码字段}；error 为空串表示静默拒绝（与原函数一致）。
## limits：{schema, snapshot_version, max_file_bytes, identity_binding_required}。
static func read(path:String, limits:Dictionary) -> Dictionary:
	if not FileAccess.file_exists(path): return {"ok":false, "error":""}
	var state = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not state is Dictionary or not state.get("room") is Dictionary: return {"ok":false, "error":""}
	# 旧格式没有批准快照；不能猜 data_revision、room_files 或 provider 的含义。
	var schema:Dictionary = Seats.integer(state.get("recovery_schema_version"), limits.schema)
	if not schema.ok or schema.value != limits.schema:
		return {"ok":false, "error":"恢复文件格式不兼容，拒绝猜测旧字段"}
	var approved:Dictionary = decode_approved(state.get("approved_data_snapshot"), limits.snapshot_version, limits.max_file_bytes)
	if not approved.ok:
		return {"ok":false, "error":"恢复文件缺少有效的已批准数据清单快照"}
	if not state.get("management_paused", false) is bool: return {"ok":false, "error":""}
	if not RoomPassword.valid_state(state.get("room_password", {})): return {"ok":false, "error":""}
	var saved:Dictionary = state.room
	var decoded_revision:Dictionary = Seats.integer(state.get("data_revision"), 2147483646)
	if not decoded_revision.ok or approved.snapshot.revision != decoded_revision.value:
		return {"ok":false, "error":"批准清单快照版本与数据版本不一致"}
	if saved.get("phase") in ["playing", "restoring"] and approved.snapshot.files.is_empty():
		return {"ok":false, "error":"活动恢复缺少已采用数据"}
	for key in ["owner", "revision"]:
		var number = saved.get(key)
		if not (number is int or number is float) or not is_finite(float(number)) or number < 0 or number > 2147483647 or floor(float(number)) != number: return {"ok":false, "error":""}
	if not saved.get("settings") is Dictionary: return {"ok":false, "error":""}
	var decoded_settings:Dictionary = Room.decode_json_settings(saved.settings)
	if not decoded_settings.ok: return {"ok":false, "error":decoded_settings.error}
	saved.settings = decoded_settings.settings
	if not saved.get("members") is Dictionary or saved.get("phase") not in ["lobby", "selecting", "playing", "restoring"]: return {"ok":false, "error":""}
	for raw_id in saved.members:
		if not str(raw_id).is_valid_int() or int(raw_id) <= 0 or int(raw_id) > 2147483647: return {"ok":false, "error":""}
		var member = saved.members[raw_id]
		if not member is Dictionary or not member.get("name") is String or not member.get("spectator") is bool: return {"ok":false, "error":""}
	if int(saved.owner) > 0 and not saved.members.has(str(int(saved.owner))): return {"ok":false, "error":""}
	var decoded_seats:Dictionary = Seats.decode(state)
	if not decoded_seats.ok: return {"ok":false, "error":decoded_seats.error}
	for field in ["resume_hashes", "resume_previous"]:
		if not state.get(field) is Dictionary: return {"ok":false, "error":""}
		for raw_id in state[field]:
			if not str(raw_id).is_valid_int(): return {"ok":false, "error":""}
			if not state[field][raw_id] is String: return {"ok":false, "error":""}
	if not MemberBindings.valid_state(state, limits.identity_binding_required):
		return {"ok":false, "error":"恢复文件缺少或包含无效成员密钥绑定，拒绝覆盖既有状态"}
	return {"ok":true, "error":"", "state":state, "saved":saved, "approved":approved, "decoded_seats":decoded_seats, "data_revision":decoded_revision.value}
