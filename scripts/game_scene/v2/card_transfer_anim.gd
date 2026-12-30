extends "res://scripts/game_scene/v2/card_transfer_anim_runner.gd"
## 抽牌/回收/弃牌牌流动画（继承 card_transfer_anim_runner，复用 card_play_anim_fx 体系）。
## 用观察者视图里的牌 ID 匹配来源，隐藏手牌只使用公开数量与牌背，绝不泄漏未公开卡面。

var _previous: Dictionary = {}
var _slots: Dictionary = {}


func sync(board: Control, view: Dictionary) -> void:
	if view.is_empty() or view.get("game_over", false):
		_restore_orphaned_hand_slots(board)
		_previous = {}
		_slots.clear()
		return
	_restore_orphaned_hand_slots(board)
	var slots := _capture_slots(board, view)
	if not _previous.is_empty() and _previous.get("observer") == view.get("observer") and _previous != view:
		for player: Dictionary in view.get("players", []):
			var old: Dictionary = board._view_player_in(_previous, int(player.id))
			if not old.is_empty():
				_sync_player(board, player, old, slots)
		var rail := board.get_node("SituationRail") as Control
		_discard(board, view.get("situation_discard", []), _previous.get("situation_discard", []), board.get_node("Piles/SituationPile"), rail.get_global_rect(), "situation")
		_discard(board, view.get("event_discard", []), _previous.get("event_discard", []), board.get_node("Piles/EventPile"), Rect2(), "event")
	_previous = view
	_slots = slots


func _capture_slots(board: Control, view: Dictionary) -> Dictionary:
	var slots := {}
	var situation: Control = board.get_node("Situation/SituCard")
	var rail: Control = board.get_node("SituationRail")
	var situation_id := int(view.get("situation", {}).get("id", 0))
	if situation_id > 0:
		var drawer: Control = situation.get_parent()
		var anchor := situation if drawer.modulate.a > 0.5 else rail
		slots[situation_id] = anchor.get_global_rect().intersection(board.get_global_rect())
	for slot: Control in board._hand.get_children():
		_record_slot(board, slots, slot, slot.get_meta("card", null))
	for strip: Control in board._strips.get_children():
		for slot: Control in strip.get_node("EventIcons").get_children():
			_record_slot(board, slots, slot, slot.get_meta("transfer_event", null))
		for group in strip.get_node("Main/Groups/List").get_children():
			var row: Node = group.get_node_or_null("Cards/Row")
			if row == null or float(strip.get_meta("open", 0.0)) < 0.9:
				continue
			for slot: Control in row.get_children():
				_record_slot(board, slots, slot, slot.get_meta("card", null))
	return slots


func _record_slot(board: Control, slots: Dictionary, slot: Control, card: Variant) -> void:
	if card == null or not slot.is_visible_in_tree():
		return
	var id: int = board._held_action_card_id(card)
	if id > 0:
		slots[id] = slot.get_global_rect().intersection(board.get_global_rect())


func _sync_player(board: Control, player: Dictionary, old: Dictionary, slots: Dictionary) -> void:
	var mine: bool = int(player.id) == board._local_player_id
	var anchor: Control = board._rival_card(int(player.id))
	if not mine and anchor == null:
		return
	var deck: Control = board.get_node("Ops/Deck") if mine else anchor
	var discard: Control = board.get_node("Ops/Discard") if mine else anchor
	var fallback: Rect2 = board._master.get_global_rect() if mine else anchor.get_global_rect()
	_discard(board, player.get("discard", []), old.get("discard", []), discard, fallback, "attack")
	var drawn := maxi(0, int(old.get("deck_count", 0)) - int(player.get("deck_count", 0)))
	var incoming := _added(player.get("hand_cards", []), old.get("hand_cards", []))
	if mine:
		var discarded := {}
		for card: Dictionary in old.get("discard", []):
			discarded[card.get("id", 0)] = true
		var index := 0
		for card: Dictionary in incoming:
			var id := int(card.get("id", 0))
			var target: Rect2 = slots.get(id, fallback)
			var origin: Rect2 = _slots.get(id, Rect2())
			var from_deck := false
			var from_discard := false
			if not origin.has_area() and discarded.has(id):
				origin = discard.get_global_rect()
				from_discard = true
			if not origin.has_area():
				if drawn <= 0:
					continue
				drawn -= 1
				origin = deck.get_global_rect()
				from_deck = true
			var back_path := str(card.get("back_image", board._back("attack")))
			var visible_card := bool(card.get("visible", true))
			var front_path := str(card.get("image", "")) if visible_card else ""
			var mode := "recycle" if from_discard else "draw"
			var start_path := back_path
			var flip_to := ""
			if from_deck and not front_path.is_empty() and front_path != back_path:
				flip_to = front_path
			elif from_discard and visible_card and not front_path.is_empty():
				start_path = front_path
			var end_accent := _card_accent(card, not visible_card)
			_fly(board, origin, target, start_path, minf(index * TRANSFER_INTERVAL, 0.42), mode, flip_to, index, {
				"target_card_id": id,
				"origin_node": deck if from_deck else (discard if from_discard else null),
				"end_accent": end_accent,
			})
			index += 1
	else:
		var count := mini(drawn, maxi(0, int(player.get("hand_count", 0)) - int(old.get("hand_count", 0))))
		var target := anchor.get_global_rect()
		var board_cx := board.get_global_rect().get_center().x
		var side_sign := -1.0 if target.get_center().x > board_cx else 1.0
		var origin := Rect2(target.get_center() + Vector2(side_sign * 46.0, 82.0), Vector2(38, 53))
		for i in mini(count, 8):
			_fly(board, origin, target, board._back("attack"), i * TRANSFER_INTERVAL, "draw", "", i, {
				"end_accent": ACCENT_DRAW,
			})


func _discard(board: Control, cards: Array, before: Array, target: Control, fallback: Rect2, kind: String) -> void:
	var incoming := _added(cards, before)
	for i in mini(incoming.size(), 10):
		var card: Dictionary = incoming[i]
		var origin: Rect2 = _slots.get(int(card.get("id", 0)), fallback)
		if not origin.has_area():
			continue
		var path := str(card.get("back_image", board._back(kind)))
		var revealed := bool(card.get("visible", false)) and not bool(card.get("concealed", true))
		if revealed:
			path = str(card.get("image", path))
		var mode := "discard" if revealed else "discard_hidden"
		var end_accent := _card_accent(card, not revealed)
		_fly(board, origin, target.get_global_rect(), path, i * TRANSFER_INTERVAL, mode, "", i, {
			"target_node": target,
			"end_accent": end_accent,
		})


func _added(cards: Array, before: Array) -> Array:
	var known := {}
	for card: Dictionary in before:
		known[card.get("id", 0)] = true
	return cards.filter(func(card: Dictionary) -> bool: return int(card.get("id", 0)) > 0 and not known.has(card.id))
