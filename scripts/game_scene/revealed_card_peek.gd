extends RefCounted
## 仅保存本机查看者、控件实例号、卡号与倒计时。卡面仍由棋盘按当前视图绑定。
const RETURN_DELAY := 2.0
const HELD := -1.0
var _observer := -2
var _slots: Dictionary = {}
var _remaining: Dictionary = {}

func _key(card) -> int:
	if card is Dictionary: return int(card.get("id", 0))
	return card.get_instance_id() if card is BaseCard else 0

func _authorized(card) -> bool:
	if card is Dictionary:
		return card.get("visible", false) and card.get("revealed", false) and card.get("concealed", false) and not str(card.get("image", "")).is_empty()
	return card is BaseCard and card._is_concealed and card._is_revealed

func forget(slot: Control) -> void:
	_slots.erase(slot.get_instance_id())

func track(board, slot: Control, card, owned: bool) -> bool:
	forget(slot)
	_check_observer(board)
	if owned: return false
	var key := _key(card)
	if key == 0: return false
	if not _authorized(card):
		if card is BaseCard or (card is Dictionary and card.has("back_image")):
			_revoke(board, key)
		return false
	_slots[slot.get_instance_id()] = key
	var remove := forget.bind(slot)
	if not slot.tree_exiting.is_connected(remove):
		slot.tree_exiting.connect(remove, CONNECT_ONE_SHOT)
	return true

func showing(card) -> bool:
	return _remaining.has(_key(card)) and _authorized(card)

func press(board, slot: Control) -> bool:
	_check_observer(board)
	var key: int = _slots.get(slot.get_instance_id(), 0)
	var card = slot.get_meta("zoom_obj", null)
	if key == 0 or _key(card) != key or not _authorized(card): return false
	_remaining[key] = HELD
	_refresh(board, key)
	return true

func release() -> void:
	for key in _remaining:
		if _remaining[key] == HELD:
			_remaining[key] = RETURN_DELAY

func advance(board, delta: float) -> void:
	_check_observer(board)
	for key in _remaining.keys():
		if _slots.find_key(key) == null:
			_remaining.erase(key)
		elif _remaining[key] != HELD:
			_remaining[key] -= delta
			if _remaining[key] <= 0:
				_remaining.erase(key)
				_refresh(board, key)

func _check_observer(board) -> void:
	if _observer == board._local_player_id: return
	_observer = board._local_player_id
	_remaining.clear()
	for key in _slots.values():
		_revoke(board, key)

func _revoke(board, key: int) -> void:
	_remaining.erase(key)
	for id in _slots.keys():
		if _slots[id] != key: continue
		_slots.erase(id)
		var slot := instance_from_id(id) as Control
		if not is_instance_valid(slot): continue
		var card = slot.get_meta("zoom_obj")
		slot.set_meta("zoom_img", card.get("back_image", "") if card is Dictionary else card._card_back_img)
		board._apply_private_card_face(slot)
		board._disable_card_zoom(slot)

func _refresh(board, key: int) -> void:
	for id in _slots.keys():
		if _slots.get(id) != key: continue
		var slot := instance_from_id(id) as Control
		if not is_instance_valid(slot) or slot.is_queued_for_deletion():
			_slots.erase(id)
			continue
		var card = slot.get_meta("zoom_obj")
		if not _authorized(card):
			_revoke(board, key)
			return
		var zoomed: bool = board._hover_zoom_source == slot
		var click: bool = slot.get_meta("zoom_click_toggle", false)
		board.bind_zoom_for_card(slot, card, "", slot.get_meta("zoom_right_action", "desc"))
		if click: slot.set_meta("zoom_click_toggle", true)
		if zoomed: board._show_zoom_for(slot)
