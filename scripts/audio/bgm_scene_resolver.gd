extends RefCounted

## 纯只读场景与对局状态解析器：将当前主场景映射为 BGM 逻辑槽位，不持有音频或规则写权限。
## 返回字段：
##   slot: String      - 逻辑槽位名（opening / main_menu / selection / battle / climax / victory / eliminated / ""）
##   in_match: bool    - 当前是否处于对局/回看战板上下文中（用于控制多候选战斗曲的每局锁定）
##   match_key: int    - 当前对局上下文标识（新开局或回看切换存档时变化）
##   fade_out: bool    - 为 true 时表示应平滑淡出当前 BGM（例如战斗结算动画期间）

const SCENE_OPENING := "opening_background.tscn"
const SCENE_MAIN_MENU := "main_menu.tscn"
const SCENE_SELECTION := "selection_screen.tscn"
const SCENE_LOBBY := "multiplayer_lobby.tscn"
const SCENE_BATTLE := "battle_board_v2.tscn"
const SCENE_REPLAY := "replay_viewer.tscn"
const SCENE_EDITOR := "json_maker.tscn"


static func resolve(current_scene: Node) -> Dictionary:
	if current_scene == null or not is_instance_valid(current_scene):
		return {"slot": "", "in_match": false, "match_key": 0}
	var file_name := String(current_scene.scene_file_path).get_file()
	if file_name == SCENE_OPENING or current_scene.name == "OpeningBackground":
		return {"slot": "opening", "in_match": false, "match_key": 0}
	if file_name == SCENE_MAIN_MENU:
		return {"slot": "main_menu", "in_match": false, "match_key": 0}
	if file_name == SCENE_EDITOR:
		return {"slot": "", "in_match": false, "match_key": 0, "fade_out": true}
	if file_name == SCENE_SELECTION:
		return {"slot": "selection", "in_match": false, "match_key": 0}
	if file_name == SCENE_LOBBY:
		return _resolve_lobby(current_scene)
	if file_name == SCENE_BATTLE:
		return _resolve_battle_board(current_scene, false)
	if file_name == SCENE_REPLAY:
		return _resolve_replay_viewer(current_scene)
	return {"slot": "", "in_match": false, "match_key": 0}


static func resolve_from_match_view(view: Dictionary, fallback_slot: String = "battle") -> String:
	if view.is_empty():
		return fallback_slot
	var observer := int(view.get("observer", -1))
	var players: Array = view.get("players", [])
	var mine: Dictionary = _find_player(players, observer)
	var game_over := bool(view.get("game_over", false))
	if game_over:
		if not mine.is_empty():
			return "victory" if bool(mine.get("is_victory", false)) else "eliminated"
		for player in players:
			if player is Dictionary and bool(player.get("is_victory", false)):
				return "victory"
		return "eliminated"
	if not mine.is_empty() and bool(mine.get("is_out", false)):
		return "eliminated"
	var cur_round := int(view.get("round", 0))
	var state: Dictionary = view.get("state", {}) if view.get("state") is Dictionary else {}
	var climax_rounds: Array = state.get("climax_rounds", []) if state.get("climax_rounds") is Array else []
	if _round_in_list(cur_round, climax_rounds):
		return "climax"
	return "battle"


static func _resolve_lobby(lobby: Node) -> Dictionary:
	var session = lobby.get("session")
	if session != null:
		var view = session.get("view")
		if view is Dictionary and str(view.get("phase", "")) == "selecting":
			return {"slot": "selection", "in_match": false, "match_key": 0}
	return {"slot": "main_menu", "in_match": false, "match_key": 0}


static func _resolve_replay_viewer(viewer: Node) -> Dictionary:
	var board := _find_battle_board(viewer)
	if board == null:
		return {"slot": "main_menu", "in_match": false, "match_key": 0}
	return _resolve_battle_board(board, true)


static func _resolve_battle_board(board: Node, is_replay: bool) -> Dictionary:
	var session = board.get("network_session")
	var view: Dictionary = {}
	var match_key: int = board.get_instance_id()
	if session != null and session.has_method("read_match"):
		var raw = session.call("read_match")
		if raw is Dictionary:
			view = raw
		match_key = session.get_instance_id()
	elif not is_replay:
		view = _fallback_offline_view()
	# 逐区弹动画（ScoreReveal）期间保持静音（淡出 BGM），进入战报界面（_broadcast_reveal_done）后再播放 BGM。
	if board.get("_broadcast_active") and not bool(board.get("_broadcast_reveal_done")):
		return {"slot": "", "in_match": true, "match_key": match_key, "fade_out": true}
	if view.is_empty():
		return {
			"slot": "main_menu" if is_replay else "battle",
			"in_match": not is_replay,
			"match_key": 0 if is_replay else match_key,
			"fade_out": false,
		}
	return {
		"slot": resolve_from_match_view(view, "battle"),
		"round": int(view.get("round", 0)),
		"in_match": true,
		"match_key": match_key,
		"fade_out": false,
	}


static func _find_battle_board(root: Node) -> Node:
	var direct := root.get_node_or_null("BoardHost/BattleBoardV2")
	if direct != null:
		return direct
	for child in root.get_children():
		if String(child.scene_file_path).get_file() == SCENE_BATTLE:
			return child
		var nested := _find_battle_board(child)
		if nested != null:
			return nested
	return null


static func _find_player(players: Array, observer: int) -> Dictionary:
	if observer < 0:
		return {}
	for player in players:
		if player is Dictionary and int(player.get("id", -1)) == observer:
			return player
	return {}


static func _round_in_list(cur_round: int, rounds: Array) -> bool:
	for item in rounds:
		if int(item) == cur_round:
			return true
	return false


static func _fallback_offline_view() -> Dictionary:
	if GameProgress == null or GameData == null:
		return {}
	if GameData.player_data_library.is_empty():
		return {}
	var players: Array = []
	for pid in GameData.player_data_library:
		var data: Dictionary = GameData.player_data_library[pid]
		players.append({
			"id": int(pid),
			"is_out": bool(data.get("is_out", false)),
			"is_victory": bool(data.get("is_victory", false)),
		})
	return {
		"observer": int(GameData.player_id),
		"round": int(GameProgress.current_round),
		"game_over": bool(GameProgress.is_game_over),
		"players": players,
		"state": {
			"climax_rounds": GameProgress.climax_schedule.keys(),
		},
	}
