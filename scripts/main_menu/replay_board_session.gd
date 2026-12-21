extends RefCounted

## 战板只读回放会话适配器：实现 V2ViewPresenter / BattleBoardV2 消费的最小网络会话视图协议，
## 禁止一切写命令，不触碰任何引擎规则对象或网络传输。

signal changed
signal request_associations_invalidated(generation: int, reason: String)
signal request_completed(sequence: int, ok: bool, reason: String)
signal request_rejected(sequence: int, reason: String)
signal rejected(reason: String)
signal inheritance_ticket_received(ticket: Dictionary)
signal server_notice_received(text: String)
signal group_preview_received(preview: Dictionary)

class _ReadOnlyTransport:
	extends RefCounted
	func is_connected_to_host() -> bool: return true
	func is_connecting() -> bool: return false
	func close() -> void: pass

const read_only_replay := true
var local_solo := true
var playback_speed: float = 1.0
var silent_jump: bool = false
var identity_authenticated := false
var error := ""
var lan_restore_result := ""
var view: Dictionary = {"phase": "playing", "owner": -1, "members": []}
var transport = _ReadOnlyTransport.new()
var _match_frame: Dictionary = {}

func set_frame(frame: Dictionary) -> void:
	_match_frame = frame
	changed.emit()

func clear_frame() -> void:
	_match_frame = {}
	changed.emit()

func read_match() -> Dictionary:
	return _match_frame

func read_actions() -> Dictionary:
	return {}

func read_pending() -> Dictionary:
	return {}

func read_discard_report() -> Dictionary:
	return {}

func peer_id() -> int:
	return -1

func match_commands_available() -> bool:
	return false

func match_connection_live() -> bool:
	return true

func resume_connection_lost() -> bool:
	return false

func is_reconnecting() -> bool:
	return false

func reconnect_available() -> bool:
	return false

func can_reconnect() -> bool:
	return false

func poll(_delta: float) -> void:
	pass

func hold_match_advance(_owner: String, _hold: bool, _timeout_sec: float = 0.0) -> void:
	pass

func request(_kind: String, _args: Dictionary = {}, _on_sent: Callable = Callable()) -> Error:
	return ERR_UNAVAILABLE

func activate_inheritance_ticket() -> bool:
	return false

func reconnect() -> Error:
	return ERR_UNAVAILABLE

func reconnect_after_worker_crash() -> Error:
	return ERR_UNAVAILABLE

func close() -> void:
	_match_frame = {}
