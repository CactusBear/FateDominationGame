extends RefCounted

# Never classify a hostname as private by resolving it and then reconnecting by name.
# Plain WebSocket is allowed only for canonical, literal LAN or loopback addresses.
static func permitted(url:String) -> bool:
	if url.length() > 1024: return false
	var pattern := RegEx.new()
	pattern.compile("^(wss?)://([A-Za-z0-9.-]+|\\[[0-9a-fA-F:]+\\])(?::([0-9]{1,5}))?(/[A-Za-z0-9._~/-]*)?$")
	var parts := pattern.search(url)
	if parts == null or parts.get_string() != url: return false
	var port := parts.get_string(3)
	if not port.is_empty() and (int(port) < 1 or int(port) > 65535): return false
	var host := parts.get_string(2)
	if parts.get_string(1) == "wss": return true
	if host == "[::1]": return true
	var octets := host.split(".")
	if octets.size() != 4: return false
	for part in octets:
		if str(int(part)) != part or int(part) < 0 or int(part) > 255: return false
	var first := int(octets[0]); var second := int(octets[1])
	return first in [10,127] or (first == 192 and second == 168) or (first == 172 and second >= 16 and second <= 31)
