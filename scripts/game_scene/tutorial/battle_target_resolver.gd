extends RefCounted

## 战板教学目标解析器：只读战板节点与视图数据，将当前步骤需要的目标控件转成 SpotlightOverlay 坐标矩形。
## 不修改战板状态、不拦截输入、不执行规则计算。

static func strip_rects_for_ids(board: Control, overlay, ids: Array) -> Dictionary:
	var focus: Array = []
	var pass_rects: Array = []
	var strips := board.get_node_or_null("Strips")
	if strips == null:
		return {"focus": focus, "pass_rects": pass_rects}
	var main_idx := int(board.get("_main_area_index"))
	for child in strips.get_children():
		if not child is Control or not child.is_visible_in_tree():
			continue
		var area_id := int(child.get_meta("area_id", -1))
		var idx := int(child.get_meta("area_idx", -1))
		if ids.has(area_id):
			var r: Rect2 = overlay.rect_in_overlay(child, 2.0)
			focus.append(r)
			pass_rects.append(r)
		elif idx != main_idx:
			pass_rects.append(overlay.rect_in_overlay(child, 0.0))
	return {"focus": focus, "pass_rects": pass_rects}

static func is_strip_index_in_ids(board: Control, idx: int, ids: Array) -> bool:
	var strips := board.get_node_or_null("Strips")
	if strips == null or idx < 0 or idx >= strips.get_child_count():
		return false
	var child := strips.get_child(idx) as Control
	return child != null and ids.has(int(child.get_meta("area_id", -1)))

static func all_hand_rects(board: Control, overlay) -> Array:
	var out: Array = []
	var hand := board.get_node_or_null("Hand")
	if hand == null:
		return out
	for child in hand.get_children():
		if child is Control and child.is_visible_in_tree():
			out.append(overlay.rect_in_overlay(child, 4.0))
	return out

static func card_target_rects(board: Control, overlay, action_cards: Array, candidates: Array, selected_cards: Array) -> Array:
	var ids: Dictionary = {}
	for item in candidates:
		if item is Dictionary:
			ids[int(item.get("id", -1))] = true
	for item in action_cards:
		if item is Dictionary:
			ids[int(item.get("id", -1))] = true
		elif item is int:
			ids[item] = true
	for cid in selected_cards:
		if cid is int:
			ids[cid] = true
		elif cid is Dictionary:
			ids[int(cid.get("id", -1))] = true
	var out: Array = []
	var hand := board.get_node_or_null("Hand")
	if hand == null:
		return out
	for child in hand.get_children():
		if not child is Control or not child.is_visible_in_tree():
			continue
		var card_meta = child.get_meta("card", {})
		var cid := int(card_meta.get("id", -2)) if card_meta is Dictionary else -2
		if ids.has(cid):
			out.append(overlay.rect_in_overlay(child, 6.0))
	return out

static func all_effect_ids(effects: Array) -> Array:
	var ids: Array = []
	for eff in effects:
		if eff is Dictionary and eff.has("id"):
			ids.append(int(eff.get("id", -1)))
	return ids

static func effect_source_rects(board: Control, overlay, effect_ids: Array) -> Array:
	var out: Array = []
	if effect_ids.is_empty():
		return out
	var hand := board.get_node_or_null("Hand")
	if hand != null:
		for child in hand.get_children():
			if child is Control and child.is_visible_in_tree() and _slot_has_any_effect(child, effect_ids):
				out.append(overlay.rect_in_overlay(child, 6.0))
				var button := child.get_node_or_null("EffectButton") as Button
				if button != null and button.is_visible_in_tree(): out.append(overlay.rect_in_overlay(button, 4.0))
	var spell_box := board.get_node_or_null("Self/Spells") as Control
	if spell_box != null and spell_box.is_visible_in_tree():
		var primary := spell_box.get_node_or_null("SpellCard") as Control
		if primary != null and _slot_has_any_effect(primary, effect_ids):
			out.append(overlay.rect_in_overlay(spell_box, 6.0))
	return out

static func _slot_has_any_effect(slot: Control, effect_ids: Array) -> bool:
	var manual: Array = slot.get_meta("manual_effects", [])
	for eff in manual:
		if eff is Dictionary and effect_ids.has(int(eff.get("id", -1))):
			return true
	return false

static func with_browse_controls(board: Control, overlay, base_rects: Array) -> Array:
	var out := base_rects.duplicate()
	for path in ["Situation", "SituationRail", "Top", "Self/Spells", "Toast", "OpeningDigest", "InteractiveBattleGuide/TutorialDiagramButton"]:
		var node := board.get_node_or_null(path) as Control
		if node != null and node.is_visible_in_tree():
			out.append(overlay.rect_in_overlay(node, 0.0))
	return out

static func find_return_button(board: Control) -> Button:
	for path in ["Board/ReturnButton", "ModalLayer/GameOver/ReturnButton", "Top/ReturnButton"]:
		var btn := board.get_node_or_null(path) as Button
		if btn != null and btn.is_visible_in_tree():
			return btn
	return null

static func my_player(view: Dictionary) -> Dictionary:
	var obs := int(view.get("observer", -1))
	for player in view.get("players", []):
		if int(player.get("id", -2)) == obs:
			return player
	return {}
