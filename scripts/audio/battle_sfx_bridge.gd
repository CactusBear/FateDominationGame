class_name BattleSfxBridge
extends Node

## 战板零增容对局音效宿主桥接器（挂载为 battle_board_v2 实例子节点，随战板销毁自动释放）。
## 职责：
## 1. 管理 network_session 生命周期与回放门控（<=1.0x 正常发声，快进/后退/拖拽/切视角静默建基线）；
## 2. 观察战板本地 UI 交互（卷轴展开、手牌悬浮与选中、警告 Toast、全屏战报揭晓、效果结果/抉择弹窗）；
## 3. 将前后两帧快照交由纯函数 BattleSfxDiffer 计算差分并触发 SfxManager.play(...)。

const Differ := preload("res://scripts/audio/battle_sfx_differ.gd")

const META_BRIDGE_ATTACHED := &"_sfx_battle_bridge_attached"
const META_HAND_HOVER_BOUND := &"_sfx_hand_hover_bound"
const ANIM_ALIGNED_SFX := [
	SfxIds.CARD_PLAY_SLAM, SfxIds.CARD_SET_HIDDEN,
	SfxIds.PIECE_DEPLOY, SfxIds.PIECE_MOVE,
	SfxIds.COMMAND_SPELL, SfxIds.TRUE_NAME_REVEAL,
]

var _board: Control = null
var _sfx: Node = null
var _session = null

var _prev_seq: int = -1
var _prev_observer: int = -999
var _prev_view: Dictionary = {}
var _seen_notice_ids: Dictionary = {}

var _scroll_armed: bool = false
var _last_area_index: int = -1
var _last_selected_sig: String = ""
var _last_toast_text: String = ""
var _intro_batch := -1
var _report_batch := -1
var _was_effect_result_visible: bool = false
var _last_prompt_sig: String = ""
var _queued_sfx: Array[Dictionary] = []
var _queue_tail_ms: int = 0
var _last_emitted_ms: int = -10000
var _last_emitted_id: String = ""

const MAX_QUEUED_SFX := 10
const PHASE_BANNER_SFX := [SfxIds.PHASE_BATTLE, SfxIds.CLIMAX_START, SfxIds.PHASE_CHANGE]
const HEAVY_COMBAT_SFX := [
	SfxIds.COMMAND_SPELL, SfxIds.TRUE_NAME_REVEAL, SfxIds.SKILL_ACTIVATE,
	SfxIds.EFFECT_COUNTER, SfxIds.PLAYER_ELIMINATED, SfxIds.BATTLE_LOSE_DMG,
]


static func attach(board: Control, sfx_manager: Node) -> BattleSfxBridge:
	if board == null or not is_instance_valid(board):
		return null
	if board.has_meta(META_BRIDGE_ATTACHED):
		var existing = board.get_meta(META_BRIDGE_ATTACHED)
		if existing is BattleSfxBridge and is_instance_valid(existing):
			return existing
	var bridge := BattleSfxBridge.new()
	bridge.name = "BattleSfxBridge"
	bridge.process_mode = Node.PROCESS_MODE_ALWAYS
	bridge._board = board
	bridge._sfx = sfx_manager
	board.set_meta(META_BRIDGE_ATTACHED, bridge)
	board.add_child(bridge)
	bridge._setup()
	return bridge


func _setup() -> void:
	if _board == null or not is_instance_valid(_board):
		return
	_last_toast_text = _read_visible_toast_text()
	_bind_session_if_needed()
	_poll_snapshot()
	_poll_board_ui(true)


func _process(_delta: float) -> void:
	if _board == null or not is_instance_valid(_board):
		return
	_bind_session_if_needed()
	_poll_snapshot()
	_drain_queued_sfx()
	_poll_board_ui(false)


func _exit_tree() -> void:
	_unbind_session()


func _unbind_session() -> void:
	if _session == null or not is_instance_valid(_session):
		_session = null
		return
	if _session.has_signal("changed") and _session.changed.is_connected(_poll_snapshot):
		_session.changed.disconnect(_poll_snapshot)
	if _session.has_signal("request_rejected") and _session.request_rejected.is_connected(_on_request_rejected):
		_session.request_rejected.disconnect(_on_request_rejected)
	if _session.has_signal("rejected") and _session.rejected.is_connected(_on_session_rejected):
		_session.rejected.disconnect(_on_session_rejected)
	if _session.has_signal("server_notice_received") and _session.server_notice_received.is_connected(_on_server_notice):
		_session.server_notice_received.disconnect(_on_server_notice)
	if _session.has_signal("inheritance_ticket_received") and _session.inheritance_ticket_received.is_connected(_on_inheritance_ticket):
		_session.inheritance_ticket_received.disconnect(_on_inheritance_ticket)
	_session = null


func _bind_session_if_needed() -> void:
	var current = _board.get("network_session")
	if current == _session:
		return
	_unbind_session()
	_session = current
	_report_batch = -1
	_reset_baseline()
	if _session == null:
		return
	if _session.has_signal("changed") and not _session.changed.is_connected(_poll_snapshot):
		_session.changed.connect(_poll_snapshot)
	if _session.has_signal("request_rejected") and not _session.request_rejected.is_connected(_on_request_rejected):
		_session.request_rejected.connect(_on_request_rejected)
	if _session.has_signal("rejected") and not _session.rejected.is_connected(_on_session_rejected):
		_session.rejected.connect(_on_session_rejected)
	if _session.has_signal("server_notice_received") and not _session.server_notice_received.is_connected(_on_server_notice):
		_session.server_notice_received.connect(_on_server_notice)
	if _session.has_signal("inheritance_ticket_received") and not _session.inheritance_ticket_received.is_connected(_on_inheritance_ticket):
		_session.inheritance_ticket_received.connect(_on_inheritance_ticket)


func _reset_baseline() -> void:
	_prev_seq = -1
	_prev_observer = -999
	_prev_view = {}
	_seen_notice_ids.clear()
	_queued_sfx.clear()
	_queue_tail_ms = 0
	_last_emitted_ms = -10000
	_last_emitted_id = ""


func _on_request_rejected(_seq: int, _reason: String) -> void:
	_emit_ui_sfx(SfxIds.UI_ERROR_WARN)


func _on_session_rejected(_reason: String) -> void:
	_emit_ui_sfx(SfxIds.UI_ERROR_WARN)


func _on_server_notice(_text: String) -> void:
	_emit_ui_sfx(SfxIds.UI_NOTIFY)


func _on_inheritance_ticket(_ticket: Variant) -> void:
	_emit_ui_sfx(SfxIds.UI_NOTIFY)


# ---------------- 回放与静音门控 ----------------

func _is_replay() -> bool:
	return _session != null and _session.get("read_only_replay") == true


func _allow_match_sfx() -> bool:
	if _sfx == null or not is_instance_valid(_sfx):
		return false
	if not _is_replay():
		return true
	if _sfx.has_method("is_replay_sfx_enabled") and not bool(_sfx.call("is_replay_sfx_enabled")):
		return false
	if bool(_session.get("silent_jump") if _session.get("silent_jump") != null else false):
		return false
	var spd_val = _session.get("playback_speed")
	var spd: float = float(spd_val) if spd_val != null else 1.0
	return spd <= 1.05


func _emit_match_sfx(sfx_id: String, overrides: Dictionary = {}) -> void:
	if sfx_id.is_empty() or not _allow_match_sfx():
		return
	_last_emitted_ms = Time.get_ticks_msec()
	_last_emitted_id = sfx_id
	if _sfx != null and _sfx.has_method("play"):
		_sfx.call("play", sfx_id, overrides)


## 供表现层动画在落地帧回调：仅当本机处于允许发声状态（非快进/非静音回放）时播放；
## 并同步把冷却计时交给 SfxManager 统一节流。
func emit_anim_landing_sfx(sfx_id: String, overrides: Dictionary = {}) -> void:
	_emit_match_sfx(sfx_id, overrides)


func _emit_ui_sfx(sfx_id: String, overrides: Dictionary = {}) -> void:
	if sfx_id.is_empty() or _sfx == null or not is_instance_valid(_sfx):
		return
	if _is_replay() and _sfx.has_method("is_replay_sfx_enabled") and not bool(_sfx.call("is_replay_sfx_enabled")):
		return
	if _sfx.has_method("play"):
		_sfx.call("play", sfx_id, overrides)


## 正常播完和跳过共用 finished。只保存本份战报的判定，不依赖下一帧的快照或弹窗可见性。
func bind_battle_report(finished: Signal, batch: int, view: Dictionary) -> void:
	if _is_replay(): return # 回放由快照差分发声。
	var verdict := Differ.resolve_battle_verdict(view)
	if not verdict.is_empty():
		finished.connect(_on_report_revealed.bind(batch, verdict), CONNECT_ONE_SHOT)


func _on_report_revealed(batch: int, verdict: String) -> void:
	if _is_replay() or batch == _report_batch or batch != _board._broadcast_batch_id: return
	if not _board._broadcast_active or not _board._broadcast_reveal_done: return
	_report_batch = batch
	# 胜利曲按战报批次去重，不能让上一批的时间冷却吞掉新战报。
	_emit_match_sfx(verdict, {"ignore_cooldown": verdict == SfxIds.BATTLE_WIN})


# ---------------- 战板 UI 实时交互观察 ----------------

func _poll_board_ui(initial: bool) -> void:
	# 1. 战场卷轴展开切换 -> TRN-01
	var area_idx := int(_board.get("_main_area_index") if _board.get("_main_area_index") != null else -1)
	if not _scroll_armed:
		if area_idx >= 0:
			_last_area_index = area_idx
			_scroll_armed = true
	elif area_idx >= 0 and area_idx != _last_area_index:
		_last_area_index = area_idx
		_emit_ui_sfx(SfxIds.SCROLL_UNROLL)

	# 2. 手牌槽位悬浮绑定 & 点击选中变化 -> CRD-01
	_bind_hand_slot_hovers()
	var sel_sig := _compute_selected_signature()
	if initial:
		_last_selected_sig = sel_sig
	elif sel_sig != _last_selected_sig:
		var became_non_empty := not sel_sig.is_empty()
		var prev_non_empty := not _last_selected_sig.is_empty()
		_last_selected_sig = sel_sig
		if became_non_empty or (prev_non_empty and not _is_submitting_play()):
			_emit_ui_sfx(SfxIds.CARD_HOVER_SELECT)

	# 3. 警告类 Toast 提示 -> UI-05
	var toast_text := _read_visible_toast_text()
	if toast_text != _last_toast_text:
		_last_toast_text = toast_text
		if not initial and not toast_text.is_empty() and Differ.is_warning_toast(toast_text):
			_emit_ui_sfx(SfxIds.UI_ERROR_WARN)

	# 4. 主动能力结算弹窗 / 抉择窗口弹出 -> UI-06
	var result_modal := _board.get_node_or_null("ModalLayer/EffectResult") as Control
	var res_vis := result_modal != null and result_modal.visible
	if res_vis and not _was_effect_result_visible and not initial:
		_emit_match_sfx(SfxIds.UI_NOTIFY)
	_was_effect_result_visible = res_vis

	var prompt_sig := _compute_pending_prompt_sig()
	if initial:
		_last_prompt_sig = prompt_sig
	elif prompt_sig != _last_prompt_sig:
		var was_empty := _last_prompt_sig.is_empty()
		_last_prompt_sig = prompt_sig
		if not prompt_sig.is_empty() and was_empty:
			_emit_match_sfx(SfxIds.UI_NOTIFY)

	# 地图动画播放开场铃。战报音效由动画完成信号触发。
	if not _board.get("_broadcast_active"):
		_intro_batch = -1
		return
	var batch := int(_board.get("_broadcast_batch_id"))
	if not _board.get("_broadcast_reveal_done") and batch != _intro_batch:
		_intro_batch = batch
		_emit_match_sfx(SfxIds.UI_NOTIFY)


func _read_visible_toast_text() -> String:
	var toast := _board.get_node_or_null("Toast") as Control
	if toast == null or not toast.visible:
		return ""
	var toast_label := toast.get_node_or_null("Content/Label") as Label
	if toast_label == null:
		toast_label = toast.get_node_or_null("Label") as Label
	return toast_label.text if toast_label != null else ""


func _bind_hand_slot_hovers() -> void:
	var hand := _board.get_node_or_null("BottomDock/HandRow")
	if hand == null:
		hand = _board.get_node_or_null("Hand")
	if hand == null:
		return
	for slot in hand.get_children():
		if slot is Control and not slot.has_meta(META_HAND_HOVER_BOUND):
			slot.set_meta(META_HAND_HOVER_BOUND, true)
			(slot as Control).mouse_entered.connect(_on_hand_slot_hovered.bind(weakref(slot)))


func _on_hand_slot_hovered(slot_ref: WeakRef) -> void:
	var slot := slot_ref.get_ref() as Control
	if slot == null or not is_instance_valid(slot) or not slot.is_visible_in_tree():
		return
	_emit_ui_sfx(SfxIds.CARD_HOVER_SELECT, {"volume_db": -5.0})


func _compute_selected_signature() -> String:
	var ids: Array[String] = []
	var presenter = _board.get("_network_presenter")
	if presenter != null and presenter.get("selection") != null:
		var snap: Dictionary = presenter.selection.snapshot()
		for cid in snap.get("cards", []):
			ids.append(str(cid))
	else:
		var arr = _board.get("_selected_cards")
		if arr is Array:
			for c in arr:
				ids.append(str(c.get("id", c)))
	ids.sort()
	return ",".join(ids)


func _is_submitting_play() -> bool:
	var presenter = _board.get("_network_presenter")
	if presenter != null and presenter.get("selection") != null:
		var snap: Dictionary = presenter.selection.snapshot()
		if bool(snap.get("submitted", false)) or bool(snap.get("waiting", false)):
			return true
	return bool(_board.get("_submitting") if _board.get("_submitting") != null else false)


func _compute_pending_prompt_sig() -> String:
	if _session == null or not _session.has_method("read_pending"):
		return ""
	var p: Dictionary = _session.read_pending()
	if p.is_empty():
		return ""
	return "%s:%s" % [str(p.get("kind", "")), str(p.get("effect", 0))]


# ---------------- 权威快照序列差分 ----------------

func _poll_snapshot() -> void:
	if _session == null or not _session.has_method("read_match"):
		return
	var view: Dictionary = _session.read_match()
	if view.is_empty():
		_reset_baseline()
		return
	var seq := int(view.get("seq", -1))
	var obs := int(view.get("observer", -1))
	if seq == _prev_seq and obs == _prev_observer:
		return

	var prev_round := int(_prev_view.get("round", 0))
	var curr_round := int(view.get("round", 0))
	var silent_rebind := (
		_prev_view.is_empty()
		or obs != _prev_observer
		or (curr_round > 0 and prev_round > 0 and curr_round < prev_round)
		or not _allow_match_sfx()
	)
	if silent_rebind:
		_adopt_baseline(view)
		return

	var suppressed: Array = []
	if _board_handles_landing_sfx():
		suppressed = ANIM_ALIGNED_SFX.duplicate()
		if _is_replay():
			suppressed.erase(SfxIds.TRUE_NAME_REVEAL)
	var events := Differ.diff_views(
		_prev_view,
		view,
		_seen_notice_ids,
		_is_replay(),
		_own_has_manual_interaction(),
		suppressed
	)
	_schedule_match_events(events)
	_adopt_baseline(view)


func _board_handles_landing_sfx() -> bool:
	if _board == null or not is_instance_valid(_board):
		return false
	var enh = _board.get("_v2_enhancements")
	return enh != null and enh.has_method("handles_landing_sfx") and bool(enh.call("handles_landing_sfx"))


func _own_has_manual_interaction() -> bool:
	if _session == null:
		return false
	if _session.has_method("read_pending"):
		var pending: Dictionary = _session.read_pending()
		if not pending.is_empty():
			return true
	if _session.has_method("read_actions"):
		var actions: Dictionary = _session.read_actions()
		for key in ["effects", "deploy_areas", "move_areas"]:
			var items = actions.get(key, [])
			if items is Array and not items.is_empty():
				return true
	return false


func _min_gap_before_ms(prev_id: String, next_id: String) -> int:
	if prev_id.is_empty():
		return 0
	var gap := _step_gap_after_ms(prev_id)
	if PHASE_BANNER_SFX.has(next_id):
		gap = maxi(gap, 180)
	return gap


func _schedule_match_events(events: Array[String]) -> void:
	if events.is_empty() or not _allow_match_sfx():
		return
	# 终局音效独享舞台，清空此前尚未播出的残余排队音
	if events.has(SfxIds.END_VICTORY) or events.has(SfxIds.END_DEFEAT):
		_queued_sfx.clear()
		_queue_tail_ms = 0
		for sfx_id in events:
			_emit_match_sfx(sfx_id)
		return
	var now_ms := Time.get_ticks_msec()
	var prev_id := str(_queued_sfx.back().get("id", "")) if not _queued_sfx.is_empty() else _last_emitted_id
	var prev_base_ms := int(_queued_sfx.back().get("due_ms", 0)) if not _queued_sfx.is_empty() else _last_emitted_ms
	var cursor_ms := maxi(now_ms, _queue_tail_ms)
	for i in range(events.size()):
		var sfx_id := events[i]
		if sfx_id.is_empty():
			continue
		if not prev_id.is_empty():
			cursor_ms = maxi(cursor_ms, prev_base_ms + _min_gap_before_ms(prev_id, sfx_id))
		if cursor_ms <= now_ms and _queued_sfx.is_empty():
			_emit_match_sfx(sfx_id)
			prev_base_ms = _last_emitted_ms
		else:
			if _queued_sfx.size() >= MAX_QUEUED_SFX:
				_queued_sfx.pop_front()
			_queued_sfx.append({"id": sfx_id, "due_ms": cursor_ms})
			prev_base_ms = cursor_ms
		prev_id = sfx_id
		cursor_ms = prev_base_ms + _step_gap_after_ms(sfx_id)
	_queue_tail_ms = cursor_ms


func _step_gap_after_ms(sfx_id: String) -> int:
	if sfx_id == SfxIds.PHASE_BATTLE or sfx_id == SfxIds.CLIMAX_START:
		return 260
	if sfx_id == SfxIds.PHASE_CHANGE:
		return 180
	if HEAVY_COMBAT_SFX.has(sfx_id):
		return 115
	return 75


func _drain_queued_sfx() -> void:
	if _queued_sfx.is_empty():
		return
	if not _allow_match_sfx():
		_queued_sfx.clear()
		_queue_tail_ms = 0
		return
	var now_ms := Time.get_ticks_msec()
	while not _queued_sfx.is_empty():
		var head: Dictionary = _queued_sfx[0]
		var next_id := str(head.get("id", ""))
		var effective_due := int(head.get("due_ms", 0))
		if not _last_emitted_id.is_empty():
			effective_due = maxi(effective_due, _last_emitted_ms + _min_gap_before_ms(_last_emitted_id, next_id))
		if effective_due > now_ms:
			break
		_queued_sfx.pop_front()
		_emit_match_sfx(next_id)
		now_ms = _last_emitted_ms


func _adopt_baseline(view: Dictionary) -> void:
	_prev_seq = int(view.get("seq", -1))
	_prev_observer = int(view.get("observer", -1))
	_prev_view = view.duplicate(true)
	for n in view.get("notifications", []):
		if n is Dictionary and not str(n.get("id", "")).is_empty():
			_seen_notice_ids[str(n.get("id", ""))] = true
