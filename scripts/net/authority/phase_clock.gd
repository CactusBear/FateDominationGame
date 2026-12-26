extends RefCounted

## 权威端保留小数秒。只同步显示值，不为每秒读数重发对局视图或作废在途命令。
const DEFAULTS := {"prepare":60, "outpost":90, "action":180, "battle":90}
const MIN_SECONDS := 1
const MAX_SECONDS := 3600
var display: Dictionary = {}
var _phase_key: Array = []
var _balances: Dictionary = {}
var _generation := -1
var _last_recipients: Array = []
var _blocked_revision := -1
var _reason := ""
var _forced := {}

static func valid(value: Variant) -> bool:
	if not value is Dictionary or value.size() != DEFAULTS.size(): return false
	for phase in DEFAULTS:
		var seconds = value.get(phase)
		if not seconds is int or seconds < MIN_SECONDS or seconds > MAX_SECONDS: return false
	return true

func reset() -> void:
	display = {}
	_phase_key = []
	_balances.clear()
	_forced.clear()
	_generation = -1
	_last_recipients.clear()
	_blocked_revision = -1
	_reason = ""

func advance(key: Array, seat: int, settings: Dictionary, delta: float) -> int:
	if _phase_key != key:
		_phase_key = key
		_balances.clear()
		_forced.clear()
		_reason = ""
		_blocked_revision = -1
	var limit: int = settings.get(key[2], DEFAULTS.get(key[2], DEFAULTS.action))
	var remaining: float = maxf(0.0, _balances.get(seat, limit) - maxf(delta, 0.0))
	_balances[seat] = remaining
	return ceili(remaining)

func receive(message: Dictionary) -> void:
	var state = message.get("clock")
	if not state is Dictionary: return
	if state.is_empty():
		display = {}
	elif state.get("actor") is int and state.get("seat") is int and state.get("seconds") is int and state.get("phase") is String and state.get("round") is int and state.get("paused") is bool:
		display = state

func _publish(session, state: Dictionary) -> void:
	var recipients: Array = session._peers
	if state == display and recipients == _last_recipients: return
	display = state
	_last_recipients = recipients.duplicate()
	for peer in recipients:
		if session.room.members.has(peer) and session.room.members[peer].connected:
			session._send(peer, {"kind":"phase_clock", "clock":state}, 1)

func poll(session, delta: float) -> bool:
	var host = session.match_authority
	if not host.started or GameProgress.is_game_over:
		_publish(session, {})
		return false
	if _generation != host._notification_generation:
		reset()
		_generation = host._notification_generation
	var seat: int = host.seat_query.respondent()
	var peer: int = host.controllers.get(seat, 0)
	if peer <= 0 or GameProgress.is_battle_broadcast_pending():
		_publish(session, {})
		return false
	var paused: bool = session.management_paused or session.match_exit.blocked() or not session._disconnected_players().is_empty() \
		or host.advance_held() or host._archive_pulse_running or EffectManager.runtime_guard_status().paused \
		or (EffectManager.is_running and not EffectManager.is_waiting_for_choice())
	var phase := str(GameProgress.get_current_phase().get("name", ""))
	var key := [GameProgress.current_round, GameProgress.current_phase_index, phase, GameProgress.current_player_id]
	var left := advance(key, seat, session.room.settings.get("phase_seconds", DEFAULTS), 0.0 if paused or key != _phase_key else delta)
	var state := {"round":key[0], "phase":phase, "actor":key[3], "seat":seat, "seconds":left, "paused":paused}
	if paused or left > 0:
		_publish(session, state)
		return false
	if _blocked_revision == host.current_revision():
		state.blocked = _reason
		_publish(session, state)
		return false
	_reason = host.complete_required_step(seat, _forced)
	if not _reason.is_empty():
		_blocked_revision = host.current_revision()
		state.blocked = _reason
	_publish(session, state)
	return true
