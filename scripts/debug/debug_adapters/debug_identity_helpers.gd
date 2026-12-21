extends RefCounted

const DEALT_ZONE_POLICIES:Array = ["replace", "keep", "swap"]
const REMOVAL_DEALT_ZONE_POLICIES:Array = ["replace", "keep"]

static func retirement_zone(player_id:int, card) -> Array:
	var out:Dictionary = GameData.player_data_library[player_id]["out_of_game"]
	if card is BaseAttack: return out["attacks"]
	if card is BaseSkill: return out["skills"]
	return out["others"]

static func clear_command_spells(player_id:int, recycled_cards:Array) -> void:
	var d:Dictionary = GameData.player_data_library[player_id]
	var command_spells:Array = d.get("out_of_game", {}).get("command_spell", [])
	for card in command_spells.duplicate():
		UnregisterObjectEffects.new().exec(card)
		command_spells.erase(card)
		recycled_cards.append(card)
		card.del()
	for path in DebugValidate.player_zones(player_id):
		var zone:Array = DebugValidate.player_zones(player_id)[path]
		if zone == command_spells:
			continue
		for card in zone.duplicate():
			if card is BaseCard and is_command_spell_clone(card):
				UnregisterObjectEffects.new().exec(card)
				zone.erase(card)
				recycled_cards.append(card)
				card.del()

static func is_command_spell_clone(card) -> bool:
	if card == null: return false
	for template in LoadCommandSpell.command_spells.values():
		if card == template: return true
		if card._name == template._name and card.get_from() == template.get_from(): return true
	return false

static func source_is(object, source) -> bool:
	if object == null or source == null or !("from" in object):
		return false
	var owner = object.get_from() if object.has_method("get_from") else object.from
	return owner == source

static func same_identity(a, b) -> bool:
	if a == null or b == null: return false
	return a == b or (a._name == b._name)

static func clone_template(template, context:SessionContext) -> Dictionary:
	if context == null or !SessionGeneration.validate_context(context).ok:
		return {"ok":false, "error":"调试动作缺少有效会话来源"}
	var factory := CloneContext.new()
	if !factory.configure_template(context, [template]):
		return {"ok":false, "error":"模板来源拒绝：" + str(factory.failure_reason())}
	var copied:Dictionary = factory.copy_result(template, context)
	if !copied.ok or copied.object == null:
		return {"ok":false, "error":"模板克隆失败：" + str(copied.reason)}
	return {"ok":true, "object":copied.object}

static func find_template(pool:Array, object_name:String):
	for object in pool:
		if object != null and (object._name == object_name or str(object.get_instance_id()) == object_name):
			return object
	return null

static func conflicting_owner(object, key:String, target_id:int) -> int:
	for raw_id in GameData.player_data_library.keys():
		var player_id:int = int(raw_id)
		if player_id != target_id and same_identity(GameData.player_data_library[player_id].get(key), object):
			return player_id
	return -1

static func owners_of(object, key:String) -> Array:
	var owners:Array = []
	if object == null: return owners
	for raw_id in GameData.player_data_library.keys():
		if same_identity(GameData.player_data_library[raw_id].get(key), object):
			owners.append(int(raw_id))
	return owners

static func valid_occupancy(value:String) -> bool:
	return ["exclusive", "steal", "swap"].has(value)

static func valid_dealt_zones(value:String) -> bool:
	return DEALT_ZONE_POLICIES.has(value)

static func valid_removal_dealt_zones(value:String) -> bool:
	return REMOVAL_DEALT_ZONE_POLICIES.has(value)

static func summary(object):
	if object == null: return null
	return {"id":object.get_instance_id(), "name":object._name, "shown_name":object.get_shown_name()}

static func transfer_cards_from_source(from_id:int, to_id:int, source, context:SessionContext = null) -> void:
	var zones:Dictionary = DebugValidate.player_zones(from_id)
	for raw_path in zones.keys():
		var path := str(raw_path)
		var zone:Array = zones[raw_path]
		var destination = zone_by_path(to_id, path)
		if !(destination is Array) or destination == zone:
			continue
		for card in zone.duplicate():
			if !(card is BaseCard) or !source_is(card, source):
				continue
			UnregisterObjectEffects.new().exec(card)
			DrawCardByCard.new().exec(card, zone, destination)
			RegisterObjectEffects.new().exec(card, to_id, context)

static func zone_by_path(player_id:int, path:String):
	if !GameData.player_data_library.has(player_id):
		return null
	var current = GameData.player_data_library[player_id]
	for part in path.split("."):
		if !(current is Dictionary) or !current.has(part):
			return null
		current = current[part]
	return current if current is Array else null

static func buffs_from_owner(player_id:int, owner) -> Array:
	var result:Array = []
	if owner == null or !GameData.player_data_library.has(player_id):
		return result
	for buff in GameData.player_data_library[player_id].get("buffs", []):
		if buff is BaseBuff and source_is(buff, owner):
			result.append(buff)
	return result

static func hand_over_buffs(buffs:Array, from_id:int, to_id:int, context:SessionContext = null) -> void:
	for buff in buffs:
		ManageBuff.new().exec(buff, from_id, false, context)
		ManageBuff.new().exec(buff, to_id, true, context)

static func attach_owner_buffs(owner, player_id:int, context:SessionContext = null) -> void:
	if owner == null or !("_specials" in owner):
		return
	for buff in owner._specials.get("BUFFS", []):
		if !(buff is BaseBuff) or held_by_other(buff, player_id):
			continue
		ManageBuff.new().exec(buff, player_id, true, context)

static func detach_owner_buffs(owner, player_id:int, context:SessionContext = null) -> void:
	if owner == null or !GameData.player_data_library.has(player_id):
		return
	var declared:Array = owner._specials.get("BUFFS", []) if "_specials" in owner else []
	for buff in GameData.player_data_library[player_id].get("buffs", []).duplicate():
		if source_is(buff, owner) or declared.has(buff):
			ManageBuff.new().exec(buff, player_id, false, context)

static func held_by_other(buff, player_id:int) -> bool:
	for raw_id in GameData.player_data_library.keys():
		if int(raw_id) == player_id:
			continue
		if (GameData.player_data_library[raw_id].get("buffs", []) as Array).has(buff):
			return true
	return false

static func retire_cards_from_source(player_id:int, source, include_all_dealt_zones:bool) -> void:
	var zones:Dictionary = DebugValidate.player_zones(player_id)
	for path in zones.keys():
		var zone:Array = zones[path]
		for card in zone.duplicate():
			if !(card is BaseCard) or !source_is(card, source):
				continue
			if !include_all_dealt_zones and str(path) != "master_skills":
				continue
			var destination:Array = retirement_zone(player_id, card)
			if zone == destination:
				continue
			UnregisterObjectEffects.new().exec(card)
			DrawCardByCard.new().exec(card, zone, destination)

static func rebind_command_spell(player_id:int, recycled_cards:Array) -> void:
	clear_command_spells(player_id, recycled_cards)
	MasterManager.bind_command_spell_effects(player_id)
