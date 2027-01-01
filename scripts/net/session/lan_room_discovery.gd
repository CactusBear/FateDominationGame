extends RefCounted

# 每个本机房间独占一个发现端口。查询使用独立的临时端口，刷新不影响应答。
const FIRST_PORT := 42720
const PORT_COUNT := 16
const MAX_ROOMS := 128
const SCAN_MS := 1000
const PREFIX := "FateDom-LAN/1 "
const TOKEN_LENGTH := 32

var rooms:Array[Dictionary] = []
var scanning := false
var _host := PacketPeerUDP.new()
var _browser := PacketPeerUDP.new()
var _listing := ""
var _question := ""
var _deadline := 0

func advertise(room_id:String, room_name:String, port:int, bind_address:String) -> Error:
	if not _valid_listing(room_id, room_name, port):
		return ERR_INVALID_PARAMETER
	if bind_address == "*":
		bind_address = "0.0.0.0"
	if not bind_address.is_valid_ip_address() or bind_address.contains(":"):
		return ERR_INVALID_PARAMETER
	_host.close()
	for offset in PORT_COUNT:
		var candidate := FIRST_PORT + (port + offset) % PORT_COUNT
		if candidate != port and _host.bind(candidate, bind_address) == OK:
			_listing = "\n%s\n%s\n%d" % [room_id, room_name, port]
			return OK
	return ERR_CANT_CREATE

func refresh() -> Error:
	_stop_scan()
	rooms.clear()
	var result := _browser.bind(0, "0.0.0.0")
	if result != OK:
		return result
	_browser.set_broadcast_enabled(true)
	_question = PREFIX + Crypto.new().generate_random_bytes(16).hex_encode()
	var packet := _question.to_utf8_buffer()
	var targets := PackedStringArray(["127.0.0.1", "255.255.255.255"])
	# 定向查询本机网卡，覆盖仅监听指定局域网地址的房主。
	for address in IP.get_local_addresses():
		if not _local_ipv4(address) or address.begins_with("127."):
			continue
		if address not in targets:
			targets.append(address)
		# 与 P2P 服务发现一致，为受限广播被虚拟网卡截走的常见 /24 网络补发。
		var subnet := address.rsplit(".", true, 1)[0] + ".255"
		if subnet not in targets:
			targets.append(subnet)
	for target in targets:
		for port in range(FIRST_PORT, FIRST_PORT + PORT_COUNT):
			if _browser.set_dest_address(target, port) == OK and _browser.put_packet(packet) == OK:
				scanning = true
	if not scanning:
		_stop_scan()
		return ERR_CANT_CONNECT
	_deadline = Time.get_ticks_msec() + SCAN_MS
	return OK

func poll() -> void:
	if _host.is_bound():
		for i in mini(16, _host.get_available_packet_count()):
			var query := _read(_host)
			if query.length() != PREFIX.length() + TOKEN_LENGTH or not query.begins_with(PREFIX):
				continue
			if not query.substr(PREFIX.length()).is_valid_hex_number(false):
				continue
			if _host.set_dest_address(_host.get_packet_ip(), _host.get_packet_port()) == OK:
				_host.put_packet((query + _listing).to_utf8_buffer())
	if scanning:
		for i in mini(64, _browser.get_available_packet_count()):
			var response := _read(_browser)
			var source := _browser.get_packet_port()
			if source >= FIRST_PORT and source < FIRST_PORT + PORT_COUNT:
				_accept(response, _browser.get_packet_ip())
		if Time.get_ticks_msec() >= _deadline:
			_stop_scan()

func close() -> void:
	_host.close()
	_listing = ""
	_stop_scan()
	rooms.clear()

func _stop_scan() -> void:
	_browser.close()
	_question = ""
	scanning = false

func _read(socket:PacketPeerUDP) -> String:
	var packet := socket.get_packet()
	if packet.size() > 1024 or not _local_ipv4(socket.get_packet_ip()):
		return ""
	var text := packet.get_string_from_utf8()
	if text.to_utf8_buffer() != packet:
		return ""
	return text

func _accept(response:String, address:String) -> void:
	var fields := response.split("\n")
	if fields.size() != 4 or fields[0] != _question or fields[3].length() > 5:
		return
	var port := fields[3].to_int()
	if str(port) != fields[3] or not _valid_listing(fields[1], fields[2], port):
		return
	# 同一房间可经回环和多张网卡应答。优先保留本机回环地址。
	for room in rooms:
		if room.id == fields[1] and room.port == port:
			if address.begins_with("127."):
				room.address = address
			return
	if rooms.size() < MAX_ROOMS:
		rooms.append({"id":fields[1], "name":fields[2], "address":address, "port":port})

func _valid_listing(id:String, title:String, port:int) -> bool:
	return port > 0 and port <= 65535 and id.length() <= 96 and title.length() <= 128 \
		and not id.strip_edges().is_empty() and not title.strip_edges().is_empty() \
		and id == id.strip_escapes() and title == title.strip_escapes()

func _local_ipv4(address:String) -> bool:
	# 地址只来自系统网卡或数据包来源，不接受报文内指定的跳转地址。
	if address.contains(":"):
		return false
	if address.begins_with("172."):
		var second := address.get_slice(".", 1).to_int()
		return second >= 16 and second <= 31
	return address.begins_with("127.") or address.begins_with("10.") \
		or address.begins_with("192.168.") or address.begins_with("169.254.")
