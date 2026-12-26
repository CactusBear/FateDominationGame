extends RefCounted

const MapDefinition = preload("res://scripts/system/map_definition.gd")
const MapRefs = preload("res://scripts/system/map_card_references.gd")
const Selection = preload("res://scripts/selection/selection_catalog.gd")
const DEFINITION_DIRS := ["maps", "rulesets", "game_modes", "card_pools"]

static func resolve_snapshot(jsons: Dictionary, mode_id: String, player_count: int = 0) -> Dictionary:
	return resolve(_documents(jsons), mode_id, player_count)


static func _documents(jsons: Dictionary) -> Dictionary:
	var documents := {}
	for file in jsons:
		documents[file] = JSON.parse_string(jsons[file].get_string_from_utf8())
	return documents


static func local_choices(root: String) -> Array:
	var snapshot := MatchSaveContent.collect(root)
	if not snapshot.ok: return [snapshot]
	var documents := _documents(snapshot.jsons)
	var choices := []
	for file in documents:
		if file.get_base_dir() != "game_modes": continue
		var id: String = file.get_file().get_basename()
		var selected := resolve(documents, id)
		selected.label = selected.mode.name if selected.ok else id
		choices.append(selected)
	return choices


static func map_choice_label(entry: Dictionary, choices: Array) -> String:
	var name: String = entry.map.get("name", entry.mode.map)
	for other in choices:
		if other.ok and other.mode.id != entry.mode.id and other.mode.map == entry.mode.map and other.mode.selection == entry.mode.selection:
			var suffix: String = entry.rules.get("name", entry.mode.ruleset)
			if other.mode.ruleset == entry.mode.ruleset:
				return "%s · %s" % [name, entry.mode.name]
			return "%s · %s" % [name, suffix]
	return name

static func roster(selected: Dictionary, role: String, templates: Array) -> Array:
	if not selected.get("ok", false): return []
	if selected.mode.card_pool == "all": return templates.duplicate()
	var names := {}
	for path in selected.cards:
		if path.begins_with(role + "s/"):
			names[selected.cards[path][role + "_name"]] = true
	return templates.filter(func(template): return names.has(template._name))

static func declaration_error(file: String, data: Variant) -> String:
	var folder := file.get_slice("/", 0)
	if folder not in DEFINITION_DIRS: return ""
	if not data is Dictionary or not _id(data.get("id")): return file + ".id 标识无效"
	var expected := folder + "/" + str(data.id) + ".json"
	if file != expected: return file + ".id 请检查重复标识，声明路径应为 " + expected
	return ""


static func resolve(documents: Dictionary, mode_id: String, player_count: int = 0) -> Dictionary:
	if not _id(mode_id): return _invalid("game_modes", "模式标识无效")
	for file in documents:
		var issue := declaration_error(file, documents[file])
		if not issue.is_empty(): return {"ok":false,"error":issue}
	var path := "game_modes/%s.json" % mode_id
	var mode = documents.get(path)
	if not mode is Dictionary or mode.get("version") != 1 or mode.get("id") != mode_id:
		return _invalid(path, "缺少模式或版本、标识无效")
	for field in ["map", "ruleset", "selection", "card_pool"]:
		if not _id(mode.get(field)): return _invalid(path + "." + field, "引用标识无效")
	if not mode.get("name") is String or mode.name.strip_edges().is_empty(): return _invalid(path + ".name", "需要显示名")
	var players = mode.get("players")
	if not players is Dictionary or not _count(players.get("min")) or not _count(players.get("max")) or players.min > players.max:
		return _invalid(path + ".players", "人数范围无效")
	if player_count != 0 and (player_count < players.min or player_count > players.max): return _invalid(path + ".players", "当前人数不适用")
	var map_path := "maps/%s.json" % mode.map
	var parsed := MapDefinition.validate(documents.get(map_path), map_path)
	if not parsed.ok: return parsed
	if parsed.data.id != mode.map: return _invalid(map_path + ".id", "地图标识与引用不一致")
	var rules_path := "rulesets/%s.json" % mode.ruleset
	var rules = documents.get(rules_path)
	if not rules is Dictionary or rules.get("id") != mode.ruleset or rules.get("version") != 1:
		return _invalid(rules_path, "缺少规则集或版本、标识无效")
	var selection := Selection.resolve(JSON.stringify(documents.get("selection_modes.json")).to_utf8_buffer(), mode.selection, true)
	if not selection.ok: return selection
	var cards := {}
	if mode.card_pool == "all":
		for file in documents:
			if MapRefs.is_card(file): cards[file] = documents[file]
	else:
		var pool_path := "card_pools/%s.json" % mode.card_pool
		var pool = documents.get(pool_path)
		if not pool is Dictionary or pool.get("version") != 1 or pool.get("id") != mode.card_pool or not pool.get("cards") is Array:
			return _invalid(pool_path, "卡池声明无效")
		for file in pool.cards:
			if not file is String or not MapRefs.is_card(file) or not documents.has(file) or cards.has(file):
				return _invalid(pool_path, "卡牌路径缺失、未知或重复")
			cards[file] = documents[file]
	var areas: Array = parsed.data.areas
	var deploy_capacity := 0
	for area in areas:
		if not area.can_deploy: continue
		for seat in area.locations:
			if seat.can_deploy:
				deploy_capacity += int(players.max) if seat.capacity == -1 else int(seat.capacity)
	if deploy_capacity < players.max:
		return _invalid(map_path + ".areas", "可部署席位不足以容纳模式最大人数")
	var capacity := _selection_capacity(cards, selection.mode)
	if not capacity.ok: return capacity
	if capacity.value < players.max: return _invalid(path + ".players", "卡池的选人容量小于模式最大人数")
	var decks := _check_deck_references(cards)
	if not decks.ok: return decks
	var area_ids := areas.map(func(area): return area.id)
	var roles = mode.get("area_roles")
	if not roles is Dictionary: return _invalid(path + ".area_roles", "需要战区角色表")
	for role in roles:
		if not _id(role) or not area_ids.has(roles[role]): return _invalid(path + ".area_roles", "未知战区或角色标识")
	rules = rules.duplicate(true)
	if roles.has("tiebreak"): rules.victory_tiebreak_area_id = roles.tiebreak
	var prepared := preload("res://scripts/system/global/initial_match_resources.gd").validate_definition(rules, rules_path)
	if not prepared.ok: return prepared
	var progress: Dictionary = prepared.resources.progress_rules
	var climax := {}
	for file in cards:
		if not file.begins_with("situations/"): continue
		var card = cards[file]
		if not card is Dictionary or not card.get("is_climax", false) is bool:
			return _invalid(file, "局势声明或 is_climax 类型无效")
		if card.get("is_climax", false):
			var key = card.get("card_name")
			if not key is String or key.is_empty(): return _invalid(file, "缺少高潮局势标识")
			climax[key] = climax.get(key, 0) + 1
	for template_id in progress.climax_schedule.values():
		if climax.get(template_id, 0) != 1:
			return _invalid(rules_path + ".climax_schedule", "请在卡池中提供唯一的高潮局势 %s" % template_id)
	for event in progress.event_placements:
		if not area_ids.has(event.area_id): return _invalid(rules_path + ".event_placements", "未知战区 %s" % event.area_id)
	if not progress.victory_tiebreak_area_id.is_empty() and not area_ids.has(progress.victory_tiebreak_area_id):
		return _invalid(rules_path + ".victory_tiebreak_area_id", "未知决胜战区")
	var issue := MapRefs.check_cards(cards, parsed.references)
	if not issue.is_empty(): return {"ok":false,"error":issue}
	return {"ok":true,"mode":mode,"map":parsed.data,"rules":rules,"selection":selection.mode,"cards":cards,"resources":prepared.resources}


static func _check_deck_references(cards: Dictionary) -> Dictionary:
	# 从选定卡池解析，不让本机已加载的全量模板掩盖缺牌。
	var attacks := []
	var spells := {}
	for file in cards:
		var card = cards[file]
		if not card is Dictionary: return _invalid(file, "卡牌声明必须是对象")
		if file.begins_with("attacks/"): attacks.append(card)
		if file.begins_with("command_spells/"):
			var name = card.get("card_name")
			if not name is String or name.is_empty() or spells.has(name): return _invalid(file + ".card_name", "令咒标识缺失或重复")
			spells[name] = true
	for file in cards:
		if file.get_slice("/", 0) not in ["masters", "servants"]: continue
		var checked := _check_specials(cards[file], file, attacks, spells)
		if not checked.ok: return checked
	return {"ok":true}


static func _check_specials(card: Variant, path: String, attacks: Array, spells: Dictionary) -> Dictionary:
	if not card is Dictionary or not card.get("specials") is Dictionary:
		return _invalid(path + ".specials", "需要角色配件声明")
	var extras: Dictionary = card.specials
	var deck = extras.get("ATTACKS", [])
	if not deck is Array: return _invalid(path + ".specials.ATTACKS", "需要攻击牌列表")
	for i in deck.size():
		var ref = deck[i]
		if ref is Dictionary: continue
		if not ref is String or LoadAttack.resolve_definition(ref, attacks).is_empty():
			return _invalid("%s.specials.ATTACKS[%d]" % [path,i], "请在卡池中补齐攻击牌 %s" % str(ref).left(100))
	for name in LoadCommandSpell.declared_names(extras):
		if not spells.has(name): return _invalid(path + ".specials.COMMAND_SPELLS", "请在卡池中补齐令咒 %s" % name)
	var masters = extras.get("MASTERS", [])
	if not masters is Array: return _invalid(path + ".specials.MASTERS", "需要御主列表")
	for i in masters.size():
		var nested := _check_specials(masters[i], "%s.specials.MASTERS[%d]" % [path,i], attacks, spells)
		if not nested.ok: return nested
	return {"ok":true}


static func _selection_capacity(cards: Dictionary, selection: Dictionary) -> Dictionary:
	var masters := []
	var servants := []
	var names := {}
	for path in cards:
		var kind: String = path.get_slice("/", 0)
		if kind not in ["masters", "servants"]: continue
		var card = cards[path]
		var field := "master_name" if kind == "masters" else "servant_name"
		if not card is Dictionary or not card.get(field) is String: return _invalid(path, "卡牌缺少标识")
		var key: String = kind + "/" + card[field]
		if names.has(key): return _invalid(path, "卡池含重复角色标识 %s" % card[field])
		names[key] = true
		if kind == "masters":
			masters.append({"_name":card[field]})
		else:
			if not card.get("servant_class") is String: return _invalid(path, "缺少从者职阶")
			servants.append({"_name":card[field],"_servant_class":card.servant_class})
	var selector = Selection.registered_script(selection.script).new()
	var seats: int = selector.capacity(masters, servants, selection)
	if not selector.error.is_empty(): return _invalid("selection_modes.json", selector.error)
	return {"ok":true,"value":seats}


static func _id(value: Variant) -> bool:
	return value is String and not value.is_empty() and value.is_valid_identifier()


static func _count(value: Variant) -> bool:
	return (value is int or value is float) and value >= 1 and value <= 2147483647 and floor(value) == value


static func _invalid(path: String, reason: String) -> Dictionary:
	return {"ok":false,"error":"%s: %s" % [path, reason]}
