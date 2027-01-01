extends RefCounted

## B 方案联机大厅的工作台视图协调器：
## - 管理 HallView（连接方式左导览 / 中央工作区 / 右侧快速开房）与 RoomView（左席位网格 / 右房间控制栏）切换
## - 管理身份编辑弹窗、高级网络与计算设置弹窗、房间码复制与管理快捷动作
## - 避免改动历史超标文件 lobby_screen.gd 的主要职责，仅通过其已有信号/方法与状态驱动 UI。
const Style = preload("res://scripts/net/ui/lobby_style.gd")
const Proxies = preload("res://scripts/net/ui/lobby_workbench_proxies.gd")
const RoomView = preload("res://scripts/net/ui/lobby_workbench_room.gd")

const NAV_IDS := {
	"%NavServer": 1,
	"%NavSignal": 3,
	"%NavLan": 0,
	"%NavP2p": 2,
}

var _room = RoomView.new()
var browsing := false

func setup(screen) -> void:
	# 顶部身份胶囊打开编辑弹窗
	var nick_proxy := screen.get_node_or_null("%NicknameProxy") as LineEdit
	var real_nick := screen.get_node_or_null("%Connection/Name") as LineEdit
	var id_btn := screen.get_node_or_null("%IdentityPill") as Button
	if id_btn != null:
		id_btn.pressed.connect(func():
			if nick_proxy != null and real_nick != null and nick_proxy.text != real_nick.text:
				nick_proxy.text = real_nick.text
			var dlg := screen.get_node_or_null("%IdentityDialog") as Window
			if dlg != null:
				dlg.popup_centered()
		)
	var id_close := screen.get_node_or_null("%IdentityClose") as Button
	if id_close != null:
		id_close.pressed.connect(func():
			var dlg := screen.get_node_or_null("%IdentityDialog") as Window
			if dlg != null:
				dlg.hide()
		)

	# 高级网络与计算设置弹窗
	var open_adv_hall := screen.get_node_or_null("%OpenAdvancedHall") as Button
	if open_adv_hall != null:
		open_adv_hall.pressed.connect(func(): _open_advanced(screen))
	var open_adv_room := screen.get_node_or_null("%OpenAdvancedRoom") as Button
	if open_adv_room != null:
		open_adv_room.pressed.connect(func(): _open_advanced(screen))
	var adv_close := screen.get_node_or_null("%AdvancedClose") as Button
	if adv_close != null:
		adv_close.pressed.connect(func():
			var dlg := screen.get_node_or_null("%AdvancedDialog") as Window
			if dlg != null:
				dlg.hide()
		)

	# 左导览：连接方式切换（直接复用隐藏的 %Protocol/NetworkMode）
	for key in NAV_IDS.keys():
		var nav_btn := screen.get_node_or_null(key) as Button
		if nav_btn != null:
			var mode_idx: int = int(NAV_IDS[key])
			nav_btn.pressed.connect(func(): _select_nav_mode(screen, mode_idx))

	# 高级选项弹窗内折叠联动：切换手动 P2P 按钮
	var open_p2p := screen.get_node_or_null("%OpenManualP2p") as Button
	if open_p2p != null:
		open_p2p.pressed.connect(func():
			var dlg := screen.get_node_or_null("%AdvancedDialog") as Window
			if dlg != null: dlg.hide()
			_select_nav_mode(screen, 2)
		)

	screen.get_node("%RoomNavigation").pressed.connect(func():
		browsing = not browsing
		refresh(screen)
	)
	# 顶部离开房间按钮转发到 %Leave
	var leave_header := screen.get_node_or_null("%LeaveHeader") as Button
	if leave_header != null:
		leave_header.pressed.connect(func():
			var real_leave := screen.get_node_or_null("%Leave") as Button
			if real_leave != null:
				real_leave.pressed.emit()
		)

	# 快捷工具
	var clear_hall := screen.get_node_or_null("%ClearCacheHall") as Button
	if clear_hall != null:
		clear_hall.pressed.connect(func(): screen._clear_cache())
	var archive_hall := screen.get_node_or_null("%RestoreHall") as Button
	if archive_hall != null:
		archive_hall.pressed.connect(func():
			var real := screen.get_node_or_null("%Archives/Restore") as Button
			if real != null:
				real.pressed.emit()
		)
	var archive_room := screen.get_node_or_null("%RestoreRoom") as Button
	if archive_room != null:
		archive_room.pressed.connect(func():
			var real := screen.get_node_or_null("%Archives/Restore") as Button
			if real != null:
				real.pressed.emit()
		)

	# 房间码复制 / 更换房间码（复用 RoomServicePicker）
	var copy_room := screen.get_node_or_null("%CopyRoomInvite") as Button
	if copy_room != null:
		copy_room.pressed.connect(func():
			var picker = screen._service_picker
			if picker != null and not picker.invite.is_empty():
				DisplayServer.clipboard_set(picker.invite)
				screen.status.text = "已复制房间邀请链接"
			elif not screen.session.server_room_code.is_empty():
				DisplayServer.clipboard_set(screen.session.server_room_code)
				screen.status.text = "已复制房间码：" + screen.session.server_room_code
			else:
				var sig_room := screen.get_node_or_null("%P2P/Signaling/Room") as LineEdit
				if sig_room != null and not sig_room.text.strip_edges().is_empty():
					DisplayServer.clipboard_set(sig_room.text.strip_edges())
					screen.status.text = "已复制房间码：" + sig_room.text.strip_edges()
		)
	var renew_room := screen.get_node_or_null("%RenewRoomCode") as Button
	if renew_room != null:
		renew_room.pressed.connect(func():
			if screen._signal.renew_code() != OK:
				screen.status.text = "无法更换房间码，联机服务未连接"
			else:
				screen.status.text = "已请求更换房间码（已连接成员不受影响）"
		)

	# 阻塞卡一键动作
	var quick_btn := screen.get_node_or_null("%BlockerAction") as Button
	if quick_btn != null:
		quick_btn.pressed.connect(func(): _run_quick_action(screen))

	# 房间席位选中操作条
	var close_sel := screen.get_node_or_null("%MemberBarClose") as Button
	if close_sel != null:
		close_sel.pressed.connect(func():
			screen._selected_member = 0
			_room.refresh_member_bar(screen, screen.session.view)
		)

	# 通知收起按钮
	var dismiss := screen.get_node_or_null("%NoticeDismiss") as Button
	if dismiss != null:
		dismiss.pressed.connect(func():
			var banner := screen.get_node_or_null("%NoticeBanner") as Control
			if banner != null:
				banner.visible = false
		)

	# 代理表单输入同步（服务器手动地址、房间码、密码、观战、局域网参数、快速开房）
	Proxies.bind_proxies(screen, self)

	# 弹窗关闭请求监听
	for dlg_name in ["%IdentityDialog", "%AdvancedDialog"]:
		var w := screen.get_node_or_null(dlg_name) as Window
		if w != null:
			w.close_requested.connect(func(): w.hide())

	# 仅大厅顶部保留：同步真实昵称（load_identity_preferences 可能刚写入）
	sync_identity_pill(screen)

func _select_nav_mode(screen, mode_idx: int) -> void:
	var net_mode := screen.get_node_or_null("%Protocol/NetworkMode") as OptionButton
	if net_mode == null:
		return
	var adv := screen.get_node_or_null("%Advanced") as CheckButton
	if mode_idx == 2 and adv != null and not adv.button_pressed:
		net_mode.set_item_disabled(2, false)
	net_mode.select(mode_idx)
	screen._network_mode_changed(mode_idx)
	_sync_nav_mode_ui(screen, mode_idx)

func _open_advanced(screen) -> void:
	var adv := screen.get_node_or_null("%Advanced") as CheckButton
	if adv != null:
		adv.button_pressed = true
	screen._refresh_advanced()
	var dlg := screen.get_node_or_null("%AdvancedDialog") as Window
	if dlg != null:
		dlg.popup_centered()

func _run_quick_action(screen) -> void:
	match _room.last_quick_action:
		"data":
			screen._show_room_data()
		"sync":
			screen._sync_data()
		"inherit":
			screen._show_identity_inheritance()

func _sync_nav_mode_ui(screen, mode_idx: int) -> void:
	var displayed := 1 if shows_server(mode_idx) else mode_idx
	for key in NAV_IDS.keys():
		var btn := screen.get_node(key) as Button
		btn.disabled = browsing
		Style.set_nav_active(btn, int(NAV_IDS[key]) == displayed)
	var server_pane := screen.get_node_or_null("%ModeServerPane") as Control
	var signal_pane := screen.get_node_or_null("%ModeSignalPane") as Control
	var lan_pane := screen.get_node_or_null("%ModeLanPane") as Control
	var p2p_pane := screen.get_node_or_null("%ModeP2pPane") as Control
	if server_pane != null: server_pane.visible = displayed == 1
	if signal_pane != null: signal_pane.visible = displayed == 3
	if lan_pane != null: lan_pane.visible = displayed == 0
	if p2p_pane != null: p2p_pane.visible = displayed == 2
	lan_pane.get_node("LanJoinCard").visible = not browsing

	# 将共用的 P2P/STUN 区块在对应模式下归位到弹窗或工作台容器
	var p2p_box := screen.get_node_or_null("%P2P") as Control
	if p2p_box != null:
		p2p_box.visible = mode_idx in [2, 3]
	var sig_row := screen.get_node_or_null("%P2P/Signaling") as Control
	if sig_row != null:
		sig_row.visible = mode_idx == 3
	for manual_path in ["%P2P/Output", "%P2P/Input", "%P2P/Buttons"]:
		var manual_ctrl := screen.get_node_or_null(manual_path) as Control
		if manual_ctrl != null:
			manual_ctrl.visible = mode_idx == 2
	var p2p_help := screen.get_node_or_null("%P2P/Help") as Label
	if p2p_help != null:
		p2p_help.text = "使用联机服务直连；STUN 用于辅助穿透，对局流量不走中转。" if mode_idx == 3 else "房主发送邀请码，客机回传应答码。每位客机使用独立邀请码，对局流量只走直连。"
	var host_name_wrap := screen.get_node_or_null("%QuickRoomNameWrap") as Control
	if host_name_wrap != null:
		host_name_wrap.visible = mode_idx in [0, 1]
	var lan_host_hint := screen.get_node_or_null("%QuickLanHint") as Control
	if lan_host_hint != null:
		lan_host_hint.visible = mode_idx == 0
	var p2p_host_hint := screen.get_node_or_null("%QuickP2pHint") as Control
	if p2p_host_hint != null:
		p2p_host_hint.visible = mode_idx == 2
	var host_btn := screen.get_node_or_null("%Host") as Button
	if host_btn != null:
		host_btn.text = "创建服务器房间" if mode_idx == 1 else ("创建局域网房间" if mode_idx == 0 else "创建直连房间")
	var adv_lan := screen.get_node_or_null("%AdvancedLanSection") as Control
	if adv_lan != null: adv_lan.visible = mode_idx == 0 and screen.session.view.is_empty()
	var adv_p2p := screen.get_node_or_null("%AdvancedP2pSection") as Control
	if adv_p2p != null: adv_p2p.visible = mode_idx in [2, 3]
	var adv_manual := screen.get_node_or_null("%AdvancedManualP2pSection") as Control
	if adv_manual != null: adv_manual.visible = screen.session.view.is_empty() and mode_idx != 2
	var adv_pwd := screen.get_node_or_null("%AdvancedPasswordSection") as Control
	if adv_pwd != null: adv_pwd.visible = (not screen.session.view.is_empty()) and screen._owner
	var adv_admin := screen.get_node_or_null("%ServerAdmin") as Control
	var adv_admin_wrap := screen.get_node_or_null("%AdvancedAdminSection") as Control
	if adv_admin_wrap != null and adv_admin != null:
		adv_admin_wrap.visible = adv_admin.visible

	# 顶部标题副标
	var title_lbl := screen.get_node_or_null("%HeaderTitle") as Label
	var sub_lbl := screen.get_node_or_null("%HeaderSub") as Label
	if title_lbl != null and screen.session.view.is_empty():
		title_lbl.text = "联机大厅"
	if sub_lbl != null and screen.session.view.is_empty():
		sub_lbl.text = "MULTIPLAYER  /  FATE DOMINATION"

func sync_identity_pill(screen) -> void:
	var btn := screen.get_node_or_null("%IdentityPill") as Button
	if btn == null:
		return
	var nick_box := screen.get_node_or_null("%Connection/Name") as LineEdit
	var user_box := screen.get_node_or_null("%Identity/Username") as LineEdit
	var nick := nick_box.text.strip_edges() if nick_box != null else "玩家"
	if nick.is_empty(): nick = "玩家"
	var uname := user_box.text.strip_edges() if user_box != null else ""
	btn.text = ("%s  @%s  · 编辑" % [nick, uname]) if not uname.is_empty() else ("%s  · 设置用户名" % nick)

func refresh(screen) -> void:
	var view: Dictionary = screen.session.view
	var in_room: bool = not view.is_empty()
	var can_browse: bool = view.get("phase") == "lobby"
	browsing = browsing and can_browse
	var net_mode := screen.get_node_or_null("%Protocol/NetworkMode") as OptionButton
	var mode_idx: int = net_mode.selected if net_mode != null else 1
	_sync_nav_mode_ui(screen, mode_idx)
	sync_identity_pill(screen)

	var hall_view := screen.get_node_or_null("%HallView") as Control
	var room_view := screen.get_node_or_null("%RoomView") as Control
	var back_btn := screen.get_node_or_null("%BackToMainMenu") as Button
	var leave_btn := screen.get_node_or_null("%LeaveHeader") as Button
	if hall_view != null: hall_view.visible = not in_room or browsing
	if room_view != null: room_view.visible = in_room and not browsing
	var nav: Button = screen.get_node("%RoomNavigation")
	nav.visible = can_browse
	nav.text = "返回房间" if browsing else "返回大厅"
	nav.tooltip_text = "回到当前房间" if browsing else "保留房间和座位，浏览联机大厅"
	screen.get_node("%RetainedRoom").visible = browsing
	screen.get_node("%QuickHostCard").visible = not browsing
	screen.get_node("%ServerDirectCodeCard").visible = not browsing
	# 保留原连接方式，浏览器独立查询公开房间，不把大厅操作发给当前房间。
	screen._service_picker.set_server_mode_visible(shows_server(mode_idx) and (browsing or not in_room))
	if back_btn != null: back_btn.visible = not in_room
	if leave_btn != null:
		leave_btn.visible = in_room
		leave_btn.text = "解散房间" if screen._owner else "离开房间"

	# 顶部房间名与徽章
	var title_lbl := screen.get_node_or_null("%HeaderTitle") as Label
	var sub_lbl := screen.get_node_or_null("%HeaderSub") as Label
	var mode_badge := screen.get_node_or_null("%HeaderModeBadge") as Control
	var mode_badge_lbl := screen.get_node_or_null("%HeaderModeBadgeLabel") as Label
	if mode_badge != null:
		mode_badge.visible = in_room
	if in_room:
		var rname := str(screen.session.view.get("name", ""))
		if mode_idx == 0: rname = screen.get_node("%ModeLanPane").current_title()
		if rname.is_empty():
			rname = str(screen.get_node("%Protocol/RoomName").text).strip_edges()
		if rname.is_empty():
			rname = "圣杯战争房间"
		if title_lbl != null: title_lbl.text = rname.left(32) if mode_idx == 0 else rname
		var mode_names := ["局域网直连", "服务器房间", "手动邀请直连", "房间码直连"]
		if mode_badge_lbl != null:
			mode_badge_lbl.text = mode_names[clampi(mode_idx, 0, 3)]
		if sub_lbl != null:
			var sel_name: String = screen.get_node("%RoomModeText").text
			sub_lbl.text = sel_name if not sel_name.is_empty() else "WAITING ROOM"
		if mode_idx == 0: sub_lbl.text += "  ·  端口 %d" % int(screen.get_node("%LanPortInput").value)
		if browsing:
			title_lbl.text = "联机大厅"
			mode_badge.hide()
			sub_lbl.text = "MULTIPLAYER  /  FATE DOMINATION"
			var exit_action := "解散房间" if screen._owner else "离开房间"
			var port := "\n端口 %d" % int(screen.get_node("%LanPortInput").value) if mode_idx == 0 else ""
			screen.get_node("%RetainedRoom/Summary").text = "当前房间 · %s%s\n\n座位已保留。点「返回房间」继续。\n换房前请先%s。" % [rname, port, exit_action]

	# 选人进行中最小化回看大厅时提供“回到选人仪式”横幅
	var sel_banner := screen.get_node_or_null("%SelectionResumeCard") as Control
	if sel_banner != null:
		sel_banner.visible = in_room and not screen.session.selection_view.is_empty()

	# 存档继续按钮启用态（大厅与房间共用）
	var real_restore := screen.get_node_or_null("%Archives/Restore") as Button
	var archive_hall := screen.get_node_or_null("%RestoreHall") as Button
	var archive_room := screen.get_node_or_null("%RestoreRoom") as Button
	if archive_hall != null and real_restore != null:
		archive_hall.disabled = real_restore.disabled
	if archive_room != null and real_restore != null:
		archive_room.disabled = real_restore.disabled
		archive_room.visible = screen._owner and view.get("phase") == "lobby"

	if not in_room:
		_room.reset()
		return

	_room.refresh(screen)

func shows_server(mode_idx: int) -> bool:
	return mode_idx == 1 or (browsing and mode_idx != 0)

func poll(screen) -> void:
	var srv_code_view := screen.get_node_or_null("%ServerRoomCodeInput") as LineEdit
	var real_rid := screen.get_node_or_null("%Protocol/RoomID") as LineEdit
	if srv_code_view != null and real_rid != null and not srv_code_view.has_focus() and srv_code_view.text != real_rid.text:
		srv_code_view.text = real_rid.text
	var notice_banner := screen.get_node_or_null("%NoticeBanner") as Control
	var notice_text := screen.get_node_or_null("%NoticeText") as Label
	if notice_banner != null and notice_text != null:
		var cur: String = str(screen.status.text).strip_edges()
		if cur != notice_text.text:
			notice_text.text = cur
			var is_important: bool = cur.contains("失败") or cur.contains("错误") or cur.contains("无效") or cur.contains("过期") or cur.contains("通知") or cur.contains("断开") or cur.contains("已复制") or cur.contains("正在") or cur.contains("已清理") or cur.contains("必须") or cur.contains("不能") or cur.contains("格式") or cur.contains("已离开") or cur.contains("已解散") or cur.contains("请选择") or cur.contains("请输入") or cur.contains("无法") or cur.contains("未")
			var in_room: bool = not screen.session.view.is_empty()
			notice_banner.visible = (not cur.is_empty()) and (is_important if in_room else (cur != "局域网和独立服务端可自选端口。P2P 对局流量只走直连。"))
	sync_identity_pill(screen)
