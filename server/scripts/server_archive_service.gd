extends RefCounted

## 专服目录与恢复编排。请求仅含档号/座位；路径来自主管批准的存储根。
const Catalog = preload("res://server/scripts/server_archive_catalog.gd")
const Archive = preload("res://server/scripts/lan_archive_restore.gd")
const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const Keys = preload("res://scripts/net/identity/member_identity_bindings.gd")
const Decode = preload("res://scripts/net/session/recovery_seat_json.gd")
var session
var control
var storage_root:String = ""
var _catalog
var _owner_key:String = ""
var _busy:bool = false

func configure(active_session, active_control, root:String) -> void:
	session = active_session
	control = active_control
	storage_root = Paths.absolute(root)

func receive(actor:int, kind:String, args:Dictionary, trusted:Dictionary, sequence:int) -> void:
	if _busy or session.authority_host_mode != "dedicated" or session.room.phase != "lobby" or session.match_authority.started or not Keys.authorized_owner(session._inheritance_snapshot(),actor,trusted):
		_reply(actor,sequence,{"ok":false,"error":"只有当前认证房主能在空大厅选择授权存档"})
		return
	if kind == "archive_list" and args.is_empty():
		_catalog = Catalog.new(_roots())
		_owner_key = trusted.actor_key
		_reply(actor,sequence,_catalog.list_archives(session._inheritance_snapshot(),actor,trusted).merged({"operation":"list"}))
		return
	if _catalog == null or _owner_key != trusted.actor_key or not args.get("id") is String:
		_reply(actor,sequence,{"ok":false,"error":"请重新获取授权存档列表"})
		return
	if (kind == "archive_inspect" and args.size() != 1) or (kind == "archive_restore" and (args.size() != 3 or not args.get("bindings") is Dictionary or args.get("revision") != session.room.revision)):
		_reply(actor,sequence,{"ok":false,"error":"请求字段或房间版本无效"})
		return
	if kind not in ["archive_inspect","archive_restore"]: return
	var resolved:Dictionary = _catalog.resolve(session._inheritance_snapshot(),actor,trusted,args.id)
	if not resolved.get("ok",false):
		_reply(actor,sequence,{"ok":false,"error":"档号未授权、已失效或文件已更换"})
		return
	var saved:Dictionary = Archive.read_metadata(resolved.directory,resolved.lease)
	var decoded:Dictionary = Decode.decode(saved)
	if not decoded.ok:
		_reply(actor,sequence,{"ok":false,"error":"存档座位声明无效"})
		return
	if kind == "archive_inspect":
		var seats:Dictionary = {}
		for player in decoded.bindings: seats[str(player)] = 0 if decoded.bindings[player] == 0 else 1
		var labels:Array = preload("res://scripts/net/identity/player_registry.gd").public_member_labels(session.room.members,session._member_identities,trusted.profiles)
		var preview:Dictionary = preload("res://scripts/net/identity/archive_player_match.gd").describe(saved,session.room.members,session._member_identities)
		_reply(actor,sequence,{"ok":true,"operation":"inspect","id":args.id,"bindings":seats,"candidates":labels,"preview":preview,"revision":session.room.revision})
		return
	var parsed:Dictionary = preload("res://scripts/match/save_file.gd").read(resolved.directory,Callable(),resolved.lease)
	if not parsed.ok:
		_reply(actor,sequence,{"ok":false,"error":"存档内容不可读取"})
		return
	var selected:Dictionary = _bindings(saved,args.bindings,trusted,parsed.header)
	if selected.is_empty():
		_reply(actor,sequence,{"ok":false,"error":"座位选择与当前在线真人身份不符"})
		return
	_busy = true
	var original:Dictionary = session.room.snapshot().duplicate(true)
	session._restore_in_progress = true
	var snapshot:String = control.restore_snapshot.call(resolved.directory,Crypto.new().generate_random_bytes(16).hex_encode())
	if not resolved.lease.verify_read(): snapshot = ""
	resolved.lease.close_read()
	session._restore_in_progress = false
	if snapshot.is_empty() or session.room.snapshot() != original:
		_busy = false
		_reply(actor,sequence,{"ok":false,"error":"源副本建立失败或房间已改变；原档保留"})
		return
	var previous:Dictionary = session._recovery_bindings
	var previous_kinds:Dictionary = session._recovery_seat_kinds
	session._recovery_bindings = selected
	session._recovery_seat_kinds = decoded.seat_kinds
	var restored:bool = await control.restore_transaction.call(snapshot)
	_busy = false
	if not restored and not session._restore_failed_closed:
		session._recovery_bindings = previous
		session._recovery_seat_kinds = previous_kinds
	_reply(actor,sequence,{"ok":restored,"operation":"restore","error":"" if restored else "恢复失败；原档保留，请房主查看服务端诊断","restored":restored})
	if session._restore_failed_closed: control.shutdown_ready.emit()

func _bindings(saved:Dictionary, requested:Dictionary, trusted:Dictionary, header:Dictionary) -> Dictionary:
	if requested.size() != saved.bindings.size(): return {}
	var result:Dictionary = {}
	for player in saved.bindings:
		var old = saved.bindings[player]
		var member = requested.get(player)
		if not member is int or member < 0: return {}
		if int(old) == 0:
			if member != 0: return {}
		else:
			var expected:String = saved.member_identities.get(str(int(old)),"")
			if member <= 0 or expected.is_empty() or not trusted.profiles.has(expected) or session._member_identities.get(member) != expected: return {}
			if not session.room.members.has(member) or not session.room.members[member].get("connected",false) or session.room.members[member].get("spectator",true): return {}
		result[int(player)] = member
	if not preload("res://scripts/net/session/recovery_seat_bindings.gd").validate(header,result,session.room.members).ok: return {}
	return result

func _roots() -> Array:
	var entries:Array = []
	if storage_root.is_empty() or not Paths.checked(storage_root,storage_root): return []
	for room in DirAccess.get_directories_at(storage_root):
		if not preload("res://server/scripts/server_console_channel.gd").valid_id(room): continue
		var matches:String = storage_root.path_join(room).path_join("matches")
		if not Paths.checked(storage_root,matches) or not DirAccess.dir_exists_absolute(matches): continue
		for filename in DirAccess.get_files_at(matches):
			if filename.get_extension() != "fatesave": continue
			var path:String = matches.path_join(filename)
			if FileAccess.file_exists(path+".restore-pending"): continue
			entries.append({"directory":path,"label":filename})
	return [{"root":storage_root,"archives":entries}]

func _reply(actor:int, sequence:int, result:Dictionary) -> void:
	session._send(actor,{"kind":"archive_result","request_seq":sequence,"result":result})
