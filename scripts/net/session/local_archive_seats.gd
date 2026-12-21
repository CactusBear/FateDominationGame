extends RefCounted

## 单机选档的显式座位适配，不按昵称或当前顺序猜座位。
const Seats = preload("res://scripts/match/seat_controller.gd")
const SeatBindings = preload("res://scripts/net/session/recovery_seat_bindings.gd")
const SaveFile = preload("res://scripts/match/save_file.gd")

static func bindings(header:Dictionary, member:int) -> Dictionary:
	if member <= 0 or not header.get("players") is Array or not header.get("seat_kinds") is Dictionary:
		return {"ok":false,"error":"存档缺少明确的人机座位"}
	var selected:Dictionary = {}
	var humans:int = 0
	for player in header.players:
		if not player is int: return {"ok":false,"error":"存档玩家编号无效"}
		var kind = header.seat_kinds.get(player)
		if kind == Seats.REMOTE:
			humans += 1
			selected[player] = member
		elif kind == Seats.AI:
			selected[player] = 0
		else:
			return {"ok":false,"error":"存档座位类型不支持本机房间恢复"}
	if humans != 1: return {"ok":false,"error":"单机继续存档要求恰好一个真人座位；多人档请从联机大厅恢复"}
	var checked:Dictionary = SeatBindings.validate(header,selected)
	if not checked.ok: return checked
	return {"ok":true,"bindings":selected,"capacity":selected.size(),"ai_count":selected.size()-1}

## 本机主管经私有 IPC 显式批准无身份单机档；不是远程补身份入口。
## 已带身份的档仍交原密钥门处理，本方法不替换档内身份。
static func approved_state(session, source:String, lease = null) -> Dictionary:
	if session.room.members.size() != 1 or session.room.owner <= 0: return {}
	var actor:int = session.room.owner
	if not session.room.members[actor].get("connected",false) or session.room.members[actor].get("spectator",true): return {}
	var key:String = str(session._member_identities.get(actor,""))
	if key.is_empty(): return {}
	var parsed:Dictionary = SaveFile.read(source, Callable(), lease)
	if not parsed.ok: return {}
	var seats:Dictionary = bindings(parsed.header,actor)
	if not seats.ok: return {}
	var approved_files:Array = []
	var names:Array = parsed.header.get("data",{}).keys()
	names.sort()
	for path in names:
		if not path is String or not preload("res://scripts/match/save_content.gd").is_json(path): continue
		var stored:String = "data/"+path
		if not parsed.files.get(stored) is PackedByteArray: return {}
		approved_files.append({"path":path,"hash":parsed.header.data[path],"size":parsed.files[stored].size()})
	var state:Dictionary = {"identity_binding_required":true,"room":session.room.snapshot(),
		"member_identities":{actor:key},"bindings":seats.bindings,"seat_kinds":parsed.header.seat_kinds,
		"approved_data_snapshot":{"version":session.APPROVED_DATA_SNAPSHOT_VERSION,"revision":session.data_revision,"files":approved_files}}
	# IPC 元数据与既有恢复记录同口径（JSON 的对象键为字符串）。
	return JSON.parse_string(JSON.stringify(state))
