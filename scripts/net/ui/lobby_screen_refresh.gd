extends RefCounted

## LobbyScreen 的视图刷新逻辑，单独拆出以保持联机入口文件可维护。
const Forms = preload("res://scripts/net/ui/lobby_screen_forms.gd")

static func match_content_ready(s) -> bool:
	if s.session._host: return true
	var revision: int = s.session.data_revision
	if s.session.view.get("data_revision", -1) != revision: return false
	if revision == 0: return true
	if s.approved_revision() != revision or not s.session._assets.is_installed(): return false
	# 已安装的恢复会话不会在当前大厅再次下载。
	return s._sync_revision != revision or s._synced_revision == revision

static func poll_content_sync(s) -> void:
	var sync = s._data_sync
	var revision: int = s.approved_revision()
	var eligible_phase: bool = s.session.view.get("phase") in ["lobby", "restoring", "selecting", "playing"]
	if not sync.running and not s.session._host and revision > 0 and s._sync_revision != revision and eligible_phase:
		if not s.session.room_files.is_empty() and not s.session._assets.is_installed() and s.session.transport.is_connected_to_host():
			s._sync_data()
	if not sync.running: return
	var syncing_revision: int = s._sync_revision
	sync.poll()
	if sync.running:
		s.status.text = "正在同步房间数据：%d / %d" % [sync.completed_files, s.session.room_files.size()]
		return
	if sync.complete and sync.install_and_confirm() and s.approved_revision() == syncing_revision:
		s._synced_revision = syncing_revision
	elif sync.error.is_empty():
		sync.error = s.session.error if not s.session.error.is_empty() else "内容安装未完成或房间版本已改变，请重新下载"
	s._refresh()

func refresh(s) -> void:
	s._refresh_advanced()
	Forms.persist_authenticated_identity(s)
	var server_lines:PackedStringArray = []
	for key in ["server_name", "motd"]:
		var text:String = s.session.server_info.get(key, "")
		if not text.is_empty(): server_lines.append(text)
	s.get_node("%ServerInfo").text = "\n".join(server_lines)
	s.get_node("%ServerInfo").tooltip_text = s.get_node("%ServerInfo").text
	s.get_node("%ServerInfo").visible = not server_lines.is_empty()
	var p2p_host:bool = s.session.authority_host != null and s.session.connection_driver == s._p2p
	s.get_node("%P2P/Buttons/Invite").disabled = not p2p_host
	s.get_node("%P2P/Buttons/Apply").disabled = not p2p_host
	if s._data_sync.running and s._sync_revision != s.approved_revision():
		s._data_sync.cancel()
	s.get_node("%Sync").disabled = s.session.view.is_empty() or s.session._host or s.approved_revision() <= 0 or s._data_sync.running or s._synced_revision == s.session.data_revision
	var members:ItemList = s.get_node("%Members")
	members.clear()
	var view:Dictionary = s.session.view
	var authority_mode:String = str(view.get("authority_host_mode", ""))
	var is_dedicated_authority:bool = authority_mode == "dedicated"
	if not view.is_empty(): s.ai.max_value = maxi(0, int(view.get("settings", {}).get("capacity", 0)) - 1)
	if is_dedicated_authority and s.get_node("%Protocol/NetworkMode").selected != 1:
		s.get_node("%Protocol/NetworkMode").select(1)
		s._network_mode_changed(1)
	s._owner = not view.is_empty() and view.get("owner") == s.session.peer_id()
	s.game_modes.refresh(s)
	s.get_node("%Sync").visible = not s._owner or not s._data_sync.error.is_empty()
	s.get_node("%Sync").text = "重试准备本局内容" if s._owner else "下载本局内容"
	s.get_node("%RoomPassword/Apply").disabled = not s._owner or view.get("phase") != "lobby"
	s.get_node("%RoomPassword/State").text = "已设置密码" if view.get("password_required", false) else "无密码"
	s.get_node("%Archives").visible = view.is_empty() or (s._owner and view.get("phase") == "lobby")
	s.get_node("%Archives/Restore").disabled = not s.get_node("RestoreSeatPanel").can_restore(s.session) or s.get_node("RoomDataPanel")._preparing or s.get_node("RoomDataPanel")._validation.running or s._data_sync.running
	s.get_node("%Archives/Path").tooltip_text = ProjectSettings.globalize_path(s.session.archive_root)
	if not s.session.server_room_id.is_empty(): s.get_node("%Protocol/RoomID").text = s.session.server_room_code
	s.get_node("%Data").disabled = view.get("phase") != "lobby" or (s.session._host and not s._owner)
	s.get_node("%Data").text = "本局内容" if s.session._host or (view.get("dedicated", false) and s._owner) else "分享我的内容"
	var local_can_ready := false
	for member in view.get("members", []):
		var state := "已准备" if member.ready else "未准备"
		if not member.spectator and not member.get("data_synced", false): state = "未下载本局内容"
		if not member.connected: state = "已掉线"
		var role:String = "观战" if member.spectator else "玩家"
		if member.id == view.owner: role = "房主"
		members.add_item("%s  %s  %s" % [member.name, role, state])
		members.set_item_metadata(members.item_count - 1, member.id)
		if member.id == s._selected_member: members.select(members.item_count - 1)
		if member.id == s.session.peer_id():
			s._ready_state = member.ready
			local_can_ready = member.connected and not member.spectator
	var count:int = int(view.get("settings", {}).get("ai_count", 0))
	for i in range(count):
		members.add_item("AI %d" % (i + 1))
		members.set_item_metadata(members.item_count - 1, 0)
	if view.get("phase") == "restoring":
		s.status.text = "存档已读取，正在准备本局内容。" if not s._local_content_ready() else ("请点击准备；所有参战玩家准备后进入对局。" if local_can_ready and not s._ready_state else "正在等待参战玩家准备。")
	s.get_node("%Ready").disabled = not local_can_ready or view.get("phase") not in ["lobby", "restoring"] or (not s._ready_state and not s._local_content_ready())
	s.get_node("%Ready").tooltip_text = s._start_block_reason() if not s._local_content_ready() else ""
	s.get_node("%Ready").text = "取消准备" if s._ready_state else "准备"
	s.mode.disabled = not view.is_empty()
	s.ai.editable = view.is_empty() or (s._owner and view.get("phase") == "lobby")
	if not view.is_empty(): s.ai.set_value_no_signal(count)
	s._refresh_guard_config(view)
	s.get_node("%Start").disabled = not s._owner or not view.get("can_start", false)
	s.get_node("%Start").tooltip_text = s._start_block_reason()
	if view.get("phase") == "lobby":
		s.status.text = "已连接房间 · 你拥有房间管理权" if s._owner else "已连接房间 · 等待房主开始选人"
		if s.session._host and s.session.require_room_data and s.session._rules_revision != s.session.data_revision: s.status.text = "请打开房间数据，选择条目并校验应用"
		elif s.session._host and s.session.require_room_data and s.session.data_revision == 0: s.status.text = "请打开房间数据，选择条目并校验应用"
	s._update_management()
	var selection:Dictionary = s.session.selection_view
	s.get_node("%Selection").visible = not selection.is_empty()
	var picker:OptionButton = s.get_node("%Selection/Master")
	picker.clear()
	for item in selection.get("choices", []):
		picker.add_item(item.label)
		picker.set_item_metadata(picker.item_count - 1, item)
	s.get_node("%Selection/Choose").disabled = picker.item_count == 0
	if selection.get("complete", false): s.status.text = "御主选择完成，从者已抽取。抽取结果不公示。"
	if s._data_sync.running:
		s.status.text = "正在同步房间数据：%d / %d" % [s._data_sync.completed_files, s.session.room_files.size()]
	elif s.session.data_revision > 0 and not s.session._host:
		if s._sync_revision == s.session.data_revision and not s._data_sync.error.is_empty():
			s.status.text = s._start_block_reason()
		else:
			s.status.text = "房间数据同步完成" if match_content_ready(s) else "房间数据已更新，正在等待同步"
	if view.get("phase") == "lobby": s.status.text = s._start_block_reason()
	s.get_node("%BeginMatch").disabled = not s._owner or not selection.get("ready", false) or view.get("phase") != "selecting" or not view.get("data_ready", true)
	if is_instance_valid(s._selection_flow): s._selection_flow.sync(view, selection, s.session.peer_id(), s._owner, s._entering_match or not view.get("data_ready", true))
	s._refresh_reconnect()
	s._refresh_signal_status()
	if not s.session.lan_restore_result.is_empty(): s.status.text = s.session.lan_restore_result
	var wait = s.get_node_or_null("RoomMatchWait")
	if wait != null and wait.keep_in_room(): return
	if not s._entering_match and s._can_enter_match():
		s._entering_match = true
		s.call_deferred("_enter_match")
