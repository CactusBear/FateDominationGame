extends Node
const PREF := "user://last_room_service.cfg"
var server:LineEdit
var room:LineEdit
var picker:=OptionButton.new()
var copy:=Button.new()
var searcher=preload("res://scripts/net/p2p/room_service_discovery.gd").new()
var probes:Dictionary={}
var checked:Dictionary={}
var available:Array[String]=[]
var remembered:=""
var deadline:=0
var invite:=""
var trusted := ""
var active_url := ""
var confirm := ConfirmationDialog.new()
var rotate := Button.new()
signal renew_requested
signal connection_approved(joining:bool)
var _pending_url := ""
var _pending_join := false
var _once := ""
var _pending_code := ""

func setup(field:LineEdit, input:LineEdit):
	server=field;room=input
	var row:=field.get_parent();row.add_child(picker);row.add_child(copy)
	picker.hide();copy.text="复制邀请";copy.hide();copy.pressed.connect(func():DisplayServer.clipboard_set(invite))
	picker.item_selected.connect(func(i):server.text=picker.get_item_metadata(i);server.visible=server.text.is_empty())
	var cfg:=ConfigFile.new()
	row.add_child(rotate);rotate.text="更换房间码";rotate.hide();rotate.pressed.connect(func():renew_requested.emit())
	add_child(confirm);confirm.title="确认联机服务";confirm.ok_button_text="信任并连接";confirm.cancel_button_text="取消"
	confirm.confirmed.connect(_approved)
	if cfg.load(PREF)==OK:
		remembered=str(cfg.get_value("connection","url",""))
		trusted=str(cfg.get_value("connection","confirmed_url",""))
	server.hide();server.placeholder_text="填写联机服务地址";room.placeholder_text="粘贴邀请链接或输入房间码"
	searcher.search();probe(remembered);deadline=Time.get_ticks_msec()+2500

func valid(url:String)->bool:
	return preload("res://scripts/net/p2p/room_service_endpoint.gd").permitted(url)

func probe(url:String):
	if not valid(url) or checked.has(url) or checked.size()>=16:return
	checked[url]=false
	var ws:=WebSocketPeer.new()
	if ws.connect_to_url(url)==OK:probes[url]=ws

func _process(_dt):
	if deadline==0:return
	for url in searcher.receive():probe(url)
	for url in probes.keys():
		var ws:WebSocketPeer=probes[url];ws.poll()
		if ws.get_ready_state()!=WebSocketPeer.STATE_OPEN:continue
		if not checked[url]:ws.send_text('{"kind":"service_info"}');checked[url]=true
		if ws.get_available_packet_count()>0:
			var reply=JSON.parse_string(ws.get_packet().get_string_from_utf8());ws.close();probes.erase(url)
			if reply is Dictionary and reply.get("kind")=="fatedom_service" and reply.get("version")==1:available.append(url)
	if Time.get_ticks_msec()<deadline:return
	deadline=0;searcher.udp.close()
	for ws in probes.values():ws.close()
	probes.clear()
	if not server.text.is_empty():return
	if available.size()==0:server.show();return
	picker.show();picker.add_item("选择联机服务");picker.set_item_metadata(0,"")
	for url in available:picker.add_item(url);picker.set_item_metadata(picker.item_count-1,url)
	picker.add_item("手动填写");picker.set_item_metadata(picker.item_count-1,"")
	if available.size()==1:picker.select(1);server.text=available[0]

static func wire_code(text:String) -> String:
	return text.strip_edges().replace("-", "").replace(" ", "").to_lower()

static func display_code(code:String) -> String:
	return (code.left(4) + "-" + code.substr(4)).to_upper() if code.length() == 8 else code

func prepare(joining:bool)->bool:
	if joining:
		var text:=room.text.strip_edges()
		if text.begins_with("fatedom://join/"):
			var parts:=text.trim_prefix("fatedom://join/").split("/")
			if parts.size()!=2 or not valid(parts[0].uri_decode()):return false
			server.text=parts[0].uri_decode();text=parts[1]
		room.text = display_code(wire_code(text))
	if not valid(server.text.strip_edges()):
		if deadline==0 and available.size()<2:server.show()
		return false
	var url:=server.text.strip_edges()
	if url!=trusted and url!=_once:
		_pending_url=url;_pending_join=joining;_pending_code=room.text
		confirm.dialog_text="只连接你认识的联机服务：\n"+url+ ("\n这是未加密的局域网连接。" if url.begins_with("ws://") else "")
		confirm.popup_centered();return false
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
