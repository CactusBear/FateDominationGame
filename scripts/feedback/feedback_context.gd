extends RefCounted

const LOBBY = 'res://scripts/net/session/lobby_session.gd'
const REPLAY = 'res://scripts/main_menu/replay_board_session.gd'

static func session_for(scene:Node):
	if scene == null: return null
	for key in ['network_session','session','_board_session']:
		if key in scene:
			var session = scene.get(key)
			if session is RefCounted and session.get_script() != null and session.get_script().resource_path in [LOBBY,REPLAY]:
				return session
	return null

static func fields(source:Dictionary, keys:Array) -> Dictionary:
	var result := {}
	for key in keys:
		if typeof(source.get(key)) in [TYPE_BOOL,TYPE_INT,TYPE_FLOAT,TYPE_STRING,TYPE_STRING_NAME]:
			result[key] = source[key]
	return result

static func collect(session) -> Dictionary:
	if session == null: return {'available':false}
	var view:Dictionary = session.read_match()
	var pending:Dictionary = session.read_pending()
	var actions:Dictionary = session.read_actions()
	var result := fields(view,['observer','seq','round','phase','current_player','game_over'])
	result.available = not view.is_empty()
	result.recent = view.get('public_log',view.get('log',[])).slice(-40)
	if session.get_script().resource_path == REPLAY:
		result.replay = true
		return result
	result.connection = {'local':session.local_solo,'host_mode':session.view.get('authority_host_mode',session.authority_host_mode),
		'peer':session.peer_id(),'live':session.match_connection_live(),'worker_ready':session.server_worker_ready(),
		'reconnecting':session.is_reconnecting(),'data_revision':session.data_revision,
		'room':fields(session.view,['owner','phase','revision','feedback_instance']),'program':session.program_version()}
	if session.authority_host != null:
		result.connection.host = fields(session.authority_host.diagnostics(),['instance_id','worker_ready','worker_crash_waiting'])
	result.pending = fields(pending,['id','kind','type','player','player_id','seq','min','max'])
	result.pending.active = not pending.is_empty()
	result.paused = []
	for key in ['guard','connection_wait','exit_vote']:
		if actions.get(key,{}).get('paused',false): result.paused.append(key)
	if actions.get('management_paused',false): result.paused.append('management')
	return result
