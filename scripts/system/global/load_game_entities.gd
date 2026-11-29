extends RefCounted


static func load_skills(host, skills:Array, pic_path:String, from, type_name:String = "skill", source_context:Variant = null, problem_sink:Callable = Callable()) -> Array:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok: return []
	var ski_arr:Array = []
	for ski:Dictionary in skills:
		var skill_name = ski["skill_name"]
		var skill_card_img = pic_path + "/" + ski["skill_card_img"]
		var attributes = ski["attributes"]
		var cost = host.load_number(ski["cost"])
		var power = host.load_number(ski["power"])
		var ignore_limit = ski["ignore_limit"]
		var skill = BaseSkill.new(skill_name, skill_card_img, attributes, cost, power, ignore_limit, [], source.context == null)
		skill._shown_name = ski.get("shown_skill_name", "")
		var declared:Array = ski["effects"]
		skill.set_effects(host.load_effects(declared, skill, source.context))
		if skill._effects.size() != declared.size():
			host._emit_problem(EffectDescriptorCheck.card_problem(skill_name, EffectDescriptorCheck.describe_effects_problem(declared, source.context, skill)), problem_sink)
			LoadHelper.discard_rejected_card(skill)
			continue
		skill.from = from
		skill._card_back_img = LoadHelper.resolve_card_back(ski.get("card_back_img", ""), pic_path, type_name)
		skill._zoom_kind = LoadHelper.resolve_zoom_kind(ski, "skill_card_img")
		skill._is_awakened = bool(ski.get("is_awakened", type_name != "upgrade_skill"))
		LoadHelper.load_object_extras(skill, ski)
		if not LoadHelper.finalize_loaded_card(skill, source.context): return []
		ski_arr.append(skill)
	return ski_arr


static func load_attacks(host, attacks:Array, pic_path:String, from, owner_effects_data:Array = [], source_context:Variant = null, problem_sink:Callable = Callable()) -> Array:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok: return []
	var att_arr:Array = []
	for att in attacks:
		if att is String:
			var card: BaseAttack = LoadAttack.resolve(att, source.context)
			if card != null:
				card.from = from
				att_arr.append(card)
			continue
		var attack_name = att["attack_name"]
		var attack_card_img = pic_path + "/" + att["attack_card_img"]
		var attributes = att["attributes"]
		var cost = host.load_number(att["cost"])
		var power = host.load_number(att["power"])
		var attack = BaseAttack.new(attack_name, attack_card_img, attributes, cost, power, [], source.context == null)
		attack._shown_name = att.get("shown_attack_name", "")
		attack._category = att.get("category", attack._category)
		var declared:Array = att["effects"]
		attack.set_effects(host.load_effects(declared, attack, source.context))
		if attack._effects.size() != declared.size():
			host._emit_problem(EffectDescriptorCheck.card_problem(attack_name, EffectDescriptorCheck.describe_effects_problem(declared, source.context, attack)), problem_sink)
			LoadHelper.discard_rejected_card(attack)
			continue
		attack.from = from
		var back_type := "skill"
		if LoadHelper.is_card_inserted_to_deck(str(attack_name), owner_effects_data):
			back_type = "attack"
		attack._card_back_img = LoadHelper.resolve_card_back(att.get("card_back_img", ""), pic_path, back_type)
		attack._zoom_kind = LoadHelper.resolve_zoom_kind(att, "attack_card_img")
		LoadHelper.load_object_extras(attack, att)
		if not LoadHelper.finalize_loaded_card(attack, source.context): return []
		att_arr.append(attack)
	return att_arr


static func load_buffs(host, buffs:Array, pic_path:String, from, problem_sink:Callable = Callable()) -> Array:
	var buff_arr:Array = []
	for buf:Dictionary in buffs:
		var buff_name = buf["buff_name"]
		var buff_img = ""
		if buf.get("buff_img", "") != "":
			buff_img = pic_path + "/" + buf["buff_img"]
		var is_active = buf["is_active"]
		var buff_level = host.load_number(buf["buff_level"])
		var buff = BaseBuff.new(buff_name, buff_img)
		buff._shown_name = buf.get("shown_buff_name", "")
		buff._related_effect_names = (buf.get("related_effect_names", []) as Array).duplicate()
		buff._zoom_kind = LoadHelper.resolve_zoom_kind(buf, "buff_img")
		var declared:Array = buf["effects"]
		buff.set_effects(host.load_effects(declared, buff))
		if buff._effects.size() != declared.size():
			host._emit_problem(EffectDescriptorCheck.card_problem(buff_name, EffectDescriptorCheck.describe_effects_problem(declared, null, buff)), problem_sink)
			LoadHelper.discard_rejected_card(buff)
			continue
		buff._is_active = is_active
		buff.set_buff_level(buff_level)
		buff.from = from
		LoadHelper.load_object_extras(buff, buf)
		buff_arr.append(buff)
	return buff_arr


static func load_other_master_things(host, things:Array, pic_path:String, from, source_context:Variant = null, problem_sink:Callable = Callable()) -> Array:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok: return []
	var thing_arr:Array = []
	for thing:Dictionary in things:
		for copy_i in LoadHelper.thing_count(thing):
			var card = _load_one_master_thing(host, thing, pic_path, from, source.context, problem_sink)
			if card == null: continue
			thing_arr.append(card)
	return thing_arr


static func _load_one_master_thing(host, thing:Dictionary, pic_path:String, from, context, problem_sink:Callable = Callable()):
	var thing_name = thing["thing_name"]
	var card = BaseCard.new()
	card._name = thing_name
	card._shown_name = thing.get("shown_thing_name", "")
	card._card_img = pic_path + "/" + thing["card_img"]
	card._card_back_img = LoadHelper.resolve_card_back(thing.get("card_back_img", ""), pic_path, "skill")
	card._zoom_kind = LoadHelper.resolve_zoom_kind(thing, "card_img")
	var declared:Array = thing.get("effects", [])
	card.set_effects(host.load_effects(declared, card, context))
	if card._effects.size() != declared.size():
		host._emit_problem(EffectDescriptorCheck.card_problem(thing_name, EffectDescriptorCheck.describe_effects_problem(declared, context, card)), problem_sink)
		LoadHelper.discard_rejected_card(card)
		return null
	card._attributes = []
	card.from = from
	LoadHelper.load_object_extras(card, thing)
	if not LoadHelper.finalize_loaded_card(card, context):
		host._emit_problem(EffectDescriptorCheck.card_problem(thing_name, EffectDescriptorCheck.report_internal_problem("附带物来源绑定失败")), problem_sink)
		return null
	return card


static func load_map_areas(host, map_areas:Array, from) -> Array:
	var map_area_arr:Array = []
	var map_links:Array = []
	for area:Dictionary in map_areas:
		var area_name = area["area_name"]
		var score = host.load_number(area["score"])
		var move_cost = host.load_number(area["move_cost"])
		var map_area = BaseMapArea.new(area_name, score, move_cost)
		map_area._can_deploy = bool(area.get("can_deploy", false))
		var locations = load_locations(host, area["locations"], map_area)
		map_area.set_map_area_locations(locations)
		var linked_map_area_name = area["linked_map_area_name"]
		map_links.append({map_area : linked_map_area_name})
		map_area.from = from
		map_area_arr.append(map_area)
	for link_dic:Dictionary in map_links:
		for key in link_dic.keys():
			var area:BaseMapArea = key
			for a:BaseMapArea in map_area_arr:
				if a._area_name == link_dic[key]:
					area._linked_map_area = a
	return map_area_arr


static func load_locations(host, locations:Array, from) -> Array:
	var location_arr:Array = []
	for loc:Dictionary in locations:
		var magic = host.load_number(loc["magic"])
		var benefit = host.load_number(loc["benefit"])
		var pl_num_limit = loc["player_num_limit"]
		var will_move_to = loc["will_move_to"]
		var location = BaseLocation.new(magic, benefit, pl_num_limit, will_move_to)
		location_arr.append(location)
		location.from = from
	return location_arr


static func load_events(host, events:Array, pic_path:String, from, source_context:Variant = null, problem_sink:Callable = Callable()) -> Array:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok: return []
	var event_arr:Array = []
	for even:Dictionary in events:
		var card_name = even["card_name"]
		var card_img = pic_path + "/" + even["card_img"]
		var score = host.load_number(even["score"])
		var event = BaseEvent.new(card_name, card_img, score, [], source.context == null)
		var declared:Array = even["effects"]
		event.set_effects(host.load_effects(declared, event, source.context))
		if event._effects.size() != declared.size():
			host._emit_problem(EffectDescriptorCheck.card_problem(card_name, EffectDescriptorCheck.describe_effects_problem(declared, source.context, event)), problem_sink)
			LoadHelper.discard_rejected_card(event)
			continue
		event.from = from
		if not LoadHelper.finalize_loaded_card(event, source.context): return []
		event_arr.append(event)
	return event_arr


static func load_masters(host, masters:Array, pic_path:String, from) -> Array:
	var master_arr:Array = []
	for mas:Dictionary in masters:
		var master_name = mas["master_name"]
		var shown_master_name = mas["shown_master_name"]
		var header_img = pic_path + "/" + mas["header_img"]
		var master_card_img = pic_path + "/" + mas["master_card_img"]
		var command_spell_img = pic_path + "/" + mas["command_spell_img"]
		var master = BaseMaster.new(master_name, shown_master_name, header_img, master_card_img, command_spell_img)
		var effects = host.load_effects(mas["effects"], master)
		var specials = mas["specials"] as Dictionary
		var upgrade_skill = load_skills(host, mas.get("upgrade_skill", []), pic_path, master, "upgrade_skill")
		if specials.has("SKILLS"): specials["SKILLS"] = load_skills(host, specials["SKILLS"], pic_path, master)
		if specials.has("ATTACKS"): specials["ATTACKS"] = load_attacks(host, specials["ATTACKS"], pic_path, master)
		if specials.has("BUFFS"): specials["BUFFS"] = load_buffs(host, specials["BUFFS"], pic_path, master)
		if specials.has("MAP_AREAS"): specials["MAP_AREAS"] = load_map_areas(host, specials["MAP_AREAS"], master)
		if specials.has("LOCATIONS"): specials["LOCATIONS"] = load_locations(host, specials["LOCATIONS"], master)
		if specials.has("EVENTS"): specials["EVENTS"] = load_events(host, specials["EVENTS"], pic_path, master)
		if specials.has("MASTERS"): specials["MASTERS"] = load_masters(host, specials["MASTERS"], pic_path, master)
		master.set_effects(effects)
		master._specials = specials
		master._upgrade_skill = upgrade_skill
		var tags = mas["tags"] as Array
		for tag in tags: tag["from"] = master._name
		host.tag_list.append_array(tags)
		master_arr.append(master)
	return master_arr
