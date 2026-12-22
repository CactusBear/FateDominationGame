extends Node
const PREF := "user://last_room_service.cfg"
const DEFAULT_PORT := 24680
var server:LineEdit
var room:LineEdit
var host_field:LineEdit
var port_field:SpinBox
var picker:=OptionButton.new()
var server_picker:=OptionButton.new()
var server_rescan_btn:=Button.new()
var copy:=Button.new()
var rescan_btn:=Button.new()
var searcher=preload("res://scripts/net/p2p/room_service_discovery.gd").new()
var probes:Dictionary={}
var checked:Dictionary={}
var available:Array[String]=[]
var relay_available:Array[String]=[]
var remembered:=""
var deadline:=0
var _reprobe_at:=0
var _server_mode_visible:=false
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
	var row:=field.get_parent();row.add_child(picker);row.add_child(rescan_btn);row.add_child(copy)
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
	server.hide();server.placeholder_text="联机服务地址，如 ws://127.0.0.1:24680 或 wss://..."
	room.placeholder_text="粘贴邀请链接或输入房间码"
	if address_field!=null and port_box!=null:
		bind_server_target(address_field,port_box)
	rescan()

func on_mode_changed(server_mode:bool, signaling_mode:bool) -> void:
	set_server_mode_visible(server_mode)
	if signaling_mode and available.is_empty() and deadline==0:
		rescan()

func bind_server_target(address_field:LineEdit, port_box:SpinBox) -> void:
	host_field=address_field;port_field=port_box
	var row:=address_field.get_parent()
	row.add_child(server_picker);row.add_child(server_rescan_btn)
	var idx:=address_field.get_index()
	row.move_child(server_picker,idx);row.move_child(server_rescan_btn,idx+1)
	server_picker.custom_minimum_size=Vector2(210,0)
	server_picker.item_selected.connect(_on_server_picker_selected)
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

func _on_picker_selected(i:int) -> void:
	last_error=""
	var url:String=str(picker.get_item_metadata(i))
	var manual:bool = i == picker.item_count - 1 and url.is_empty()
	_manual_selected = manual
	if not manual:
		server.text=url
	elif server.text in available:
		server.text=""
	server.visible = manual
	if manual:
		server.grab_focus()

func _on_server_picker_selected(i:int) -> void:
	var url:String=str(server_picker.get_item_metadata(i))
	if url.is_empty() or host_field==null or port_field==null:return
	var parsed:=_parse_url_host_port(url)
	if parsed.is_empty():return
	host_field.text=parsed.host
	port_field.value=parsed.port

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
	_sync_server_picker()
	searcher.search()
	probe(remembered)
	probe("ws://127.0.0.1:%d"%DEFAULT_PORT)
	if host_field!=null and port_field!=null:
		var h:=host_field.text.strip_edges()
		if not h.is_empty():
			probe("ws://%s:%d"%[h,int(port_field.value)])
	var now:=Time.get_ticks_msec()
	_reprobe_at=now+800
	deadline=now+2500

func _close_probes() -> void:
	searcher.udp.close()
	for ws in probes.values():ws.close()
	probes.clear()

func valid(url:String)->bool:
	return preload("res://scripts/net/p2p/room_service_endpoint.gd").permitted(url)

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
		picker.hide()
		if deadline==0:server.show()
		return
	picker.show()
	picker.add_item("选择联机服务");picker.set_item_metadata(0,"")
	for url in relay_available:
		picker.add_item(_display_label(url,false));picker.set_item_metadata(picker.item_count-1,url)
	picker.add_item("手动填写");picker.set_item_metadata(picker.item_count-1,"")
	var current:String=server.text.strip_edges()
	if _manual_selected:
		picker.select(picker.item_count - 1)
		server.show()
		return
	if not current.is_empty():
		var idx:int=relay_available.find(current)
		if idx >= 0:
			picker.select(idx + 1);server.hide()
		else:
			_manual_selected = true
			picker.select(picker.item_count - 1);server.show()
		return
	if relay_available.size()==1:
		picker.select(1);server.text=relay_available[0];server.hide()
	elif not remembered.is_empty() and relay_available.has(remembered):
		picker.select(relay_available.find(remembered) + 1);server.text=remembered;server.hide()
	else:
		# 已有多个可用地址（常见于多网卡/本机+局域网）时，默认预选首选局域网/本机项，避免空白拦截。
		picker.select(1);server.text=relay_available[0];server.hide()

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
	elif _server_mode_visible and host_field!=null and port_field!=null and (cur_host.is_empty() or cur_host=="127.0.0.1"):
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
		server.show();server.grab_focus()
		if deadline > 0:
			return "正在搜索局域网联机服务，请稍候或直接填写地址（如 ws://127.0.0.1:24680）"
		return "请先填写联机服务地址（本机/局域网如 ws://127.0.0.1:24680，公网必须使用 wss://）"
	server.show();server.grab_focus()
	if not url.begins_with("ws://") and not url.begins_with("wss://"):
		return "联机服务地址须以 ws://（本机/局域网 IP）或 wss://（公网）开头，例如 ws://127.0.0.1:24680"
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
	var url:=server.text.strip_edges()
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
	if server.text.strip_edges()!=_pending_url or (_pending_join and room.text!=_pending_code):return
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
