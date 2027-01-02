extends RefCounted

## 大厅高级预算/随机模拟表单解析刷新与身份输入偏好持久化（LobbyScreen 单职责子模块）。

static func load_identity_preferences(screen) -> void:
	if FileAccess.file_exists(screen.identity_profile_path):
		var profile = JSON.parse_string(FileAccess.get_file_as_string(screen.identity_profile_path))
		if profile is Dictionary and profile.get("username") is String and profile.get("nickname") is String and username_error(profile.username).is_empty():
			screen.get_node("%Identity/Username").text = profile.username
			screen.get_node("%Connection/Name").text = profile.nickname
			screen._saved_identity_profile = profile.duplicate(true)
	var preference := ConfigFile.new()
	if preference.load(screen.identity_profile_path.get_basename() + "-input.cfg") == OK:
		var last_user = preference.get_value("input", "username", "")
		if last_user is String and username_error(last_user).is_empty():
			screen.get_node("%Identity/Username").text = last_user
		var last_nick = preference.get_value("input", "nickname", "")
		if last_nick is String and not last_nick.strip_edges().is_empty():
			screen.get_node("%Connection/Name").text = last_nick
	var current_user:String = screen.get_node("%Identity/Username").text
	if not current_user.is_empty():
		username_changed(screen, current_user)

static func bind_server_admin(screen) -> void:
	var command = screen.get_node("%ServerAdmin/Command")
	screen.get_node("%ServerAdmin/Send").pressed.connect(func():
		screen.session.request("server_admin_command", {"command":command.text}))
	screen.session.server_admin_result_received.connect(func(response:Dictionary):
		screen.status.text = JSON.stringify(response))

static func bind_identity_inputs(screen) -> void:
	var username_box = screen.get_node("%Identity/Username")
	var nickname_box = screen.get_node("%Connection/Name")
	username_box.focus_exited.connect(func(): remember_identity_inputs(screen))
	username_box.text_submitted.connect(func(_v:String): remember_identity_inputs(screen))
	username_box.text_changed.connect(func(v:String):
		username_changed(screen, v)
		if username_error(v).is_empty(): remember_identity_inputs(screen)
	)
	nickname_box.focus_exited.connect(func(): remember_identity_inputs(screen))
	nickname_box.text_submitted.connect(func(_v:String): remember_identity_inputs(screen))
	nickname_box.text_changed.connect(func(v:String):
		if not v.strip_edges().is_empty(): remember_identity_inputs(screen)
	)
	var proxy := screen.get_node("%NicknameProxy") as LineEdit
	proxy.focus_exited.connect(func(): commit_room_nickname(screen, proxy.text))
	proxy.text_submitted.connect(func(value: String): commit_room_nickname(screen, value))
	screen.get_node("%IdentityClose").pressed.connect(func(): commit_room_nickname(screen, proxy.text))

static func commit_room_nickname(screen, value: String) -> void:
	remember_identity_inputs(screen)
	var session = screen.session
	if session.view.get("phase") != "lobby": return
	for member in session.view.get("members", []):
		if member.id != session.peer_id(): continue
		if member.name != value.strip_edges() and session.request("room_nickname", {"name":value}) != OK:
			screen.status.text = "房间昵称更新发送失败"
		return

static func room_exit_clicked(screen) -> void:
	var session = screen.session
	if session.view.get("phase") != "lobby" or session.view.get("owner") != session.peer_id():
		screen._leave()
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "解散房间"
	dialog.dialog_text = "解散后，所有成员将返回联机大厅。已有存档会保留。"
	dialog.ok_button_text = "解散房间"
	dialog.cancel_button_text = "取消"
	screen.add_child(dialog)
	var generation: int = session._request_generation
	dialog.confirmed.connect(func():
		if generation == session._request_generation and session.request("room_dissolve", {}) != OK:
			screen.status.text = "解散请求发送失败"
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

static func room_dissolved(screen) -> void:
	screen._service_picker.reset_room()
	screen._reset_data_sync()
	screen._signal.close()
	screen._p2p.close()
	screen._invite_target = 0
	screen.get_node("%P2P/Output").clear()
	screen.status.text = "房主已解散房间，你已返回联机大厅"

static func persist_authenticated_identity(screen) -> void:
	if not screen.session.identity_authenticated: return
	var profile:Dictionary = {"username":screen.session.identity_profile.username, "nickname":screen.session.identity_profile.nickname}
	if profile != screen._saved_identity_profile and preload("res://server/scripts/server_console_channel.gd").write_json(screen.identity_profile_path, profile) == OK:
		screen._saved_identity_profile = profile

static func read_guard_config(screen) -> Dictionary:
	var step_text:String = screen.get_node("%Guard/Fields/Steps").text.strip_edges()
	if not step_text.is_valid_int():
		return {"ok":false, "error":"步骤预算必须是整数"}
	var normalized := step_text.trim_prefix("+").trim_prefix("-").lstrip("0")
	if normalized.is_empty():
		normalized = "0"
	if step_text.begins_with("-") and normalized != "0":
		return {"ok":false, "error":"步骤预算不能为负数"}
	if normalized.length() > 19 or (normalized.length() == 19 and normalized > "9223372036854775807"):
		return {"ok":false, "error":"步骤预算超出整数范围"}
	var seconds_text:String = screen.get_node("%Guard/Fields/Seconds").text.strip_edges()
	if not seconds_text.is_valid_float():
		return {"ok":false, "error":"时间预算必须是有限非负数"}
	var config := {"enabled":screen.get_node("%Guard/Fields/Enabled").button_pressed,
		"steps":normalized.to_int(), "seconds":seconds_text.to_float()}
	if not preload("res://scripts/match/rule_budget.gd").new().configure(config):
		return {"ok":false, "error":"时间预算必须是有限非负数"}
	return {"ok":true, "config":config}

static func read_simulation_config(screen) -> Dictionary:
	var text:String = screen.get_node("%Simulation/Seconds").text.strip_edges()
	if not text.is_valid_float() or not is_finite(text.to_float()) or text.to_float() < 0 or text.to_float() >= 9223372036854775.0:
		return {"ok":false, "error":"模拟时间必须是有限非负数"}
	return {"ok":true, "config":{"random_sim_enabled":screen.get_node("%Simulation/Enabled").button_pressed, "random_sim_budget_sec":text.to_float()}}

static func refresh_guard_config(screen, view:Dictionary) -> void:
	var fields = screen.get_node("%Guard/Fields")
	var editable:bool = view.is_empty() or (screen._owner and view.get("phase") == "lobby")
	var simulation = screen.get_node("%Simulation")
	simulation.get_node("Enabled").disabled = not editable
	simulation.get_node("Seconds").editable = editable
	simulation.get_node("Apply").disabled = view.is_empty() or not editable
	if view.is_empty():
		screen._shown_simulation_config.clear()
	else:
		var simulation_config:Dictionary = {"random_sim_enabled":view.settings.get("random_sim_enabled", false), "random_sim_budget_sec":view.settings.get("random_sim_budget_sec", 0.0)}
		if simulation_config != screen._shown_simulation_config:
			screen._shown_simulation_config = simulation_config.duplicate(true)
			simulation.get_node("Enabled").set_pressed_no_signal(simulation_config.random_sim_enabled)
			simulation.get_node("Seconds").text = BaseNumber.display_text(simulation_config.random_sim_budget_sec)
	fields.get_node("Enabled").disabled = not editable
	fields.get_node("Steps").editable = editable
	fields.get_node("Seconds").editable = editable
	fields.get_node("Apply").disabled = view.is_empty() or not editable
	if view.is_empty():
		screen._shown_guard_config.clear()
		return
	var config:Dictionary = view.get("settings", {}).get("runtime_guard", {"enabled":false, "steps":0, "seconds":0.0})
	if config == screen._shown_guard_config:
		return
	screen._shown_guard_config = config.duplicate(true)
	fields.get_node("Enabled").set_pressed_no_signal(config.enabled)
	fields.get_node("Steps").text = str(config.steps)
	fields.get_node("Seconds").text = BaseNumber.display_text(config.seconds)

static func username_error(value:String) -> String:
	return preload("res://scripts/net/identity/player_name_rules.gd").username_error(value)

static func prepare_identity(screen) -> bool:
	if not validate_username(screen): return false
	remember_identity_inputs(screen)
	if not screen.session.configure_identity(screen.identity_key_path, screen.get_node("%Identity/Username").text, screen.get_node("%Connection/Name").text):
		screen.status.text = screen.session.error
		return false
	return true

static func remember_username(screen) -> void:
	remember_identity_inputs(screen)

static func remember_identity_inputs(screen) -> void:
	var username_box = screen.get_node_or_null("%Identity/Username")
	var nickname_box = screen.get_node_or_null("%Connection/Name")
	var user_val:String = username_box.text if username_box != null else ""
	var nick_val:String = nickname_box.text.strip_edges() if nickname_box != null else ""
	var user_ok:bool = username_error(user_val).is_empty()
	var nick_ok:bool = not nick_val.is_empty()
	if not user_ok and not nick_ok: return
	var path:String = screen.identity_profile_path.get_basename() + "-input.cfg"
	var pref := ConfigFile.new()
	pref.load(path)
	var changed := false
	if user_ok and str(pref.get_value("input", "username", "")) != user_val:
		pref.set_value("input", "username", user_val)
		changed = true
	if nick_ok and str(pref.get_value("input", "nickname", "")) != nick_val:
		pref.set_value("input", "nickname", nick_val)
		changed = true
	if not changed: return
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir())) != OK: return
	pref.save(path)

static func username_changed(screen, value:String) -> void:
	var reason:String = username_error(value)
	if screen.status.text == screen.get_node("%Identity/Hint").text:
		screen.status.text = reason
	screen.get_node("%Identity/Hint").text = reason if not reason.is_empty() else "格式正确，用户名区分大小写，是否重复须由服务端核对"

static func validate_username(screen) -> bool:
	var username_box = screen.get_node("%Identity/Username")
	var reason:String = username_error(username_box.text)
	if not reason.is_empty():
		screen.status.text = reason
		username_changed(screen, username_box.text)
		if not screen.get_node("%IdentityDialog").visible:
			screen.get_node("%IdentityPill").pressed.emit()
		username_box.grab_focus.call_deferred()
		return false
	return true

static func reset_idle_session_for_host(screen) -> void:
	var s = screen.session
	if s.match_authority.started or s._restore_in_progress or s._begin_in_progress or s._request_reset_in_progress:
		return
	if s.authority_host != null or s._host or s.transport.is_connected_to_host() or s.transport.is_connecting():
		screen._service_picker.reset_room()
		s.close()
		screen._signal.close()
		screen._p2p.close()

static func server_connect_error(host: String, port: int, result: Error) -> String:
	match result:
		ERR_CANT_RESOLVE:
			return "无法解析服务器地址 %s，请检查域名、IP 地址或 DNS 设置。" % host
		ERR_CANT_CREATE:
			return "无法创建到服务器 %s:%d 的本机 UDP 连接，请检查本机网络。" % [host, port]
		_:
			return "无法连接到服务器 %s:%d（%s）" % [host, port, error_string(result)]

static func format_rejection(reason:String) -> String:
	if reason == "用户名已被使用":
		return "用户名已绑定其他密钥。请使用原客户端或原测试槽位登录，或换一个新用户名。"
	if reason.begins_with("程序版本不一致"):
		return reason + "。请确认服务器地址，并让房主、客户端和服务端使用同一版本。"
	if reason == "该认证身份已在房间在线":
		return "该认证身份已在房间在线（同一台电脑双开请使用不同测试目录，避免共用同一本地密钥）"
	return reason

static func format_host_failure(prefix:String, result:Error, detail:String) -> String:
	var d := detail.strip_edges()
	return prefix + (d if not d.is_empty() else error_string(result))

static func signal_host_ready_text(screen) -> String:
	return "房间码已生成，正在启动本机房间，请稍候出现成员后再邀请" if screen.session.view.is_empty() else "房间已创建，可以复制邀请给朋友"

static func refresh_signal_status(screen) -> void:
	if screen.get_node("%Protocol/NetworkMode").selected != 3 or screen.session.connection_driver != screen._signal:
		return
	if screen.session.identity_authenticated and not screen.session.view.get("members",[]).is_empty() and not screen._signal.room_code.is_empty():
		screen._service_picker.remember(screen._signal.service_url())
	if not screen._signal.error.is_empty():
		screen.status.text = "联机连接失败：" + screen._signal.error
	elif screen._signal.room_code.is_empty():
		var diagnostic: Dictionary = screen._signal.diagnostics()
		screen.status.text = "正在等待联机建房回执" if diagnostic.request_sent else "正在连接联机服务，尚未取得房间码"
	elif screen.session.view.is_empty() and screen.session.authority_host != null:
		screen.status.text = signal_host_ready_text(screen)
