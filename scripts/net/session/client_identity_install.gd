extends RefCounted

## 将身份收件箱的意图安装到当前会话；调用前由会话核验消息来源。
static func receive(session, message:Dictionary) -> bool:
	if not session._identity_inbox.handles(message): return false
	var state:Dictionary = {"authority_host":session.authority_host != null,"server_request":not session._server_request.is_empty(),"identity_sent":session._identity_sent,"authenticated":session.identity_authenticated,"profile":session.identity_profile,"lan_context":session._lan_identity_context,"connection":session.transport.peer_id(),"data_revision":session.data_revision,"assets_installed":session._assets.is_installed() if message.get("kind") == "identity" else false,"resume_token_length":session.RESUME_TOKEN_BYTES * 2}
	var result:Dictionary = session._identity_inbox.receive(message,state,session.player_identity)
	if result.has("lan_context"): session._lan_identity_context = result.lan_context
	if result.has("authenticated"): session.identity_authenticated = result.authenticated
	if result.has("admin"): session.identity_is_admin = result.admin
	if result.has("request_floor"): session._seq = maxi(session._seq,result.request_floor)
	if result.has("inheritance_ticket"): session._inheritance_ticket = result.inheritance_ticket
	if result.has("resume_ticket"):
		session._resume_ticket = result.resume_ticket
		session._resume_inflight = false
	for intent in result.requests: session.request(intent.kind,intent.args)
	if result.has("candidates"): session.inheritance_candidates_received.emit(result.candidates)
	if result.has("inheritance_ticket"): session.inheritance_ticket_received.emit(session._inheritance_ticket.member)
	if result.get("changed",false): session.changed.emit()
	return true
