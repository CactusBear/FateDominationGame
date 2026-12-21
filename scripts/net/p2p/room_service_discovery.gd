extends RefCounted

# DNS-SD PTR query with the unicast-response bit. Advertise only the interface
# on which the service actually listens; no external resolver is involved.
const GROUP := "224.0.0.251"
const SERVICE := "_fatedom-v1._tcp.local"
var udp := PacketPeerUDP.new()
var broadcast := PacketPeerUDP.new()
const LAN_PORT := 42678
var port := 0
var bound := ""
var query := PackedByteArray()

func labels(text:String) -> PackedByteArray:
	var out:=PackedByteArray()
	for part in text.split("."):
		out.append(part.length()); out.append_array(part.to_ascii_buffer())
	out.append(0)
	return out

func question() -> PackedByteArray:
	var packet:=PackedByteArray([0,0,0,0,0,1,0,0,0,0,0,0])
	packet.append_array(labels(SERVICE)); packet.append_array(PackedByteArray([0,12,128,1]))
	return packet

func _is_private_ipv4(ip:String) -> bool:
	var octets:=ip.split(".")
	if octets.size()!=4:return false
	for part in octets:
		if str(int(part))!=part or int(part)<0 or int(part)>255:return false
	var first:=int(octets[0]);var second:=int(octets[1])
	return first==10 or (first==192 and second==168) or (first==172 and second>=16 and second<=31)

func send_queries() -> bool:
	var packet:=question()
	var sent:=false
	udp.set_dest_address(GROUP,5353)
	sent = udp.put_packet(packet)==OK or sent
	udp.set_broadcast_enabled(true)
	udp.set_dest_address("255.255.255.255",LAN_PORT)
	sent = udp.put_packet(packet)==OK or sent
	# 本机与各私网网卡定向探测：避免代理 TUN/虚拟网卡（如 198.18.0.1）截走受限广播。
	var targets:Array[String]=["127.0.0.1"]
	for iface in IP.get_local_interfaces():
		for raw_ip in iface.addresses:
			var ip:String=str(raw_ip)
			if not _is_private_ipv4(ip):continue
			if not targets.has(ip):targets.append(ip)
			var parts:PackedStringArray=ip.split(".")
			var subnet_bcast:="%s.%s.%s.255"%[parts[0],parts[1],parts[2]]
			if not targets.has(subnet_bcast):targets.append(subnet_bcast)
	for dest in targets:
		udp.set_dest_address(dest,LAN_PORT)
		sent = udp.put_packet(packet)==OK or sent
	return sent

func search() -> bool:
	udp.close()
	if udp.bind(0,"0.0.0.0")!=OK:return false
	return send_queries()

func advertise(address:String, service_port:int) -> void:
	if address.begins_with("127.") or address=="::1":return
	bound=address;port=service_port;query=question()
	broadcast.bind(LAN_PORT,"0.0.0.0" if address=="*" else address)
	if udp.bind(5353,"0.0.0.0")!=OK:return
	for iface in IP.get_local_interfaces():
		for ip in iface.addresses:
			if not ip.contains(":") and not ip.begins_with("127.") and (bound in ["*","0.0.0.0"] or bound==ip):
				udp.join_multicast_group(GROUP,iface.name);break

func poll_server() -> void:
	_reply(udp);_reply(broadcast)

func _reply(socket:PacketPeerUDP) -> void:
	for i in mini(8,socket.get_available_packet_count()):
		var request:=socket.get_packet();var ip:=socket.get_packet_ip();var dest:=socket.get_packet_port()
		if request!=query:continue
		var instance:=labels("Room-"+str(port)+"."+SERVICE)
		var target:=labels("fatedom-"+str(port)+".local")
		var packet:=PackedByteArray([0,0,132,0,0,0,0,1,0,0,0,1]);packet.append_array(labels(SERVICE));packet.append_array(PackedByteArray([0,12,0,1,0,0,0,10,0,instance.size()]));packet.append_array(instance);packet.append_array(instance);packet.append_array(PackedByteArray([0,33,0,1,0,0,0,10,0,6+target.size(),0,0,0,0,port>>8,port&255]));packet.append_array(target)
		socket.set_dest_address(ip,dest);socket.put_packet(packet)

func receive() -> Array[String]:
	var found:Array[String]=[]
	for i in mini(16,udp.get_available_packet_count()):
		var p:=udp.get_packet();var ip:=udp.get_packet_ip();var name:=labels(SERVICE);var at:=12+name.size()
		if udp.get_packet_port() not in [5353,LAN_PORT] or p.size()<at+11 or p[2]!=132 or p.slice(12,at)!=name or p[at+1]!=12:continue
		var n:=int(p[at+9]);var srv:=at+10+2*n
		if n<1 or p.size()<srv+17 or p.slice(at+10,at+10+n)!=p.slice(at+10+n,srv) or p[srv+1]!=33:continue
		var remote_port:=int(p[srv+14])*256+int(p[srv+15]);if remote_port>0:found.append("ws://%s:%d"%[ip,remote_port])
	return found
