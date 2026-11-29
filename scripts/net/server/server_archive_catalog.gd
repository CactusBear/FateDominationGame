extends RefCounted

# 仅服务端组合根调用：roots/archives/label 均来自可信存储登记；
# state/trusted 是每次由网关重建的当前房间与认证上下文，不是客户端参数。
# 本模块不认证签名、不恢复对局，也不替代恢复入口的身份/座位/数据门。
# resolve 返回的 lease 必须持有至恢复源复制完成，禁止把它序列化给客户端。
const Bindings = preload("res://scripts/net/identity/member_identity_bindings.gd")
const Paths = preload("res://scripts/net/server/recovery_path_safety.gd")
const Archive = preload("res://scripts/net/server/lan_archive_restore.gd")
const ReadGuard = preload("res://scripts/io/archive_read_guard.gd")

var _roots:Array = []
var _issued:Dictionary = {}
var _diagnostics:Array = []

func _init(roots:Array) -> void:
	_roots = roots.duplicate(true)

# 仅供服务端管理观察，禁止送到客户端；他人档案不产生归属原因。
func diagnostics() -> Array:
	return _diagnostics.duplicate(true)

func list_archives(state:Dictionary, actor:int, trusted:Dictionary) -> Dictionary:
	if not Bindings.authorized_owner(state,actor,trusted): return {"ok":false,"archives":[]}
	_issued.clear()
	_diagnostics.clear()
	var rows:Array = []
	for group in _roots:
		if not group is Dictionary or not group.get("root") is String or not group.get("archives") is Array: continue
		for entry in group.archives:
			if not entry is Dictionary or not entry.get("directory") is String or not entry.get("label") is String: continue
			var examined:Dictionary = _inspect(group.root,entry.directory)
			if not examined.get("ok",false):
				_diagnostics.append({"directory":entry.directory,"code":examined.get("code","invalid_archive")})
				continue
			if examined.owner_key != trusted.actor_key: continue
			var id:String = Crypto.new().generate_random_bytes(32).hex_encode()
			if id.length() != 64 or _issued.has(id): continue
			_issued[id] = {"root":group.root,"directory":entry.directory,"owner_key":examined.owner_key,"archive_hash":examined.archive_hash,"identity":examined.identity}
			var notice := Archive.interruption_notice(entry.directory,examined.truncated)
			rows.append({"id":id,"label":entry.label + ("（" + notice + "）" if not notice.is_empty() else "")})
	return {"ok":true,"archives":rows}

func resolve(state:Dictionary, actor:int, trusted:Dictionary, id:String) -> Dictionary:
	if not Bindings.authorized_owner(state,actor,trusted) or not _issued.has(id): return {"ok":false}
	var issued:Dictionary = _issued[id]
	if trusted.actor_key != issued.owner_key: return {"ok":false}
	var examined:Dictionary = _inspect(issued.root,issued.directory,issued.identity)
	if not examined.get("ok",false) or examined.owner_key != issued.owner_key or examined.archive_hash != issued.archive_hash: return {"ok":false}
	return {"ok":true,"directory":issued.directory,"lease":examined.lease}

func _inspect(root:String, directory:String, expected_identity:String = "") -> Dictionary:
	# directory 字段沿用登记口径，现在指一个 .fatesave 存档文件（D90.19-35）。
	if not root.is_absolute_path() or not Archive.safe_archive(directory) or not Paths.checked(root,directory): return {"ok":false,"code":"unsafe_archive"}
	var lease = ReadGuard.new()
	if not lease.open_read(root,directory,expected_identity): return {"ok":false,"code":"protected_read_refused"}
	var inspected:Dictionary = Archive.inspect_metadata(directory)
	var saved:Dictionary = inspected.saved
	if saved.is_empty(): return {"ok":false,"code":"missing_metadata"}
	if not Bindings.valid_state(saved,true) or not saved.get("bindings") is Dictionary or not saved.get("seat_kinds") is Dictionary or not Bindings.valid_counter(saved.room.get("owner")) or saved.room.owner <= 0: return {"ok":false,"code":"invalid_metadata"}
	if not preload("res://scripts/net/session/recovery_seat_json.gd").decode(saved).get("ok",false): return {"ok":false,"code":"invalid_metadata"}
	var owner_key:String = saved.member_identities.get(str(int(saved.room.owner)),"")
	if owner_key.is_empty(): return {"ok":false,"code":"invalid_metadata"}
	var archive_hash:String = FileAccess.get_sha256(directory)
	if archive_hash.is_empty(): return {"ok":false,"code":"unreadable_archive"}
	return {"ok":true,"owner_key":owner_key,"archive_hash":archive_hash,"identity":lease.identity,"lease":lease,"truncated":inspected.truncated}
