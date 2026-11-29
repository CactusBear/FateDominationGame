extends "res://scripts/net/identity/identity_inheritance_panel.gd"

signal restore_selected(source:String, selected:Dictionary)
const Archive = preload("res://scripts/net/server/lan_archive_restore.gd")
const Paths = preload("res://scripts/net/server/recovery_path_safety.gd")
const Decode = preload("res://scripts/net/session/recovery_seat_json.gd")
var _source:String = ""
var _saved_bindings:Dictionary = {}
var _selected:Dictionary = {}
var _context:Dictionary = {}
var _server_rows:Array = []
var _saved:Dictionary = {}
var _automatic := false
var _interruption_notice := ""
var submission_generation := 0
@onready var seats:OptionButton = $Content/Seats

func _ready() -> void:
	super._ready()
	seats.item_selected.connect(_seat_selected)

static func can_restore(active_session) -> bool:
	if active_session == null or not active_session.transport.is_connected_to_host(): return false
	if active_session.authority_host == null:
		if active_session.server_room_id.is_empty() or not active_session.identity_authenticated: return false
	elif not active_session.authority_host._identity_bridge.confirmed: return false
	var view:Dictionary = active_session.view
	if view.get("owner") != active_session.peer_id() or view.get("phase") != "lobby": return false
	for member in view.get("members", []):
		if member.id == view.owner:
			return member.get("connected") == true and member.get("spectator") == false
	return false

func open_archive(active_session, source:String) -> String:
	close_panel()
	if not can_restore(active_session) or active_session.authority_host == null: return "只有本机当前认证房主可在大厅手选恢复"
	var local:String = ProjectSettings.globalize_path(source)
	if not Archive.safe_archive(local):
		return "选中的不是本机 .fatesave 存档文件，或路径不安全；拒绝恢复"
	var inspection:Dictionary = Archive.inspect_metadata(local)
	var saved:Dictionary = inspection.saved
	if saved.is_empty(): return "选中档缺少恢复身份记录或已损坏；拒绝恢复，不从其他房间补元数据"
	if not InputModel.Rules.valid_state(saved, true): return "选中档认证座位元数据缺失或无效；拒绝恢复"
	var decoded:Dictionary = Decode.decode(saved)
	if not decoded.ok or decoded.bindings.is_empty(): return "选中档座位声明无效或为空；拒绝恢复"
	_session = active_session
	_source = local
	_interruption_notice = Archive.interruption_notice(local,inspection.truncated)
	_saved_bindings = saved.bindings.duplicate()
	_context = _session.view.duplicate(true)
	_revision = int(_context.get("revision", -1))
	_saved = saved
	_automatic = true
	_query_candidates()
	popup_centered()
	return ""

func open_server_archive(active_session, model:Dictionary) -> String:
	close_panel()
	if not can_restore(active_session) or active_session.authority_host != null or not model.get("id") is String or not model.get("bindings") is Dictionary or not model.get("candidates") is Array or model.get("revision") != active_session.view.get("revision"): return "服务器选档状态已改变，请刷新"
	_session = active_session
	_source = model.id
	_saved_bindings = model.bindings.duplicate()
	_server_rows = model.candidates.duplicate(true)
	_context = _session.view.duplicate(true)
	_revision = int(model.revision)
	if model.get("preview") is Dictionary:
		_automatic = true
		_show_preview(model.preview)
		popup_centered()
		return ""
	$Content/Help.text = "此服务器需要逐位选择原来的玩家。"
	seats.show()
	for player in _saved_bindings:
		if not player is String or not player.is_valid_int() or not _saved_bindings[player] is int:
			close_panel()
			return "服务器座位投影无效"
		if _saved_bindings[player] != 0:
			seats.add_item("座位 "+player)
			seats.set_item_metadata(seats.item_count-1,player)
	_apply_candidates(_server_rows)
	if seats.item_count > 0: _seat_selected(0)
	popup_centered()
	return ""

func close_panel() -> void:
	submission_generation += 1
	super.close_panel()
	_source = ""
	_saved_bindings.clear()
	_selected.clear()
	_context.clear()
	_server_rows.clear()
	_saved = {}
	_automatic = false
	_interruption_notice = ""
	if is_node_ready(): seats.clear()

func refresh_context() -> void:
	if _session == null or not visible: return
	if not can_restore(_session):
		close_panel()
		return
	if _session.view != _context:
		_context = _session.view.duplicate(true)
		_revision = int(_context.get("revision", -1))
		_query_candidates()
		if not _automatic: feedback.text = "房间里的玩家变了，请重新选择。"

func _query_candidates() -> void:
	if _session == null or _submit_pending: return
	if _session.authority_host == null:
		_selected.clear()
		$Content/Buttons/Confirm.disabled = true
		feedback.text = "正在核对房间里的玩家……"
		_session.request("archive_inspect",{"id":_source})
		return
	_show_preview(_session.authority_host.archive_player_preview(_saved))

func _show_preview(plan:Dictionary) -> void:
	seats.hide()
	$Content/Target.text = "存档中的玩家"
	$Content/Help.text = (_interruption_notice + "。\n" if not _interruption_notice.is_empty() else "") + "请让上次一起玩的朋友用原来的身份加入本房间。"
	candidates.clear()
	_selected.clear()
	$Content/Buttons/Confirm.disabled = true
	if not plan.get("rows") is Array or not plan.get("bindings") is Dictionary or not plan.get("missing") is Array:
		feedback.text = "还没有取得玩家名单，请稍后重试。"
		return
	for label in plan.rows:
		candidates.add_item(str(label)); candidates.set_item_selectable(candidates.item_count-1,false)
	if plan.get("complete") != true or plan.bindings.size() != _saved_bindings.size():
		feedback.text = "等待加入：" + "、".join(plan.missing)
		return
	_selected = plan.bindings.duplicate()
	feedback.text = "玩家已到齐，可以继续上次的对局。"
	$Content/Buttons/Confirm.disabled = false

func _apply_candidates(rows:Array) -> void:
	_context = _session.view.duplicate(true)
	_revision = int(_context.get("revision", -1))
	_clear_candidates()
	_selected.clear()
	for index in range(seats.item_count):
		seats.set_item_text(index, "座位 " + str(seats.get_item_metadata(index)) + " · 待指定")
	for player in _saved_bindings:
		if int(_saved_bindings[player]) == 0: _selected[player] = 0
	# 复用本机认证桥的公开投影，只接收标签与成员号，不接收身份键。
	if not _input.accept({"revision":_revision, "request_floor":0, "candidates":rows}):
		feedback.text = "当前房间公开成员列表无效，拒绝恢复"
		return
	for row in _input.candidates:
		candidates.add_item(row.label)
		candidates.set_item_metadata(candidates.item_count - 1, row.member_id)
	$Content/Buttons/Refresh.disabled = false
	$Content/Buttons/Confirm.disabled = not _complete()
	feedback.text = "逐个座位选择在线玩家；刷新会清空真人映射，密钥校验由权威执行"

func _seat_selected(_index:int) -> void:
	candidates.deselect_all()
	if seats.selected < 0: return
	var player:String = str(seats.get_item_metadata(seats.selected))
	$Content/Target.text = seats.get_item_text(seats.selected)
	feedback.text = "此座位已指定，可重新选择" if _selected.has(player) else "此座位尚未指定，请点击候选玩家"

func _select_candidate(index:int) -> void:
	if _session == null or _session.view != _context:
		refresh_context()
		return
	refresh_context()
	if _session == null or _submit_pending or index < 0 or index >= candidates.item_count or seats.selected < 0: return
	var player:String = str(seats.get_item_metadata(seats.selected))
	var member:int = int(candidates.get_item_metadata(index))
	for other in _selected:
		if other != player and _selected[other] == member:
			feedback.text = "该玩家已被指定到其他座位，不能重复占座"
			return
	if not _input.select_member(member): return
	_selected[player] = member
	seats.set_item_text(seats.selected, "座位 " + player + " · " + candidates.get_item_text(index))
	$Content/Target.text = seats.get_item_text(seats.selected)
	feedback.text = "已指定：" + candidates.get_item_text(index)
	$Content/Buttons/Confirm.disabled = not _complete()

func _complete() -> bool:
	return (_automatic or _input.revision == _revision) and not _saved_bindings.is_empty() and _selected.size() == _saved_bindings.size()

func _submit() -> void:
	if _session == null or _session.view != _context:
		refresh_context()
		return
	refresh_context()
	if _session == null or _submit_pending or not _complete(): return
	_submit_pending = true
	$Content/Buttons/Confirm.disabled = true
	$Content/Buttons/Refresh.disabled = true
	feedback.text = "正在读取存档，请稍候……"
	restore_selected.emit(_source, _selected.duplicate())

func restore_finished() -> void:
	close_panel()
