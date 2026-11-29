extends Node

## 主菜单的单机恢复组合根。只组装现有宿主/会话/同步器，不执行规则。
const Session = preload("res://scripts/net/session/lobby_session.gd")
const Host = preload("res://scripts/net/session/authority_host_client.gd")
const Archive = preload("res://scripts/net/server/lan_archive_restore.gd")
const LocalSeats = preload("res://scripts/net/session/local_archive_seats.gd")
const ReadGuard = preload("res://scripts/io/archive_read_guard.gd")
const Content = preload("res://scripts/match/save_content.gd")
var session
var error:String = ""
var status:String = ""
var interruption_notice:String = ""
var _source_guard = ReadGuard.new()
var _restore = Archive.new()
var _sync = preload("res://scripts/net/content/room_data_sync.gd").new()
var _synced_revision:int = 0
var _busy:bool = false
var _cancelled:bool = false
var _transferred:bool = false
var _source_data:String = ""
var identity_path:String = "user://net_identity/private.pem"
var storage_root:String = "user://local_resume_rooms"
var cache_root:String = "user://archive_rule_cache"

func _process(delta:float) -> void:
	if session != null and not _transferred: session.poll(delta)

func cancel() -> void:
	_cancelled = true
	if session != null: session.close()

func _exit_tree() -> void:
	if not _transferred: cancel()

func take_session():
	if _transferred or _busy or not error.is_empty() or session == null or session.read_match().is_empty(): return null
	if not _active(): return null
	if not _restore.confirmed_worker_live(session.authority_host):
		error = "恢复进程已退出或无法确认，未进入战板；原档保留"
		return null
	_transferred = true
	_source_guard.close_read()
	set_process(false)
	return session

func _active() -> bool:
	if _cancelled or not is_inside_tree():
		error = "已取消恢复；原存档保留"
		return false
	if session != null and not session.error.is_empty():
		error = session.error
		return false
	return true

func open_archive(source:String) -> bool:
	if _busy or session != null: return false
	_busy = true
	var accepted:bool = await _open_archive(ProjectSettings.globalize_path(source))
	_busy = false
	_source_guard.close_read()
	if not accepted and session != null: session.close()
	return accepted

func _open_archive(source:String) -> bool:
	status = "正在检查存档…"
	await get_tree().process_frame
	if not _active(): return false
	if not Archive.safe_archive(source) or not _source_guard.open_read(source.get_base_dir(),source):
		error = _source_guard.error if not _source_guard.error.is_empty() else "请选择无链接路径的 .fatesave 存档"
		return false
	var parsed:Dictionary = preload("res://scripts/match/save_file.gd").read(source)
	if not parsed.ok:
		error = parsed.error
		return false
	interruption_notice = Archive.interruption_notice(source,parsed.truncated)
	var seats:Dictionary = LocalSeats.bindings(parsed.header,1)
	if not seats.ok:
		error = seats.error
		return false
	var replay = preload("res://scripts/match/match_replay.gd").new()
	var loader = preload("res://scripts/match/match_replay_loader.gd")
	error = loader.format_refusal(replay,parsed.header)
	if not error.is_empty(): return false
	var prepared:Dictionary = loader.preflight(replay,parsed.header,parsed.files,Callable())
	if not prepared.ok:
		error = prepared.error
		return false
	var installed:Dictionary = Content.install(prepared.jsons,cache_root)
	if not installed.ok:
		error = installed.error
		return false
	_source_data = installed.dir
	var modes = JSON.parse_string(FileAccess.get_file_as_string(_source_data.path_join("selection_modes.json")))
	if not modes is Dictionary or not modes.get("modes") is Array or not modes.get("default_mode") is String:
		error = "存档规则缺少大厅启动所需的选人模式声明"
		return false
	var declared_mode:String = ""
	for mode in modes.modes:
		if mode is Dictionary and mode.get("id") is String and mode.id == modes.default_mode: declared_mode = mode.id
	if declared_mode.is_empty():
		error = "存档声明的默认选人模式不存在"
		return false
	# 只用于启动空大厅；恢复直接采用档内阵容，绝不重新运行这个模式。
	var settings:Dictionary = {"selection_mode":declared_mode,"capacity":seats.capacity,"minimum":1,"ai_count":seats.ai_count,"spectator_limit":0}
	session = Session.new()
	if not session.configure_identity(identity_path,"local_player","本机玩家"):
		error = session.error
		return false
	var host = Host.new()
	if not host.configure_deployment_broadcast_confirmation(true):
		error = "本机战板确认能力声明失败"
		return false
	# 对外传输是进程内回环，不创建 LAN/P2P 对外监听。UI 只连 worker 的 localhost。
	var peer = preload("res://scripts/net/transport/loopback_hub.gd").new().create_host()
	status = "正在启动本机对局进程…"
	var started:Error = host.start(session,"本机续局",settings,"p2p",0,"127.0.0.1",peer,storage_root,_source_data)
	if started != OK:
		error = host.error
		host.close()
		return false
	session.authority_host = host
	session.local_solo = true
	while not host._owner_bound or session.data_revision <= 0:
		if not _active(): return false
		await get_tree().process_frame
	if not await _synchronize(): return false
	seats = LocalSeats.bindings(parsed.header,session.peer_id())
	if not seats.ok:
		error = seats.error
		return false
	status = "正在恢复本局…"
	if not await _restore.submit_registered(host,session,source,JSON.parse_string(JSON.stringify(seats.bindings)),"restore_local_solo"):
		error = _restore.error
		return false
	while session.read_match().is_empty():
		if not _active(): return false
		if not _restore.confirmed_worker_live(host):
			error = "恢复进程已退出或无法确认，未取得战局视图；原档保留"
			return false
		if session.data_revision != _synced_revision and not await _synchronize(): return false
		await get_tree().process_frame
	status = "恢复完成"
	return true

func _synchronize() -> bool:
	status = "正在确认存档规则数据…"
	var revision:int = session.data_revision
	var target:String = "user://rooms/local-resume-" + Crypto.new().generate_random_bytes(16).hex_encode()
	_sync.local_roots = [_source_data,LoadHelper.get_data_dir()]
	if not _sync.begin(session,session.room_files,target):
		error = _sync.error
		return false
	while _sync.running:
		if not _active(): return false
		_sync.poll()
		await get_tree().process_frame
	if not _sync.complete or revision != session.data_revision or not session.install_room_assets(target):
		error = _sync.error if not _sync.error.is_empty() else "恢复数据安装未完成或版本发生变化"
		return false
	_synced_revision = revision
	session.request("data_ack",{"revision":revision})
	while session.view.get("data_ready") != true or session.view.get("data_revision") != revision:
		if not _active() or session.data_revision != revision: return false
		await get_tree().process_frame
	return true
