extends RefCounted

## 战板教学目标解析器：只读战板节点与视图数据，将当前步骤需要的目标控件转成 SpotlightOverlay 坐标矩形。
## 不修改战板状态、不拦截输入、不执行规则计算。
const EffectAffordances = preload("res://scripts/game_scene/v2/effect_affordances.gd")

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
			var rect := visible_rect(child, overlay)
			if rect.has_area():
				out.append(rect)
	return out

static func activation_targets(board: Control, overlay, view: Dictionary, effects: Array) -> Dictionary:
	var local_spells: Array = my_player(view).get("command_spells", [])
	var situation: Dictionary = view.get("situation", {})
	var result := {"rects": [], "instructions": [], "spells": false}
	if board.has_method("_held_input_available") and not board._held_input_available():
		return result
	for effect in effects:
		if not effect is Dictionary:
			continue
		var id := int(effect.get("id", 0))
		if id <= 0:
			continue
		var rects := effect_source_rects(board, overlay, [id])
		var label := str(effect.get("label", "能力")).get_slice("\n", 0)
		var instruction := "点高亮的「发动效果」，查看「%s」的费用和目标。" % label
		if EffectAffordances.matches_source(situation, effect):
			if rects.is_empty() and not visible_rect(board.get_node_or_null("Situation/SituCard") as Control, overlay).has_area():
				var rail := visible_rect(board.get_node_or_null("SituationRail") as Control, overlay)
				if rail.has_area():
					rects.append(rail)
				instruction = "把鼠标移到左侧「局势」，展开后查看《%s》的发动入口。" % situation.name
			elif not rects.is_empty():
				instruction = "点《%s》的「发动效果」，按提示确认费用和目标。" % situation.get("name", "当前局势")
		for spell in local_spells:
			if not spell.get("effects", []).has(id):
				continue
			if not rects.is_empty():
				instruction = "直接点高亮的令咒，按需选效果或目标。"
			elif spell != local_spells.front():
				var box := visible_rect(board.get_node_or_null("Self/Spells") as Control, overlay)
				if box.has_area():
					rects.append(box)
					instruction = "把鼠标移到本人令咒区，展开后可横向滚动查看其他可用令咒。"
			result.spells = result.spells or not rects.is_empty()
			break
		if not rects.is_empty():
			for rect in rects:
				if not result.rects.has(rect):
					result.rects.append(rect)
			if not result.instructions.has(instruction):
				result.instructions.append(instruction)
	return result

static func effect_source_rects(board: Control, overlay, effect_ids: Array) -> Array:
	var out: Array = []
	if effect_ids.is_empty():
		return out
	var slots: Array = []
	for path in ["Hand", "Self/Spells/SpecialScroll/Cards"]:
		var row := board.get_node_or_null(path)
		if row != null:
			slots.append_array(row.get_children())
	for path in ["Self/Spells/SpellCard", "Self/MasterCard", "Situation/SituCard"]:
		var slot := board.get_node_or_null(path)
		if slot != null:
			slots.append(slot)
	if board.has_method("_play_group_nodes"):
		for group in board._play_group_nodes():
			var row: Node = group.get_node_or_null("Cards/Row")
			if row != null:
				slots.append_array(row.get_children())
	var spell_box := board.get_node_or_null("Self/Spells")
	for slot in slots:
		if not slot is Control or not _slot_has_any_effect(slot, effect_ids):
			continue
		var button := slot.get_node_or_null("EffectButton") as Button
		if spell_box != null and spell_box.is_ancestor_of(slot):
			var rect := visible_rect(slot, overlay)
			if rect.has_area():
				out.append(rect)
		if button != null and not button.disabled:
			var button_rect := visible_rect(button, overlay)
			if button_rect.has_area():
				out.append(button_rect)
	return out

static func visible_rect(node: Control, overlay) -> Rect2:
	if node == null or not node.is_visible_in_tree() or node.self_modulate.a < 0.1:
		return Rect2()
	var rect: Rect2 = overlay.rect_in_overlay(node)
	var parent: Node = node
	while parent is Control:
		if parent.modulate.a < 0.1:
			return Rect2()
		if parent != node and (parent.clip_contents or parent is ScrollContainer):
			rect = rect.intersection(overlay.rect_in_overlay(parent))
		parent = parent.get_parent()
	return rect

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
