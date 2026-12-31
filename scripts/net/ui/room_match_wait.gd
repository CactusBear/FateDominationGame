extends Node

## 只随主动退回房间的客户端存在。保留会话轮询，直到权威端切回大厅。
var _sequence := 0
var _error := ""
var _retry: Button
var _watch: Button

func _init() -> void:
	name = "RoomMatchWait"

func _ready() -> void:
	var lobby = get_parent()
	lobby.session.request_completed.connect(_completed)
	lobby.session.request_rejected.connect(_rejected)
	lobby.session.request_associations_invalidated.connect(_invalidated)
	_retry = Button.new()
	_retry.text = "重试结算"
	_retry.theme_type_variation = &"GoldButtonV"
	_retry.pressed.connect(func(): _error = "")
	_retry.hide()
	lobby.get_node("%Ready").get_parent().add_child(_retry)
	_watch = Button.new()
	_watch.text = "继续观战"
	_watch.theme_type_variation = &"GoldButtonV"
	_watch.pressed.connect(_watch_match)
	_retry.get_parent().add_child(_watch)

func _watch_match() -> void:
	var lobby = get_parent()
	if lobby._entering_match or not lobby._can_enter_match(): return
	var state: Dictionary = lobby.session.read_match()
	if state.get("game_over", false): return
	lobby.session.set_meta("resume_spectating", state.observer)
	lobby._entering_match = true
	lobby.call_deferred("_enter_match")

func keep_in_room() -> bool:
	var session = get_parent().session
	if session.view.get("phase") == "playing": return true
	if not session.read_match().is_empty() and session.view.get("phase") == "lobby": return true
	set_process(false)
	_watch.queue_free()
	if session.has_meta("resume_spectating"): session.remove_meta("resume_spectating")
	_retry.queue_free()
	queue_free()
	return false

func _process(_delta: float) -> void:
	var lobby = get_parent()
	var session = lobby.session
	if not keep_in_room() or not session.match_connection_live(): return
	var state: Dictionary = session.read_match()
	var owner: bool = session.view.get("owner") == session.peer_id()
	var finished: bool = state.get("game_over", false)
	_watch.visible = not finished and not state.is_empty()
	_watch.disabled = lobby._entering_match
	var closing: bool = finished and owner and session.view.get("phase") == "playing"
	_retry.visible = closing and not _error.is_empty()
	if _retry.visible:
		lobby.status.text = "结算失败：" + _error
		return
	lobby.status.text = "正在等待本局结束" if not finished else "正在等待房间结算"
	if not closing or _sequence != 0 or not state.get("seq") is int: return
	if session.read_actions().get("management_paused", false): return
	# 房主在淘汰时已离开战板，仍由该房主用最新终局视图完成归档。
	var sent: Error = session.request("match_finished_lobby", {"view_seq":state.seq}, _register)
	if sent != OK: _rejected(_sequence, error_string(sent))

func _register(seq: int) -> void:
	_sequence = seq

func _completed(seq: int, ok: bool, reason: String) -> void:
	if not ok: _rejected(seq, reason)

func _rejected(seq: int, reason: String) -> void:
	if seq != _sequence: return
	_sequence = 0
	_error = reason if not reason.is_empty() else "未能结束本局"

func _invalidated(_generation: int, reason: String) -> void:
	if _sequence != 0: _rejected(_sequence, reason)
