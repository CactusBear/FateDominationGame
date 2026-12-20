extends RefCounted

## 本机房间组合根（D90.19-115/116）：把本机单机局装成一个进程内的房主会话。
## 只做组装：建回环线的房主端、建会话与房间、把选人界面已选完的结果交给会话开局；不含任何规则、不选人、不碰界面。
## 房主会话兼本机玩家（和联机房主同形态：战板拿它当 network_session，命令走本地通道）；回环线不对外开放，只为会话的传输层有个已连接的房主端。
const Hub = preload("res://scripts/net/transport/loopback_hub.gd")
const SESSION = preload("res://scripts/net/session/lobby_session.gd")

var error: String = ""

## rules：选完的选人规则对象；local_id：本机玩家的玩家编号；name：房主显示名；
## settings：房间设置（至少 selection_mode；人数/AI 数缺省时按选人结果推出：容量＝玩家数、AI 数＝玩家数-1）。
## archive_root：空串使用单机存档目录；调用方可显式指定隔离目录。
## 成功返回已开局的会话，失败返回 null 并在 error 里写原因（会话已被关闭）。
func open(rules, local_id: int, name: String, settings: Dictionary = {}, archive_root: String = "", broadcast_confirmation: bool = true):
	error = ""
	if rules == null or not rules.has_method("is_complete") or not rules.is_complete():
		error = "选人尚未完成"
		return null
	var players: Array = rules.player_ids.duplicate()
	if not players.has(local_id):
		error = "本机玩家不在选人结果里"
		return null
	var seats: Dictionary = {}
	for id in players:
		seats[id] = 1 if id == local_id else 0
	var room_settings: Dictionary = settings.duplicate(true)
	if not room_settings.has("capacity"): room_settings["capacity"] = players.size()
	if not room_settings.has("minimum"): room_settings["minimum"] = 1
	if not room_settings.has("ai_count"): room_settings["ai_count"] = players.size() - 1
	if not room_settings.has("spectator_limit"): room_settings["spectator_limit"] = 0
	var session = SESSION.new()
	var host_peer = Hub.new().create_host()
	if host_peer == null:
		error = "无法建立本机连接"
		return null
	session.archive_root = archive_root if not archive_root.is_empty() else preload("res://scripts/match/archive_locations.gd").LOCAL
	if session.host_peer(host_peer, name, room_settings) != OK:
		error = session.error
		session.close()
		return null
	if broadcast_confirmation and not session.declare_broadcast_confirmation(true):
		error = "播报确认能力声明失败"
		session.close()
		return null
	var begun: Error = session.begin_local_match(rules, seats)
	if begun != OK:
		error = session.error if not session.error.is_empty() else "本机房间开局失败"
		session.close()
		return null
	return session
