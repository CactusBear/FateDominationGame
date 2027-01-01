extends RefCounted

const CardDescFormatter := preload("res://scripts/ui/text/card_desc_text.gd")
const CardActiveFace := preload("res://scripts/match/card_active_face.gd")


static func number(value) -> float:
	return float(value.number) if value is BaseNumber else 0.0


static func choice_cards(ids, source: Array, observer: int) -> Array:
	var data: Dictionary = GameData.player_data_library.get(observer, {})
	var result: Array = []
	for card in source:
		if not card is BaseCard:
			continue
		result.append(card_view(ids, card, _choice_owned(data, card)))
	return result


static func choice_face_visible(card: BaseCard, observer: int) -> bool:
	var data: Dictionary = GameData.player_data_library.get(observer, {})
	return visible_face(card, _choice_owned(data, card))


static func visible_face(card: BaseCard, own: bool, private_faces: bool = false) -> bool:
	if card is BaseSkill and not card._is_awakened:
		return false
	return card_face_visible(card, own, publicly_identifiable(card)) and not (private_faces and not own)


static func _choice_owned(data: Dictionary, card: BaseCard) -> bool:
	if _contains_choice_card(data, card): return true
	var source = card
	var seen: Array = []
	while source is BaseObject and not seen.has(source):
		if source == data.get("master") or source == data.get("servant"): return true
		seen.append(source)
		source = source.get_from()
	return false


static func _contains_choice_card(value, card: BaseCard) -> bool:
	if value is BaseCard: return value == card
	elif value is Array:
		for item in value:
			if _contains_choice_card(item, card): return true
	elif value is Dictionary:
		for item in value.values():
			if _contains_choice_card(item, card): return true
	return false


static func cards(ids, source: Array, own: bool, observer: int = -1, private_faces: bool = false) -> Array:
	var result: Array = []
	for card in source:
		if card is BaseCard:
			result.append(card_view(ids, card, own, observer, private_faces))
	return result


static func card_view(ids, card, own: bool, observer: int = -1, private_faces: bool = false) -> Dictionary:
	if card == null: return {}
	var concealed: bool = card._is_concealed
	var revealed: bool = bool(card.get("_is_revealed"))
	var visible: bool = visible_face(card, own, private_faces)
	var result := {"id": ids.id_for(card), "concealed": concealed, "visible": visible, "revealed": revealed, "back_image": str(card._card_back_img)}
	if visible:
		var active_face := CardActiveFace.resolve(card) if card is BaseCard else {}
		result["name"] = str(active_face["name"]) if not active_face.is_empty() and not str(active_face.get("name", "")).is_empty() else card.get_shown_name()
		result["zoom_kind"] = card.get_zoom_kind()
		if not active_face.is_empty() and not (active_face.get("notes", []) as Array).is_empty():
			result["description"] = "\n".join(PackedStringArray(active_face["notes"]))
		else:
			result["description"] = CardDescFormatter.card_desc(card) if own else public_description(card)
		var active_img := str(active_face.get("image", "")) if not active_face.is_empty() else ""
		result["image"] = active_img if not active_img.is_empty() else str(card._card_img)
		result["kind"] = "skill" if card is BaseSkill else ("attack" if card is BaseAttack else "card")
		result["cost"] = number(card.get("_cost"))
		result["power"] = number(card.get("_power"))
		if own and not concealed and observer >= 0 and card is BaseHandCard and CardZones.owner_of(card) == observer:
			var history: Array[Dictionary] = []
			for record in card.get_modification_details():
				history.append({"type": record.type, "detail": record.detail})
			if not history.is_empty():
				result["modification_history"] = history
		result["effects"] = []
		var holders: Array = [card]
		var related = card.get("_relate_buff")
		if related != null:
			if not related._is_active:
				result["inactive"] = true
			holders.append(related)
		for holder in holders:
			for effect in holder._effects:
				if own and effect is BaseEffect:
					result.effects.append(ids.id_for(effect))
	return result


static func servant_placeholder(servant) -> Dictionary:
	if servant == null: return {}
	return {"present": true, "visible": false, "concealed": true, "placeholder_kind": "servant"}


static func identity(ids, object, image_field: String, own: bool = false) -> Dictionary:
	if object == null: return {}
	var view := {"name": object.get_shown_name(), "image": str(object.get(image_field)), "visible": true, "concealed": false, "zoom_kind": object.get_zoom_kind(image_field), "description": CardDescFormatter.card_desc(object) if own else public_description(object)}
	if object is BaseMaster or object is BaseServant:
		view["id"] = ids.id_for(object)
		view["back_image"] = object._card_back_img
	return view


static func card_face_visible(card, own: bool, identifiable: bool = true) -> bool:
	if card == null: return false
	if own: return true
	if bool(card.get("_is_revealed")): return true
	if card is BaseSkill: return false
	if bool(card.get("_is_concealed")): return false
	return identifiable


static func true_name_ever_released(player_id:int) -> bool:
	var data:Dictionary = GameData.player_data_library.get(player_id, {})
	var current:Dictionary = ServantCardRetirement.servant_chain_ids(data.get("servant"))
	if current.is_empty(): return false
	for entry in GameLog.query({"actor": player_id, "type": "true_name_release"}, null):
		var recorded = entry.get("object")
		if not recorded is BaseServant: continue
		for held_id in ServantCardRetirement.servant_chain_ids(recorded):
			if current.has(held_id): return true
	return false


static func publicly_identifiable(card) -> bool:
	if card is BaseAttack: return true
	var source = card
	var seen: Array = []
	var master_source: bool = false
	while source is BaseObject and not seen.has(source):
		seen.append(source)
		for pid in GameData.player_data_library:
			var data: Dictionary = GameData.player_data_library[pid]
			if source == data.get("servant") or (card is BaseSkill and data.get("servant_skills", []).has(card)):
				return true_name_ever_released(pid)
			if source == data.get("master") or (card is BaseSkill and data.get("master_skills", []).has(card)):
				master_source = true
		source = source.get_from()
	for object in seen:
		if object is BaseServant: return false
	return not card is BaseSkill or master_source


static func public_description(object) -> String:
	var lines: Array[String] = []
	for field in ["_cost", "_power"]:
		var value = object.get(field)
		if value is BaseNumber:
			lines.append("%s：%s" % ["魔力消耗" if field == "_cost" else "威力", BaseNumber.display_text(value.number)])
	var attributes = object.get("_attributes")
	if attributes is Array:
		var labels: Array[String] = []
		for attribute in attributes:
			if attribute is String and Attributes.is_known_attribute(attribute):
				labels.append(Attributes.get_shown_attribute(attribute))
		if not labels.is_empty():
			lines.append("属性：" + "、".join(labels))
	var category = object.get("_category")
	if category is String and CardDescFormatter.ATTACK_CATEGORY_LABELS.has(category):
		lines.append("类别：" + str(CardDescFormatter.ATTACK_CATEGORY_LABELS[category]))
	var notes = object.get("_shown_notes")
	if notes is Array:
		for note in notes:
			if note is String and not note.is_empty(): lines.append(note)
	var requirements = object.get("_play_requirements")
	if requirements is Array:
		for requirement in requirements:
			if requirement is Dictionary and requirement.get("shown_note") is String and not requirement.shown_note.is_empty(): lines.append(requirement.shown_note)
	var effects = object.get("_effects")
	if effects is Array:
		for effect in effects:
			if not effect is BaseEffect: continue
			if not effect._shown_name.is_empty(): lines.append(effect._shown_name)
			for option in effect._options:
				if option is Dictionary and option.get("shown_option_name") is String and not option.shown_option_name.is_empty(): lines.append(option.shown_option_name)
	if (effects == null or (effects is Array and effects.is_empty())):
		var rel = object.get("_relate_buff")
		if rel != null and bool(rel.get("_is_active")):
			var rel_desc := CardDescFormatter.token_desc(rel)
			if not rel_desc.is_empty():
				lines.append(rel_desc)
	return "\n".join(lines)

## 仅透传已识别、公开可见且自带独立卡图的特殊令咒卡面；普通令咒或未配图时留空，由客户端回退御主卡图。
static func special_spell_image(ids, entry: Dictionary, actor: int) -> String:
	var obj = entry.get("object")
	if not (obj is BaseEffect):
		return ""
	var spell_card = obj.get_from()
	if not (spell_card is BaseCard) or spell_card._name == LoadCommandSpell.NORMAL_NAME:
		return ""
	var pdata: Dictionary = GameDataManager.find_player_data(actor)
	var in_pool: bool = LoadCommandSpell.get_command_spell(spell_card._name) != null
	var in_owner_spells: bool = (pdata.get("out_of_game", {}).get("command_spell", []) as Array).has(spell_card)
	if not in_pool and not in_owner_spells:
		return ""
	var img := str(spell_card._card_img)
	if img.is_empty() or not bool(card_view(ids, spell_card, false).get("visible", false)):
		return ""
	return img

## BUFF 只展示获准公开的来源；未解放从者的状态不暴露名称或图片。
static func buff_views(ids, source: Array, own: bool) -> Array:
	var result: Array = []
	for buff in source:
		if not buff is BaseBuff or (not own and not publicly_identifiable(buff)):
			continue
		var detail: Dictionary = identity(ids, buff, "_buff_img", own)
		if own:
			# 与单人 BUFF 完整说明一致；只有所属方允许读取关联效果与层数。
			detail["description"] = CardDescFormatter.token_desc(buff)
		var entry := {"card": detail, "active": bool(buff._is_active)}
		if buff is DefeatBuff:
			entry["defeat"] = true
		result.append(entry)
	return result
