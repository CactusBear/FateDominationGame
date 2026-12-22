extends RefCounted

## 大厅 B 方案工作台的表单代理接线模块（将可见工作台控件同步到隐藏权威节点）。
static func bind_proxies(screen, ui) -> void:
	var nick_proxy := screen.get_node_or_null("%NicknameProxy") as LineEdit
	var real_nick := screen.get_node_or_null("%Connection/Name") as LineEdit
	if nick_proxy != null and real_nick != null:
		nick_proxy.text = real_nick.text
		nick_proxy.text_changed.connect(func(v: String):
			if real_nick.text != v:
				real_nick.text = v
			ui.sync_identity_pill(screen)
		)

	var room_code_input := screen.get_node_or_null("%DirectRoomCode") as LineEdit
	var sig_input := screen.get_node_or_null("%P2P/Signaling/Room") as LineEdit
	if room_code_input != null and sig_input != null:
		room_code_input.text_changed.connect(func(v: String):
			if sig_input.text != v:
				sig_input.text = v
		)
	var direct_join := screen.get_node_or_null("%DirectJoinButton") as Button
	if direct_join != null:
		direct_join.pressed.connect(func():
			if room_code_input != null and sig_input != null:
				sig_input.text = room_code_input.text.strip_edges()
			var spec := screen.get_node_or_null("%DirectSpectator") as CheckButton
			var real_spec := screen.get_node_or_null("%Connection/Spectator") as CheckButton
			if spec != null and real_spec != null:
				real_spec.button_pressed = spec.button_pressed
			screen._join()
		)
	var direct_pwd := screen.get_node_or_null("%DirectPassword") as LineEdit
	var real_pwd := screen.get_node_or_null("%RoomPassword/Input") as LineEdit
	if direct_pwd != null and real_pwd != null:
		direct_pwd.text_changed.connect(func(v: String):
			if real_pwd.text != v:
				real_pwd.text = v
		)
	var srv_spec := screen.get_node_or_null("%ServerSpectator") as CheckButton
	var real_spec_sync := screen.get_node_or_null("%Connection/Spectator") as CheckButton
	if srv_spec != null and real_spec_sync != null:
		srv_spec.toggled.connect(func(on: bool):
			if real_spec_sync.button_pressed != on:
				real_spec_sync.button_pressed = on
		)
	var srv_join_pwd := screen.get_node_or_null("%ServerJoinPassword") as LineEdit
	if srv_join_pwd != null and real_pwd != null:
		srv_join_pwd.text_changed.connect(func(v: String):
			if real_pwd.text != v:
				real_pwd.text = v
		)
	var srv_code := screen.get_node_or_null("%ServerRoomCodeInput") as LineEdit
	var real_rid := screen.get_node_or_null("%Protocol/RoomID") as LineEdit
	if srv_code != null and real_rid != null:
		srv_code.text_changed.connect(func(v: String):
			if real_rid.text != v:
				real_rid.text = v
		)
		real_rid.text_changed.connect(func(v: String):
			if srv_code.text != v:
				srv_code.text = v
		)
	var srv_code_join := screen.get_node_or_null("%ServerCodeJoinButton") as Button
	if srv_code_join != null:
		srv_code_join.pressed.connect(func():
			if srv_code != null and real_rid != null and not srv_code.text.strip_edges().is_empty():
				real_rid.text = srv_code.text.strip_edges()
			screen._join()
		)
	var adv_opts_sync := screen.get_node_or_null("%OpenAdvancedFromP2p") as Button
	if adv_opts_sync != null:
		adv_opts_sync.pressed.connect(func(): ui._open_advanced(screen))
	var quick_mode_mirror := screen.get_node_or_null("%QuickModeHint") as Label
	if quick_mode_mirror != null:
		quick_mode_mirror.text = ""
	var lan_join := screen.get_node_or_null("%LanJoinButton") as Button
	if lan_join != null:
		lan_join.pressed.connect(func():
			var lan_spec := screen.get_node_or_null("%LanSpectator") as CheckButton
			var real_spec := screen.get_node_or_null("%Connection/Spectator") as CheckButton
			if lan_spec != null and real_spec != null:
				real_spec.button_pressed = lan_spec.button_pressed
			screen._join()
		)
	var p2p_join := screen.get_node_or_null("%P2pJoinButton") as Button
	var p2p_input := screen.get_node_or_null("%P2P/Input") as TextEdit
	var p2p_proxy := screen.get_node_or_null("%P2pJoinProxy") as TextEdit
	if p2p_proxy != null and p2p_input != null:
		p2p_proxy.text = p2p_input.text
		p2p_proxy.text_changed.connect(func():
			if p2p_input.text != p2p_proxy.text:
				p2p_input.text = p2p_proxy.text
		)
		p2p_input.text_changed.connect(func():
			if p2p_proxy.text != p2p_input.text:
				p2p_proxy.text = p2p_input.text
		)
	if p2p_join != null:
		p2p_join.pressed.connect(func():
			if p2p_proxy != null and p2p_input != null:
				var typed := p2p_proxy.text.strip_edges()
				if not typed.is_empty() and p2p_input.text != typed:
					p2p_input.text = typed
			var p2p_spec := screen.get_node_or_null("%P2pSpectator") as CheckButton
			var real_spec := screen.get_node_or_null("%Connection/Spectator") as CheckButton
			if p2p_spec != null and real_spec != null:
				real_spec.button_pressed = p2p_spec.button_pressed
			screen._join()
		)
	var lan_ip := screen.get_node_or_null("%LanAddressInput") as LineEdit
	var lan_port := screen.get_node_or_null("%LanPortInput") as SpinBox
	var real_addr := screen.get_node_or_null("%Connection/Address") as LineEdit
	var real_port := screen.get_node_or_null("%Connection/Port") as SpinBox
	if lan_ip != null and real_addr != null:
		lan_ip.text = real_addr.text
		lan_ip.text_changed.connect(func(v: String):
			if real_addr.text != v:
				real_addr.text = v
		)
	if lan_port != null and real_port != null:
		lan_port.value = real_port.value
		lan_port.value_changed.connect(func(v: float):
			if real_port.value != v:
				real_port.value = v
		)
	var srv_addr := screen.get_node_or_null("%Address") as LineEdit
	var srv_port := screen.get_node_or_null("%Port") as SpinBox
	if srv_addr != null and real_addr != null:
		srv_addr.text = real_addr.text
		srv_addr.text_changed.connect(func(v: String):
			if real_addr.text != v:
				real_addr.text = v
		)
		real_addr.text_changed.connect(func(v: String):
			if srv_addr.text != v:
				srv_addr.text = v
		)
	if srv_port != null and real_port != null:
		srv_port.value = real_port.value
		srv_port.value_changed.connect(func(v: float):
			if real_port.value != v:
				real_port.value = v
		)
		real_port.value_changed.connect(func(v: float):
			if srv_port.value != v:
				srv_port.value = v
		)
	var lan_bind_proxy := screen.get_node_or_null("%LanBindProxy") as LineEdit
	var real_bind := screen.get_node_or_null("%Settings/BindAddress") as LineEdit
	if lan_bind_proxy != null and real_bind != null:
		lan_bind_proxy.text = real_bind.text
		lan_bind_proxy.text_changed.connect(func(v: String):
			if real_bind.text != v:
				real_bind.text = v
		)
	var adv_addr := screen.get_node_or_null("%ServerAddressToggle") as Button
	var srv_manual := screen.get_node_or_null("%ServerManualAddressRow") as Control
	if adv_addr != null and srv_manual != null:
		adv_addr.pressed.connect(func():
			if srv_addr != null and real_addr != null:
				srv_addr.text = real_addr.text
			if srv_port != null and real_port != null:
				srv_port.value = real_port.value
			srv_manual.visible = not srv_manual.visible
		)
	var resume_ritual := screen.get_node_or_null("%SelectionResumeButton") as Button
	if resume_ritual != null:
		resume_ritual.pressed.connect(func():
			if is_instance_valid(screen._selection_flow):
				screen._selection_flow.reopen()
		)
	var quick_host := screen.get_node_or_null("%Host") as Button
	var real_host := screen.get_node_or_null("%Connection/Host") as Button
	if quick_host != null and real_host != null:
		quick_host.pressed.connect(func(): real_host.pressed.emit())

	var quick_name := screen.get_node_or_null("%QuickRoomName") as LineEdit
	var real_rname := screen.get_node_or_null("%Protocol/RoomName") as LineEdit
	if quick_name != null and real_rname != null:
		quick_name.text = real_rname.text
		quick_name.text_changed.connect(func(v: String):
			if real_rname.text != v:
				real_rname.text = v
		)
