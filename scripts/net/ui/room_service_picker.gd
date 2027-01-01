extends Node
const PREF := "user://last_room_service.cfg"
const DEFAULT_PORT := 24680
const Endpoint := preload("res://scripts/net/p2p/room_service_endpoint.gd")
var server:LineEdit
var room:LineEdit
var host_field:LineEdit
var port_field:SpinBox
var picker:=OptionButton.new()
var server_picker:=OptionButton.new()
var server_rescan_btn:=Button.new()
var copy:=Button.new()
var rescan_btn:=Button.new()
var _custom_signal_slot: Node = null
var _signal_hint: Label = null
var _signal_manual_input: LineEdit = null
var searcher=preload("res://scripts/net/p2p/room_service_discovery.gd").new()
var probes:Dictionary={}
var checked:Dictionary={}
var available:Array[String]=[]
var relay_available:Array[String]=[]
var remembered:=""
var deadline:=0
var _reprobe_at:=0
var _server_mode_visible:=false
var _server_target_chosen := false
var _manual_selected:=false
var invite:=""
var trusted := ""
var active_url := ""
var last_error := ""
var confirm := ConfirmationDialog.new()
var rotate := Button.new()
signal renew_requested
signal connection_approved(joining:bool)
var _pending_url := ""
var _pending_join := false
var _once := ""
var _pending_code := ""

func setup(field:LineEdit, input:LineEdit, address_field:LineEdit=null, port_box:SpinBox=null):
	server=field;room=input
	var row:=field.get_parent()
	var custom_slot: Node = null
	if field.owner != null:
		custom_slot = field.owner.get_node_or_null("%SignalPickerSlot")
	if custom_slot != null:
		_custom_signal_slot = custom_slot
		custom_slot.add_child(picker)
		_signal_manual_input = LineEdit.new()
		_signal_manual_input.placeholder_text = "信令地址，如 127.0.0.1 或 192.168.1.8:24680"
		_signal_manual_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_signal_manual_input.visible = false
		_signal_manual_input.text_changed.connect(func(v: String):
			if server.text != v:
				server.text = v
		)
		custom_slot.add_child(_signal_manual_input)
		custom_slot.add_child(rescan_btn)
		picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var svc_row := custom_slot.get_parent()
		if svc_row != null and svc_row.get_parent() != null:
			_signal_hint = Label.new()
			_signal_hint.theme_type_variation = &"LobbyHelp"
			_signal_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			svc_row.get_parent().add_child(_signal_hint)
			svc_row.get_parent().move_child(_signal_hint, svc_row.get_index() + 1)
		row.add_child(copy)
	else:
		row.add_child(picker);row.add_child(rescan_btn);row.add_child(copy)
	picker.hide();copy.text="复制邀请";copy.hide();copy.pressed.connect(func():DisplayServer.clipboard_set(invite))
	rescan_btn.text="重新搜索";rescan_btn.pressed.connect(rescan)
	picker.item_selected.connect(_on_picker_selected)
	var cfg:=ConfigFile.new()
	row.add_child(rotate);rotate.text="更换房间码";rotate.hide();rotate.pressed.connect(func():renew_requested.emit())
	confirm.theme=_find_theme(field)
	add_child(confirm);confirm.title="确认联机服务";confirm.ok_button_text="信任并连接";confirm.cancel_button_text="取消"
	confirm.confirmed.connect(_approved)
	if cfg.load(PREF)==OK:
		remembered=str(cfg.get_value("connection","url",""))
		trusted=str(cfg.get_value("connection","confirmed_url",""))
	server.hide();server.placeholder_text="信令地址，如 127.0.0.1 或 192.168.1.8:24680"
	server.text_changed.connect(func(v: String):
		if _signal_manual_input != null and _signal_manual_input.text != v:
			_signal_manual_input.text = v
	)
	room.placeholder_text="粘贴邀请链接或输入房间码"
	if address_field!=null and port_box!=null:
		bind_server_target(address_field,port_box)
	rescan()

func on_mode_changed(server_mode:bool, signaling_mode:bool) -> void:
	set_server_mode_visible(server_mode)
	if signaling_mode:
		if relay_available.is_empty() and deadline == 0:
			rescan()
		else:
			_apply_discovered()

func bind_server_target(address_field:LineEdit, port_box:SpinBox) -> void:
	host_field=address_field;port_field=port_box
	var target_parent: Node = address_field.get_parent()
	var custom_slot: Node = address_field.get_tree().root.find_child("ServerPickerSlot", true, false) if address_field.is_inside_tree() else null
	var owner_node: Node = address_field.owner
	if owner_node != null:
		var slot := owner_node.get_node_or_null("%ServerPickerSlot")
		if slot != null:
			custom_slot = slot
	if custom_slot != null:
		custom_slot.add_child(server_picker)
		custom_slot.add_child(server_rescan_btn)
		server_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	else:
		target_parent.add_child(server_picker);target_parent.add_child(server_rescan_btn)
		var idx:=address_field.get_index()
		target_parent.move_child(server_picker,idx);target_parent.move_child(server_rescan_btn,idx+1)
	server_picker.custom_minimum_size=Vector2(220,0)
	server_picker.item_selected.connect(_on_server_picker_selected)
	host_field.text_changed.connect(_mark_server_target)
	port_field.value_changed.connect(_mark_server_target)
	server_rescan_btn.text="搜索服务端";server_rescan_btn.pressed.connect(rescan)
	set_server_mode_visible(false)
	_sync_server_picker()

func set_server_mode_visible(show_mode:bool) -> void:
	_server_mode_visible=show_mode
	server_picker.visible=show_mode
	server_rescan_btn.visible=show_mode
	if show_mode:
		_sync_server_picker()
		if available.is_empty() and deadline==0:
			rescan()

func _find_theme(node:Node) -> Theme:
	var cur:Node=node
	while cur != null:
		if cur is Control and cur.theme != null:
			return cur.theme
		cur=cur.get_parent()
	return null

func _set_manual_input_visible(show_manual: bool, focus_it: bool = false) -> void:
	server.visible = show_manual
	if _signal_manual_input != null:
		_signal_manual_input.visible = show_manual
		if show_manual:
			if _signal_manual_input.text != server.text:
				_signal_manual_input.text = server.text
			if focus_it:
				_signal_manual_input.grab_focus()
	elif show_manual and focus_it:
		server.grab_focus()

func _on_picker_selected(i:int) -> void:
	last_error=""
	var url:String=str(picker.get_item_metadata(i))
	var manual:bool = i == picker.item_count - 1 and url.is_empty()
	_manual_selected = manual
	if not manual:
		server.text=url
	elif server.text in available:
		server.text=""
	_set_manual_input_visible(manual, manual)

func _mark_server_target(_value) -> void:
	_server_target_chosen = true
	_sync_server_picker()

func _on_server_picker_selected(i:int) -> void:
	var url:String=str(server_picker.get_item_metadata(i))
	if url.is_empty() or host_field==null or port_field==null:return
	var parsed:=_parse_url_host_port(url)
	if parsed.is_empty():return
	host_field.text=parsed.host
	port_field.value=parsed.port
	if host_field.owner != null and host_field.owner.has_method("_refresh"):
		host_field.text_changed.emit(parsed.host)

static func _parse_url_host_port(url:String) -> Dictionary:
	var pattern:=RegEx.new()
	pattern.compile("^(wss?)://([A-Za-z0-9.-]+|\\[[0-9a-fA-F:]+\\])(?::([0-9]{1,5}))?(?:/.*)?$")
	var m:=pattern.search(url)
	if m==null:return {}
	var scheme:=m.get_string(1)
	var host:=m.get_string(2).trim_prefix("[").trim_suffix("]")
	var port_str:=m.get_string(3)
	var port:=int(port_str) if not port_str.is_empty() else (443 if scheme=="wss" else DEFAULT_PORT)
	return {"scheme":scheme,"host":host,"port":port}

func _display_label(url:String, for_server_mode:bool) -> String:
	var p:=_parse_url_host_port(url)
	if p.is_empty():return url
	var tag:=""
	if p.host=="127.0.0.1" or p.host=="::1": tag=" (本机)"
	elif p.scheme=="ws": tag=" (局域网)"
	return ("%s:%d%s"%[p.host,p.port,tag]) if for_server_mode else (url+tag)

func rescan() -> void:
	_close_probes()
	_manual_selected=false
	checked.clear();available.clear();relay_available.clear()
	rescan_btn.disabled=true;rescan_btn.text="搜索中..."
	server_rescan_btn.disabled=true;server_rescan_btn.text="搜索中..."
	var now:=Time.get_ticks_msec()
	_reprobe_at=now+800
	deadline=now+2500
	_sync_server_picker()
	_apply_discovered()
	searcher.search()
	probe(remembered)
	probe("ws://127.0.0.1:%d"%DEFAULT_PORT)
	if host_field!=null and port_field!=null:
		var h:=host_field.text.strip_edges()
		if not h.is_empty():
			probe("ws://%s:%d"%[h,int(port_field.value)])

func _close_probes() -> void:
	searcher.udp.close()
	for ws in probes.values():ws.close()
	probes.clear()

func valid(url:String)->bool:
	return Endpoint.permitted(url)

func _connection_url() -> String:
	var address := server.text.strip_edges()
	if address.is_empty() or address.contains("://"):
		return address
	if address == "::1":
		address = "[::1]"
	var local_url := "ws://" + address
	if not valid(local_url):
		return "wss://" + address
	if address.is_valid_ip_address() or address == "[::1]":
		return "%s:%d" % [local_url, DEFAULT_PORT]
	return local_url

func probe(url:String):
	if not valid(url) or checked.has(url) or checked.size()>=24:return
	checked[url]=false
	var ws:=WebSocketPeer.new()
	if ws.connect_to_url(url)==OK:probes[url]=ws

func _process(_dt):
	if deadline==0:return
	var now:=Time.get_ticks_msec()
	if _reprobe_at>0 and now>=_reprobe_at:
		_reprobe_at=0;searcher.send_queries()
	for url in searcher.receive():probe(url)
	var added:=false
	for url in probes.keys():
		var ws:WebSocketPeer=probes[url];ws.poll()
		var st:=ws.get_ready_state()
		if st==WebSocketPeer.STATE_CLOSED:
			probes.erase(url);continue
		if st!=WebSocketPeer.STATE_OPEN:continue
		if not checked[url]:ws.send_text('{"kind":"service_info"}');checked[url]=true
		if ws.get_available_packet_count()>0:
			var reply=JSON.parse_string(ws.get_packet().get_string_from_utf8());ws.close();probes.erase(url)
			if reply is Dictionary and reply.get("kind")=="fatedom_service" and reply.get("version")==1 and not available.has(url):
				available.append(url);added=true
				if reply.get("relay", true) != false and not relay_available.has(url):
					relay_available.append(url)
	if added:
		_apply_discovered()
	if now<deadline:return
	deadline=0;_reprobe_at=0;_close_probes()
	rescan_btn.disabled=false;rescan_btn.text="重新搜索"
	server_rescan_btn.disabled=false;server_rescan_btn.text="搜索服务端"
	_apply_discovered()

func _url_rank(url:String) -> int:
	if url==remembered:return 0
	if url.begins_with("ws://192.168."):return 1
	if url.begins_with("ws://127.") or url.begins_with("ws://[::1]"):return 2
	if url.begins_with("ws://172.") or url.begins_with("ws://10."):return 3
	return 4

func _sort_available() -> void:
	available.sort_custom(func(a:String,b:String)->bool:
		var ra:=_url_rank(a);var rb:=_url_rank(b)
		return ra<rb if ra!=rb else a<b)
	relay_available.sort_custom(func(a:String,b:String)->bool:
		var ra:=_url_rank(a);var rb:=_url_rank(b)
		return ra<rb if ra!=rb else a<b)

func _apply_discovered() -> void:
	_sort_available()
	_sync_server_picker()
	picker.clear()
	if relay_available.is_empty():
		if _custom_signal_slot != null:
			if deadline > 0:
				picker.show()
				picker.disabled = true
				picker.add_item("正在自动扫描局域网 / 本机可用信令端…")
				picker.set_item_metadata(0, "")
				_set_manual_input_visible(false)
				if _signal_hint != null:
					_signal_hint.text = "正在扫描本机与局域网可用的信令服务（端口 %d / mDNS / 广播）…" % DEFAULT_PORT
			else:
				picker.hide()
				picker.disabled = false
				_set_manual_input_visible(true)
				if _signal_hint != null:
					_signal_hint.text = "未扫描到可用信令端。可重新搜索，或直接输入 IP 或域名。本机和局域网默认端口为 %d。" % DEFAULT_PORT
		else:
			picker.hide()
			if deadline==0:_set_manual_input_visible(true)
		return
	picker.disabled = false
	picker.show()
	picker.add_item("选择联机服务（已发现 %d 个）" % relay_available.size());picker.set_item_metadata(0,"")
	for url in relay_available:
		picker.add_item(_display_label(url,false));picker.set_item_metadata(picker.item_count-1,url)
	picker.add_item("手动填写");picker.set_item_metadata(picker.item_count-1,"")
	if _signal_hint != null:
		_signal_hint.text = "已自动扫描到 %d 个可用信令端，可直接创建房间或输入房间码加入；也可切换「手动填写」。" % relay_available.size()
	var current:String=server.text.strip_edges()
	if _manual_selected:
		picker.select(picker.item_count - 1)
		_set_manual_input_visible(true)
		return
	if not current.is_empty():
		var idx:int=relay_available.find(current)
		if idx >= 0:
			picker.select(idx + 1);_set_manual_input_visible(false)
		else:
			_manual_selected = true
			picker.select(picker.item_count - 1);_set_manual_input_visible(true)
		return
	if relay_available.size()==1:
		picker.select(1);server.text=relay_available[0];_set_manual_input_visible(false)
	elif not remembered.is_empty() and relay_available.has(remembered):
		picker.select(relay_available.find(remembered) + 1);server.text=remembered;_set_manual_input_visible(false)
	else:
		# 已有多个可用地址（常见于多网卡/本机+局域网）时，默认预选首选局域网/本机项，避免空白拦截。
		picker.select(1);server.text=relay_available[0];_set_manual_input_visible(false)

func _sync_server_picker() -> void:
	server_picker.clear()
	if available.is_empty():
		server_picker.add_item("正在检索可用服务端…" if deadline>0 else "未发现局域网服务端")
		server_picker.set_item_metadata(0,"")
		server_picker.disabled=true
		return
	server_picker.disabled=false
	server_picker.add_item("可用服务端（%d）"%available.size());server_picker.set_item_metadata(0,"")
	var cur_host:=host_field.text.strip_edges() if host_field!=null else ""
	var cur_port:=int(port_field.value) if port_field!=null else DEFAULT_PORT
	var matched:=0
	for i in available.size():
		var url:=available[i]
		server_picker.add_item(_display_label(url,true))
		server_picker.set_item_metadata(server_picker.item_count-1,url)
		var p:=_parse_url_host_port(url)
		if not p.is_empty() and p.host==cur_host and p.port==cur_port:
			matched=i+1
	if matched>0:
		server_picker.select(matched)
	elif not _server_target_chosen and _server_mode_visible and host_field!=null and port_field!=null and (cur_host.is_empty() or cur_host=="127.0.0.1"):
		server_picker.select(1)
		_on_server_picker_selected(1)

static func wire_code(text:String) -> String:
	return text.strip_edges().replace("-", "").replace(" ", "").to_lower()

static func display_code(code:String) -> String:
	return (code.left(4) + "-" + code.substr(4)).to_upper() if code.length() == 8 else code

func _invalid_url_reason(url:String) -> String:
	if url.is_empty():
		if picker.visible and available.size() >= 2 and picker.selected == 0:
			picker.grab_focus()
			return "发现多个联机服务，请先在下拉框中选择一个，或选「手动填写」输入地址"
		_set_manual_input_visible(true, true)
		if deadline > 0:
			return "正在搜索局域网联机服务，请稍候或直接填写地址（如 127.0.0.1）"
		return "请先填写信令服务的 IP 或域名，可指定端口（如 192.168.1.8:24680）"
	_set_manual_input_visible(true, true)
	if not url.begins_with("ws://") and not url.begins_with("wss://"):
		return "请填写 IP 或域名，完整地址仅支持 ws:// 或 wss://"
	if url.begins_with("ws://"):
		return "ws:// 仅允许本机或局域网数字 IP（如 ws://127.0.0.1:24680），域名或公网地址必须使用 wss://"
	return "联机服务地址格式无效，请检查协议、地址和端口"

func prepare(joining:bool)->bool:
	last_error=""
	if joining:
		var text:=room.text.strip_edges()
		if text.begins_with("fatedom://join/"):
			var parts:=text.trim_prefix("fatedom://join/").split("/")
			if parts.size()!=2 or not valid(parts[0].uri_decode()):
				last_error="邀请链接无效或联机服务地址不被允许（公网地址必须使用 wss://）"
				return false
			server.text=parts[0].uri_decode();text=parts[1]
		room.text = display_code(wire_code(text))
	var url:=_connection_url()
	if not valid(url):
		last_error=_invalid_url_reason(url)
		return false
	if url!=trusted and url!=_once:
		_pending_url=url;_pending_join=joining;_pending_code=room.text
		confirm.dialog_text="只连接你认识的联机服务：\n"+url+ ("\n这是未加密的局域网连接。" if url.begins_with("ws://") else "")
		confirm.reset_size()
		confirm.popup_centered()
		last_error="请在弹出的「确认联机服务」窗口中点击「信任并连接」"
		return false
	_once="";active_url=url
	return true

func _approved():
	if _connection_url()!=_pending_url or (_pending_join and room.text!=_pending_code):return
	_once=_pending_url
	connection_approved.emit(_pending_join)
	_once=""

func remember(url:String):
	if not valid(url) or url!=active_url or trusted==url:return
	var cfg:=ConfigFile.new();cfg.set_value("connection","url",url);cfg.set_value("connection","confirmed_url",url)
	if cfg.save(PREF)==OK:remembered=url;trusted=url

func created(code:String,url:String):
	remember(url);room.text=display_code(code)
	invite="fatedom://join/"+url.uri_encode()+"/"+code;copy.show();rotate.show()

func expired():
	invite="";copy.hide();room.clear();rotate.show()

func reset_room():
	expired();rotate.hide();active_url=""
