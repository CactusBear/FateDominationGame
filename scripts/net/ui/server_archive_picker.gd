extends Node

## 专服列档展示，仅使用服务端签发 ID；复用大厅同一座位选择面板。
var _lobby
var _session
var _panel
var _dialog:ConfirmationDialog
var _list:ItemList

func configure(lobby, session, panel) -> void:
	_lobby = lobby
	_session = session
	_panel = panel
	_session.archive_result_received.connect(_received)

func open_list() -> void:
	_lobby.status.text = "正在读取服务器授权存档列表…"
	_session.request("archive_list",{})

func _received(result:Dictionary) -> void:
	if not result.get("ok",false):
		_lobby.status.text = str(result.get("error","存档请求被拒绝"))
		_panel.request_failed()
		return
	match result.get("operation",""):
		"list":
			if not result.get("archives") is Array: return
			if _dialog == null:
				_dialog = ConfirmationDialog.new()
				_dialog.title = "服务器存档"
				_dialog.get_ok_button().text = "打开存档"
				_list = ItemList.new()
				_list.custom_minimum_size = Vector2(640,360)
				_dialog.add_child(_list)
				add_child(_dialog)
				_dialog.confirmed.connect(_choose)
			_list.clear()
			for row in result.archives:
				if not row is Dictionary or not row.get("id") is String or not row.get("label") is String: continue
				_list.add_item(row.label)
				_list.set_item_metadata(_list.item_count-1,row.id)
			if _list.item_count > 0: _list.select(0)
			_dialog.get_ok_button().disabled = _list.item_count == 0
			_lobby.status.text = "没有可供此房间恢复的服务器存档。" if _list.item_count == 0 else "请选择要继续的对局。"
			_dialog.popup_centered()
		"inspect":
			var reason:String = _panel.open_server_archive(_session,result)
			if not reason.is_empty(): _lobby.status.text = reason
		"restore":
			_panel.restore_finished()
			_lobby.status.text = "已恢复，等待所有玩家确认数据"
			_lobby._sync_data()

func _choose() -> void:
	var selected:PackedInt32Array = _list.get_selected_items()
	if selected.is_empty(): return
	_session.request("archive_inspect",{"id":str(_list.get_item_metadata(selected[0]))})

func submit_selected(source:String, selected:Dictionary) -> void:
	var data_panel = _lobby.get_node("RoomDataPanel")
	if data_panel._preparing or data_panel._validation.running:
		_lobby.status.text = "请先完成或取消当前内容检验，再继续上次对局。"
		_panel.restore_finished()
		return
	if _lobby._data_sync.running or _awaiting_own_data_ack():
		var generation:int = _panel.submission_generation
		var members:Array = _session.view.get("members",[]).map(func(member): return [member.id,member.get("connected"),member.get("spectator")])
		_panel.feedback.text = "正在准备房间内容，完成后会自动读取存档。"
		var ack_started := -1
		while _lobby._data_sync.running or _awaiting_own_data_ack():
			if not _lobby._data_sync.running:
				if ack_started < 0: ack_started = Time.get_ticks_msec()
				elif Time.get_ticks_msec()-ack_started > _lobby._data_sync.timeout_seconds*1000:
					_lobby.status.text = "房间没有确认内容已准备好，请检查连接后再试。"
					_panel.restore_finished()
					return
			await get_tree().process_frame
			if not is_instance_valid(_panel) or _panel.submission_generation != generation or not _panel.visible: return
			var current:Array = _session.view.get("members",[]).map(func(member): return [member.id,member.get("connected"),member.get("spectator")])
			if current != members or not _panel.can_restore(_session):
				_lobby.status.text = "房间里的玩家有变化，请重新打开存档。"
				_panel.restore_finished()
				return
	if not _panel.can_restore(_session) or selected.is_empty():
		_lobby.status.text = "房间里的玩家有变化，请重新打开存档。"
		_panel.restore_finished()
		return
	if not _lobby._declare_broadcast_ui():
		_panel.restore_finished()
		return
	_lobby.status.text = "正在读取这场对局……"
	if _session.authority_host == null:
		if _session.request("archive_restore",{"id":source,"bindings":selected,"revision":int(_session.view.get("revision",-1))}) != OK:
			_panel.restore_finished()
			_lobby.status.text = "没有连上服务器，请检查连接后重新打开存档。"
		return
	var restored:bool = await _session.authority_host.restore_local_match(source,selected)
	_lobby.status.text = "存档已恢复并另存，等待客机完成数据同步" if restored else _session.error
	_panel.restore_finished()
	if restored: _lobby._sync_data()

func _awaiting_own_data_ack() -> bool:
	if _session.data_revision <= 0 or _lobby._synced_revision != _session.data_revision: return false
	for member in _session.view.get("members", []):
		if member.id == _session.peer_id(): return not member.get("data_synced",false)
	return false

func _exit_tree() -> void:
	if _session != null and _session.archive_result_received.is_connected(_received):
		_session.archive_result_received.disconnect(_received)
