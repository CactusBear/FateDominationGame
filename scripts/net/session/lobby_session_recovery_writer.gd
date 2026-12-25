extends RefCounted

## 从 lobby_session.gd 抽离的恢复状态持久化写入逻辑（保持 lobby_session.gd 在大小钩子以下）。
const RecoverySaveDiagnostic = preload("res://server/scripts/recovery_save_diagnostic.gd")
const Paths = preload("res://server/scripts/recovery_path_safety.gd")
const RuleBudget = preload("res://scripts/match/rule_budget.gd")
const RecoverySeatJson = preload("res://scripts/net/session/recovery_seat_json.gd")
const ValidatedFileContent = preload("res://scripts/io/validated_file_content.gd")
const AtomicFileReplace = preload("res://scripts/io/atomic_file_replace.gd")

static func persist_recovery_state(s) -> bool:
	if s.recovery_state_path.is_empty() or not s._host:
		return false
	var temporary: String = s.recovery_state_path + ".%d.tmp" % OS.get_process_id()
	var directory: String = s.recovery_state_path.get_base_dir()
	if not Paths.checked(directory, s.recovery_state_path, true) or not Paths.checked(directory, temporary, true):
		report_recovery_save_failure("path")
		return false
	var snapshot: Dictionary = s.room.snapshot()
	# 改选未批准时，不能把候选模式写到上一份批准清单旁边。
	if not s.room.previous_settings.is_empty() and s.data_revision > 0:
		snapshot.settings = s.room.previous_settings.duplicate(true)
	if snapshot.settings.has("runtime_guard"):
		snapshot.settings.runtime_guard = RuleBudget.encode_json_config(snapshot.settings.runtime_guard)
	var bindings: Dictionary = s._recovery_bindings.duplicate()
	var seat_kinds: Dictionary = s._recovery_seat_kinds.duplicate()
	if s.match_authority.started:
		bindings = s.match_authority.controllers.duplicate()
		if s.match_authority.recorder == null or not s.match_authority.recorder.initial.get("seat_kinds") is Dictionary:
			report_recovery_save_failure("seat")
			return false
		seat_kinds = s.match_authority.recorder.initial.seat_kinds.duplicate()
	var seat_state: Dictionary = JSON.parse_string(JSON.stringify({"room": snapshot, "bindings": bindings, "seat_kinds": seat_kinds}))
	var decoded_seats: Dictionary = RecoverySeatJson.decode(seat_state)
	if not decoded_seats.ok:
		s.error = decoded_seats.error
		report_recovery_save_failure("seat")
		return false
	var approved: Dictionary = s.decode_approved_data_snapshot({"version": s.APPROVED_DATA_SNAPSHOT_VERSION, "revision": s.data_revision, "files": s.room_files.duplicate(true)})
	if not approved.ok or (snapshot.phase in ["playing", "restoring"] and approved.snapshot.files.is_empty()):
		s.error = "恢复状态缺少有效已采用数据快照"
		report_recovery_save_failure("snapshot")
		return false
	if s.authority_host_mode in ["lan", "p2p", "dedicated"] and s.match_authority.started and s.match_authority.recorder != null:
		var recorder = s.match_authority.recorder
		if recorder == null or not recorder.save.is_open():
			report_recovery_save_failure("snapshot")
			return false
		if s._archive_identity_path != recorder.save.path:
			var identity_state: Dictionary = {"room": snapshot, "bindings": bindings, "seat_kinds": seat_kinds, "identity_binding_required": s._identity_binding_required, "member_identities": s._member_identities.duplicate(), "resume_hashes": s._resume_hashes.duplicate(), "resume_previous": s._resume_previous.duplicate(), "inheritance_sequences": s._inheritance_sequences.duplicate(), "inheritance_audit": s._inheritance_audit.duplicate(true), "approved_data_snapshot": approved.snapshot}
			var record = JSON.parse_string(JSON.stringify(identity_state))
			record["kind"] = s.RESTORE_IDENTITY_KIND
			if not recorder.append_side_record(record) or not recorder.save.flush():
				report_recovery_save_failure("write", null, ERR_FILE_CANT_WRITE)
				return false
			s._archive_identity_path = recorder.save.path
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		report_recovery_save_failure("write", null, FileAccess.get_open_error())
		return false
	var encoded: PackedByteArray = JSON.stringify({"recovery_schema_version": s.RECOVERY_SCHEMA_VERSION, "approved_data_snapshot": approved.snapshot, "room": snapshot, "room_password": s.room_password.verifier.duplicate(true), "management_paused": s.management_paused, "data_revision": s.data_revision, "resume_hashes": s._resume_hashes.duplicate(), "resume_previous": s._resume_previous.duplicate(), "bindings": bindings, "seat_kinds": seat_kinds, "identity_binding_required": s._identity_binding_required, "member_identities": s._member_identities.duplicate(), "inheritance_sequences": s._inheritance_sequences.duplicate(), "inheritance_audit": s._inheritance_audit.duplicate(true)}).to_utf8_buffer()
	file.store_buffer(encoded)
	file.flush()
	var result: Error = file.get_error()
	file.close()
	var committed: bool = false
	if result != OK:
		report_recovery_save_failure("write", null, result)
	elif not Paths.checked(directory, temporary):
		report_recovery_save_failure("path")
	elif not Paths.checked(directory, s.recovery_state_path, true):
		report_recovery_save_failure("path")
	elif not ValidatedFileContent.matches_bytes(temporary, encoded):
		report_recovery_save_failure("hash")
	else:
		if FileAccess.file_exists(s.recovery_state_path):
			var native_result: Dictionary = AtomicFileReplace.replace_validated_file(temporary, s.recovery_state_path, encoded.size())
			committed = native_result.get("ok", false) == true
			if not committed:
				report_recovery_save_failure("native_commit", native_result)
		elif not DirAccess.dir_exists_absolute(s.recovery_state_path):
			var rename_error: Error = DirAccess.rename_absolute(temporary, s.recovery_state_path)
			committed = rename_error == OK
			if not committed:
				report_recovery_save_failure("initial_commit", null, rename_error)
		else:
			report_recovery_save_failure("initial_commit")
	if committed:
		s._recovery_bindings = decoded_seats.bindings.duplicate()
		s._recovery_seat_kinds = decoded_seats.seat_kinds.duplicate()
		return true
	if Paths.checked(directory, temporary):
		DirAccess.remove_absolute(temporary)
	return false

static func report_recovery_save_failure(stage: String, result: Variant = null, godot_error: Variant = null) -> void:
	var diagnostic: Dictionary = RecoverySaveDiagnostic.project(stage, result, godot_error)
	if diagnostic.is_empty():
		return
	diagnostic["pid"] = OS.get_process_id()
	print("RECOVERY_SAVE_DIAGNOSTIC ", JSON.stringify(diagnostic))
