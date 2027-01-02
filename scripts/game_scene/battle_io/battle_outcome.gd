extends RefCounted

## 个人淘汰只触发本机结算。全局终局的战果榜仍由战板展示。
const Settlement = preload("res://scripts/game_scene/v2/match_settlement.gd")
var panel: Control
var _eliminated := -1
var _spectating := false
var _finished := -1
var _final: Dictionary = {}
var _returning := false

## 终局快照和 match_reset 可能在同一次网络轮询到达，只保留本人结算所需的视图。
func capture(view: Dictionary) -> void:
	if view.is_empty(): return
	if not view.get("game_over", false) or view.get("observer", -1) < 0:
		_final = {}
		_returning = false
		return
	_final = {"game_over":true, "observer":view.observer, "players":view.players}

func waiting_for_return() -> bool:
	return not _final.is_empty() and not _returning

func result_or(view: Dictionary) -> Dictionary:
	return _final if view.is_empty() and waiting_for_return() else view

func sync(board, view: Dictionary) -> void:
	var session = board.network_session
	var observer: int = view.get("observer", -1)
	if observer < 0 or session == null or session.get("read_only_replay") == true:
		_final = {}
		_clear_panel()
		return
	capture(view)
	var player: Dictionary = {}
	for row in view.get("players", []):
		if row.id == observer:
			player = row
			break
	if player.is_empty(): return
	if player.get("is_out", false) and session.get_meta("resume_spectating", -1) == observer:
		session.remove_meta("resume_spectating")
		_eliminated = observer
		_spectating = true
	var ended: bool = view.get("game_over", false)
	if ended:
		if _finished == observer: return
		_finished = observer
		_clear_panel()
		if _eliminated == observer and _spectating and not player.get("is_victory", false):
			if not session.local_solo:
				board._request_finished_lobby.call_deferred(true)
			return
	else:
		_finished = -1
		if not player.get("is_out", false):
			_eliminated = -1
			_spectating = false
			_clear_panel()
			return
		if _eliminated == observer: return
		_eliminated = observer
		_spectating = false
		_clear_panel()
	var layer := CanvasLayer.new()
	layer.name = "MatchOutcome"
	layer.layer = 110
	board.add_child(layer)
	panel = Settlement.new()
	layer.add_child(panel)
	panel.continued.connect(layer.queue_free)
	if not ended:
		panel.continued.connect(func(): _spectating = true)
	panel.return_requested.connect(board._request_finished_lobby)
	panel.setup(view, "返回主菜单" if session.local_solo else "返回房间")

func _clear_panel() -> void:
	if is_instance_valid(panel):
		panel.get_parent().queue_free()
	panel = null

func refresh_buttons(scores: Control, session, lifecycle, ended: bool) -> void:
	var solo: bool = session == null or session.local_solo
	var leaving: bool = lifecycle != null and lifecycle.pending()
	var unknown: bool = lifecycle != null and lifecycle.outcome_unknown()
	var may_leave := ended or _eliminated >= 0 or waiting_for_return()
	var main := scores.get_node("ReturnActions/ReturnToMainMenu") as Button
	main.visible = solo and may_leave
	var lobby := scores.get_node("ReturnActions/ReturnToLobby") as Button
	lobby.visible = not solo and may_leave
	if not lobby.visible: return
	lobby.disabled = leaving or unknown or session.read_actions().get("management_paused", false)
	lobby.text = "执行结果未知" if unknown else ("正在返回房间…" if leaving else "返回房间")

func return_from_match(board, lifecycle, from_spectating := false) -> void:
	var session = board.network_session
	if session == null or session.local_solo:
		board._return_to_main_menu.call_deferred()
	elif lifecycle != null:
		_returning = true
		if not from_spectating and session.view.get("phase") == "playing" and session.view.get("owner") == session.peer_id() and session.read_match().get("game_over", false):
			lifecycle.request_lobby()
			if not lifecycle.pending(): _returning = false
		else:
			lifecycle.return_to_running_room()
