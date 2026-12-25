extends RefCounted


static func maintain_restore_transport(s) -> bool:
	if not s._host or s._restore_failed_closed or not s._restore_in_progress or s._restore_cancelled: return false
	if not s.transport.is_connected_to_host():
		s._restore_cancelled = true
		s._restore_checkpoint_reason = "恢复期间原生连接已断开，原子恢复不可用"
		restore_trace(s, "transport_unavailable")
		return false
	s.transport.keep_alive()
	if not s.transport.is_connected_to_host():
		s._restore_cancelled = true
		s._restore_checkpoint_reason = "恢复维护后原生连接已断开，原子恢复不可用"
		restore_trace(s, "transport_unavailable_after_poll")
		return false
	return s._host and s._restore_in_progress and not s._restore_failed_closed and not s._restore_cancelled


static func restore_checkpoint(s, original_room, original_snapshot:Dictionary) -> bool:
	s._restore_trace_poll += 1
	var before:bool = s.room == original_room and s._host and s.room.snapshot() == original_snapshot
	if not before:
		s._restore_checkpoint_reason = "恢复连接已取消或断开，原子恢复不可用" if s._restore_cancelled else "恢复期间房间已变化，原子恢复不可用"
		restore_trace(s, "checkpoint_before_reject")
		return false
	var maintained:bool = maintain_restore_transport(s)
	var after:bool = s.room == original_room and s._host and s.room.snapshot() == original_snapshot
	if not maintained or not after:
		if s._restore_checkpoint_reason.is_empty(): s._restore_checkpoint_reason = "恢复连接已取消或断开，原子恢复不可用" if s._restore_cancelled else "恢复维护期间房间已变化，原子恢复不可用"
	if not maintained or not after or s._restore_trace_poll % 1000 == 1:
		restore_trace(s, "maintenance_poll", {"maintained":maintained,"same_snapshot":after,"poll":s._restore_trace_poll})
	return maintained and after


static func restore_trace(s, event:String, extra:Dictionary = {}) -> void:
	if OS.get_environment("FD_RESTORE_TRANSACTION_TRACE") != "1": return
	var current:Dictionary = s.room.snapshot()
	var paths:Array = []
	for field in ["owner","phase","revision","settings","members"]:
		if s._restore_trace_snapshot.has(field) and current.get(field) != s._restore_trace_snapshot[field]:
			if field in ["settings","members"]:
				for key in current[field]:
					if not s._restore_trace_snapshot[field].has(key) or current[field][key] != s._restore_trace_snapshot[field][key]:
						if field == "members" and s._restore_trace_snapshot[field].has(key):
							var known_changes:int = paths.size()
							for member_field in ["name","spectator","ready","connected"]:
								if current[field][key].get(member_field) != s._restore_trace_snapshot[field][key].get(member_field): paths.append("members/%s/%s" % [key,member_field])
							if paths.size() == known_changes: paths.append("members/%s/unknown_field" % key)
						elif field == "settings": paths.append("settings/" + (str(key) if key in ["capacity","minimum","ai_count","selection_mode","spectator_limit","runtime_guard","random_sim_enabled","random_sim_budget_sec"] else "unknown_field"))
						else: paths.append(field + "/" + str(key))
				for key in s._restore_trace_snapshot[field]:
					if not current[field].has(key): paths.append(field + "/" + str(key))
			else: paths.append(field)
	var online:Array = []
	for member in s.room.members: online.append({"member":member,"connected":s.room.members[member].get("connected"),"ready":s.room.members[member].get("ready")})
	var state:Dictionary = {"pid":OS.get_process_id(),"transaction":s._restore_trace_id,"ticks_usec":Time.get_ticks_usec(),"event":event,"owner":s.room.owner,"phase":s.room.phase,"revision":s.room.revision,"members":online,"changed_paths":paths,"host":s._host,"in_progress":s._restore_in_progress,"cancelled":s._restore_cancelled,"failed_closed":s._restore_failed_closed,"transport_connected":s.transport.is_connected_to_host(),"checkpoint_reason":s._restore_checkpoint_reason}
	state.merge(extra)
	print("RESTORE_TRANSACTION ", JSON.stringify(state))


static func trusted_absent_broadcast_seats(s, authority) -> Array:
	var seats: Array = []
	for seat in authority.absent_broadcast_candidates(GameProgress.battle_broadcast_batch_id()):
		var controller = authority.controllers[seat]
		if seat is int and controller is int and controller > 0 and not str(s._member_identities.get(controller, "")).is_empty() and s.room.members.has(controller) and not s.room.members[controller].connected:
			seats.append(seat)
	seats.sort()
	return seats


static func absent_broadcast_actor_is_current(s, peer: int) -> bool:
	if not s._host or s.management_paused or s._restore_failed_closed or s._restore_in_progress or s._begin_in_progress or s._request_reset_in_progress:
		return false
	if not s.match_authority.started or EffectManager.runtime_guard_status().paused:
		return false
	var member: int = peer
	var connection: int = 1 if peer == 1 else int(s._peer_by_member.get(member, -1))
	var key: String = str(s._member_identities.get(member, ""))
	if key.is_empty() or member != s.room.owner or s.room.phase != "playing" or not s.room.members.has(member) or not s.room.members[member].connected:
		return false
	if peer != 1 and (s._member_by_peer.get(connection, -1) != member or s._peer_by_member.get(member, -1) != connection):
		return false
	if peer == 1 and member != 1:
		return false
	if s.authority_host_mode in ["lan", "p2p"]:
		if not s.lan_context.is_valid(): return false
		var trusted = s.lan_context.call(connection, member, false)
		if not trusted is Dictionary or trusted.get("authenticated") != true or trusted.get("actor_key") != key:
			return false
	return true


static func absent_broadcast_projection(s, peer: int, view_seq: int, state: Dictionary) -> Dictionary:
	if view_seq < 0 or state.is_empty() or not absent_broadcast_actor_is_current(s, peer):
		return {}
	var broadcast: Dictionary = state.get("battle_broadcast", {})
	if not broadcast.get("pending", false):
		return {}
	var batch_id = broadcast.get("batch_id", -1)
	if not batch_id is int:
		return {}
	var seats: Array = trusted_absent_broadcast_seats(s, s.match_authority)
	if seats.is_empty():
		return {}
	return {"can_confirm": true, "view_seq": view_seq, "batch_id": batch_id, "seats": seats}


static func confirm_absent_broadcast_checked(s, view_seq:int, batch_id:int, requested_seats:Array, connection:int, member:int) -> Dictionary:
	var denied: Dictionary = {"ok":false, "code":"unauthorized", "reason":"只有当前认证在线房主能显式确认离线真人"}
	if not s._host or s.management_paused or s._restore_failed_closed or s._restore_in_progress or s._begin_in_progress or s._request_reset_in_progress: return denied
	var original_room = s.room
	var authority = s.match_authority
	var key: String = str(s._member_identities.get(member, ""))
	if key.is_empty(): return denied
	if s.authority_host_mode in ["lan", "p2p"]:
		if not s.lan_context.is_valid(): return denied
		var trusted = s.lan_context.call(connection, member, false)
		if not trusted is Dictionary or trusted.get("authenticated") != true or trusted.get("actor_key") != key: return denied
	if s.room != original_room or s.match_authority != authority or not s._host or s.management_paused or s._restore_failed_closed or s._restore_in_progress or s._begin_in_progress or s._request_reset_in_progress: return denied
	if key != s._member_identities.get(member, "") or member != s.room.owner or s.room.phase != "playing" or not s.room.members.has(member) or not s.room.members[member].connected: return denied
	if connection != 1 and (s._member_by_peer.get(connection, -1) != member or s._peer_by_member.get(member, -1) != connection): return denied
	if connection == 1 and member != 1: return denied
	var absent: Dictionary = {}
	for seat in trusted_absent_broadcast_seats(s, authority):
		absent[seat] = true
	var seats: Array = []
	for seat in requested_seats:
		if not seat is int or not absent.has(seat) or seats.has(seat):
			return {"ok":false, "code":"invalid_seats", "reason":"整批目标须为当前可信离线真人，不得重复"}
		seats.append(seat)
	return authority.confirm_absent_broadcast(member, view_seq, batch_id, seats)


static func begin_selected_match(s) -> bool:
	if s._restore_failed_closed or s._restore_in_progress or s._begin_in_progress: return false
	var original_room = s.room
	var revision:int = s.room.revision
	var approved_revision:int = s.data_revision
	var authority = s.match_authority
	if not authority.declare_broadcast_confirmation(s._broadcast_confirmation_capable): return false
	var original_selection = s.selection
	if original_selection == null or not original_selection.is_ready_to_start():
		authority.error = "请等待所有玩家完成掷骰、御主选取与从者召唤"
		return false
	s._begin_cancelled = false
	s._begin_in_progress = true
	var maintenance:Callable = func() -> bool:
		if s._begin_cancelled or s._restore_failed_closed or not s._host or s.management_paused: return false
		if s.room != original_room or s.match_authority != authority or s.selection != original_selection: return false
		if s.room.revision != revision or s.room.phase != "selecting" or s.data_revision != approved_revision: return false
		if not s.transport.keep_alive(): return false
		return not s._begin_cancelled and not s._restore_failed_closed and s._host and not s.management_paused and s.room == original_room and s.match_authority == authority and s.selection == original_selection and s.room.revision == revision and s.room.phase == "selecting" and s.data_revision == approved_revision
	var accepted:bool = authority.start(original_selection, s.room.settings.get("runtime_guard", {}), s.new_archive_path(), maintenance, s.room.settings.get("game_mode", "standard"))
	s._begin_in_progress = false
	if s._begin_cancelled:
		accepted = false
		authority.error = "开局期间收到关闭请求，拒绝提交"
	if not accepted:
		s._restore_failed_closed = true
		s.error = "录制开局失败并关闭会话（未回滚规则状态）；请重启权威：" + authority.error
	else:
		preload("res://scripts/match/managed_archive_claim.gd").begin_recording(authority.archive_claim)
	return accepted


static func restore_match_source(s, source:String, crash_recovery:bool) -> bool:
	if s.authority_host_mode in ["lan","p2p"] and not s._lan_restore_authorized:
		s.error = "LAN/P2P 恢复必须经过本机实例绑定 IPC 授权"
		return false
	s._lan_restore_authorized = false
	if s._restore_failed_closed or s._restore_in_progress or s._begin_in_progress:
		return false
	s.error = ""
	if not s.dedicated:
		s.error = "共享进程不能原子恢复存档；请使用独立权威工作进程"
		return false
	if not s._host or s.room.phase not in ["lobby", "restoring"] or s.match_authority.started:
		s.error = "只有独立权威工作进程能在大厅恢复存档"
		return false
	if GameStart._started:
		s.error = "当前全局规则或录制器仍活跃，不能原子恢复；须先结束原局"
		return false
	var bindings:Dictionary = s._recovery_bindings.duplicate()
	var parsed:Dictionary = preload("res://scripts/match/save_file.gd").read(source)
	if not parsed.ok:
		s.error = str(parsed.error)
		return false
	var validation:Dictionary = preload("res://scripts/net/session/recovery_seat_bindings.gd").validate(parsed.header, bindings, s.room.members)
	if not validation.ok:
		s.error = validation.error
		return false
	if not validation.required.is_empty() and s.room.owner <= 0:
		s.error = "原真人恢复须等待已重连房主"
		return false
	for member in validation.required:
		if not s.room.members[member].get("connected", false):
			s.error = "等待全部原真人重连后恢复"
			return false
	if s.recovery_state_path.is_empty():
		s.error = "独立恢复必须配置持久化回执路径"
		return false
	var approved:Dictionary = s.decode_approved_data_snapshot({"version":s.APPROVED_DATA_SNAPSHOT_VERSION, "revision":s.data_revision, "files":s.room_files.duplicate(true)})
	if not approved.ok or approved.snapshot.files.is_empty():
		s.error = "这次没有找到存档使用的游戏内容，无法继续。原存档没有改变。"
		return false
	var approved_files:Array = approved.snapshot.files.duplicate(true)
	if not preload("res://scripts/net/session/archive_rule_manifest.gd").matches_header(parsed.header,approved_files,parsed.files):
		s.error = "恢复存档与已采用数据快照不一致"
		return false
	var fixed_root:String = LoadHelper.get_data_dir()
	var choice = parsed.header.get("match_choice", preload("res://scripts/system/global/default_match_rules.gd").IDENTITY)
	if not choice is Dictionary or not choice.get("mode") is String:
		s.error = "恢复存档对局模式无效"
		return false
	if crash_recovery and (choice.mode != s.room.settings.get("game_mode", "standard") or choice.get("selection", s.room.settings.selection_mode) != s.room.settings.selection_mode):
		s.error = "自动恢复存档与房间批准模式不一致"
		return false
	var validator := RoomDataValidator.new()
	if not validator.validate(fixed_root, approved_files, choice.mode, parsed.header.players.size(), choice):
		s.error = "已采用固定数据副本校验失败：" + "\n".join(validator.errors)
		return false
	var previous_environment:Dictionary = s.ContentEnvironmentScope.install(LoadHelper.session_data_dir, LoadGame.stored_jsons_path)
	var original_room = s.room
	var original_snapshot:Dictionary = s.room.snapshot().duplicate(true)
	s._restore_trace_id += 1
	s._restore_trace_snapshot = original_snapshot.duplicate(true)
	s._restore_trace_poll = 0
	s._restore_checkpoint_reason = ""
	s._restore_trace("enter")
	var target:String = s.new_archive_path()
	var marker:String = target + ".restore-pending"
	if FileAccess.file_exists(marker) or DirAccess.dir_exists_absolute(marker) or FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target):
		s.error = "恢复目标或未提交哨兵已存在，不覆盖"
		return false
	if DirAccess.make_dir_recursive_absolute(s.archive_root) != OK:
		s.error = "无法建立恢复隔离目录"
		return false
	var pending := FileAccess.open(marker, FileAccess.WRITE)
	if pending == null:
		s.error = "无法建立恢复未提交哨兵"
		return false
	pending.store_string("pending")
	pending.flush()
	var marker_error:Error = pending.get_error()
	pending.close()
	if marker_error != OK:
		s.error = "恢复未提交哨兵写入失败"
		return false
	s._restore_cancelled = false
	s._restore_in_progress = true
	var maintenance:Callable = s._restore_checkpoint.bind(original_room, original_snapshot)
	s._restore_stage("archive_begin")
	var candidate = preload("res://scripts/net/authority/match_authority.gd").new()
	if not candidate.declare_broadcast_confirmation(s._broadcast_confirmation_capable): return false
	s._restore_trace("await_before")
	var recovered:bool = await candidate.restore_archive(source, bindings, target, maintenance, crash_recovery)
	s._restore_trace("await_after", {"recovered":recovered})
	s._restore_stage("archive_return")
	if not maintenance.call():
		return fail_closed_restore(s, candidate, previous_environment, s._restore_checkpoint_reason if not s._restore_checkpoint_reason.is_empty() else "恢复维护失败，原子恢复不可用")
	if not recovered:
		return fail_closed_restore(s, candidate, previous_environment, candidate.error)
	var files:Array = approved_files.duplicate(true)
	s._restore_stage("blob_publish_begin")
	for item in files:
		if not maintenance.call():
			return fail_closed_restore(s, candidate, previous_environment, "固定数据发布期间恢复取消或房间变化")
		var bytes:PackedByteArray = FileAccess.get_file_as_bytes(fixed_root.path_join(item.path))
		if bytes.size() != item.size or s.publish_blob(bytes) != item.hash:
			return fail_closed_restore(s, candidate, previous_environment, "恢复期间固定数据副本变化")
	s._restore_stage("blob_publish_end")
	if not maintenance.call():
		return fail_closed_restore(s, candidate, previous_environment, "固定数据发布后恢复取消或房间变化")
	var assets = preload("res://scripts/net/content/room_assets.gd").new()
	s._restore_stage("assets_install_begin")
	if not s._can_publish_room_files(files) or not assets.install(files, fixed_root, s.blobs.cache.max_file_bytes, maintenance):
		var reason:String = s.error if not s.error.is_empty() else (assets.error if not assets.error.is_empty() else "无法发布完整已采用数据")
		return fail_closed_restore(s, candidate, previous_environment, reason)
	s._restore_stage("assets_install_end")
	if not maintenance.call():
		return fail_closed_restore(s, candidate, previous_environment, "固定数据提交前恢复取消或房间变化")
	s._restore_stage("room_commit_begin")
	if not s._room_rules_active:
		s._previous_content_environment = previous_environment
		s._room_rules_active = true
	s.match_authority = candidate
	s.match_authority.bind_notification_boundary(1)
	for member in s.room.members:
		s.match_authority.bind_notification_boundary(member)
	s.selection = preload("res://scripts/net/authority/selection_authority.gd").new()
	s._clear_match_views()
	s.require_room_data = true
	s._rules_revision = s.data_revision + 1
	var selected: Dictionary = validator.selected_mode
	s.room.previous_settings.clear()
	s.room.settings.merge({"game_mode":selected.mode.id, "selection_mode":selected.mode.selection,
		"minimum":int(selected.mode.players.min), "capacity":int(selected.mode.players.max)}, true)
	s.room.phase = "restoring"
	s._commit_room_files(files, assets, false)
	var committed_snapshot:Dictionary = s.room.snapshot().duplicate(true)
	s._restore_stage("room_commit_end")
	if not s._restore_checkpoint(original_room, committed_snapshot):
		return fail_closed_restore(s, candidate, previous_environment, "恢复持久化前连接中断或取消")
	s._restore_stage("persist_begin")
	if not s.recovery_state_path.is_empty() and not s._persist_recovery_state():
		return fail_closed_restore(s, candidate, previous_environment, "恢复状态保存失败，候选未发布")
	s._restore_stage("persist_end")
	if not s._restore_checkpoint(original_room, committed_snapshot):
		return fail_closed_restore(s, candidate, previous_environment, "恢复持久化期间中断；磁盘可能已提交，候选未发布")
	if DirAccess.remove_absolute(marker) != OK:
		return fail_closed_restore(s, candidate, previous_environment, "恢复回执提交失败，磁盘可能已提交；候选未发布")
	preload("res://scripts/match/managed_archive_claim.gd").begin_recording(candidate.archive_claim)
	s._restore_in_progress = false
	s._publish(false)
	for id in s._peers:
		if s.room.members.has(id) and s.room.members[id].connected:
			s._send_room_files(id)
	return true


static func fail_closed_restore(s, candidate, previous_environment:Dictionary, reason:String) -> bool:
	s._restore_failed_closed = true
	s.restore_failed_closed.emit()
	candidate.close_archive()
	s.close()
	s._recovery_bindings.clear()
	s.ContentEnvironmentScope.restore(previous_environment)
	GameStart.end_session()
	preload("res://scripts/match/match_journal.gd").reset_audit_memory()
	s._restore_in_progress = false
	s.error = "恢复失败并关闭会话（未回滚原对局）；请丢弃此会话并重启权威：" + reason
	return false
