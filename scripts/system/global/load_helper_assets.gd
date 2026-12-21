extends RefCounted

static var CARD_BACK_FILES := {
	"master" : "master_card_back.png",
	"servant" : "servant_card_back.png",
	"attack" : "attack_card_back.png",
	"skill" : "skill_card_back.png",
	"event" : "event_card_back.png",
	"situation" : "situation_card_back.png",
	"climax_situation" : "climax_situation_card_back.png",
	"command_spell" : "command_spell_card_back.png",
	"upgrade_skill" : "upgrade_skill_card_back.png"
}

static var ARRAY_INSERT_FUNCS := {
	"add_to_array": 1,
	"draw_card_by_card": 2,
	"draw_card_by_index": 1,
}
static var DECK_QUERY_FUNCS := ["get_player_deck"]

const ZOOM_KIND_CARD := "card"
const ZOOM_KIND_AVATAR := "avatar"
const ZOOM_KIND_TOKEN := "token"
static var ZOOM_KINDS := [ZOOM_KIND_CARD, ZOOM_KIND_AVATAR, ZOOM_KIND_TOKEN]


static func is_card_inserted_to_deck(card_name:String, effects_data:Array) -> bool:
	if card_name == "":
		return false
	for eff in effects_data:
		if not (eff is Dictionary):
			continue
		var funcs = eff.get("funcs", [])
		if not (funcs is Array):
			continue
		if not _funcs_mention_name(funcs, card_name):
			continue
		var deck_vars := {}
		_collect_deck_vars(funcs, deck_vars)
		if deck_vars.is_empty():
			continue
		if _funcs_insert_into_vars(funcs, deck_vars):
			return true
	return false


static func _collect_deck_vars(funcs:Array, out:Dictionary) -> void:
	for f in funcs:
		if not (f is Dictionary):
			continue
		if DECK_QUERY_FUNCS.has(str(f.get("func_name", ""))):
			var vi = f.get("var_index", -1)
			if typeof(vi) == TYPE_FLOAT or typeof(vi) == TYPE_INT:
				if int(vi) != -1:
					out[int(vi)] = true
		for nested in _nested_func_lists(f):
			_collect_deck_vars(nested, out)


static func _funcs_insert_into_vars(funcs:Array, deck_vars:Dictionary) -> bool:
	for f in funcs:
		if not (f is Dictionary):
			continue
		var fname := str(f.get("func_name", ""))
		if ARRAY_INSERT_FUNCS.has(fname):
			var target_pos:int = ARRAY_INSERT_FUNCS[fname]
			var ps = f.get("parameters", [])
			if ps is Array and target_pos < ps.size():
				var target = ps[target_pos]
				if target is Dictionary and target.has("self_var"):
					if deck_vars.has(int(target["self_var"])):
						return true
		for nested in _nested_func_lists(f):
			if _funcs_insert_into_vars(nested, deck_vars):
				return true
	return false


static func _funcs_mention_name(funcs:Array, target_name:String) -> bool:
	for f in funcs:
		if not (f is Dictionary):
			continue
		for p in (f.get("parameters", []) if f.get("parameters") is Array else []):
			if typeof(p) == TYPE_STRING and str(p) == target_name:
				return true
		for nested in _nested_func_lists(f):
			if _funcs_mention_name(nested, target_name):
				return true
	return false


static func _nested_func_lists(f:Dictionary) -> Array:
	var result:Array = []
	for p in (f.get("parameters", []) if f.get("parameters") is Array else []):
		if p is Array:
			var only_func_descs := true
			for item in p:
				if not (item is Dictionary and item.has("func_name")):
					only_func_descs = false
					break
			if only_func_descs and not p.is_empty():
				result.append(p)
		elif p is Dictionary and p.has("func_name"):
			result.append([p])
	return result


static func resolve_zoom_kind(data:Dictionary, img_field:String) -> String:
	var kind := str(data.get(img_field + "_zoom_kind", ""))
	if kind == "":
		kind = str(data.get("zoom_kind", ""))
	if !ZOOM_KINDS.has(kind):
		return ""
	return kind


static func resolve_card_back(card_back_img:String, dir_path:String, type_name:String, card_backs_dir:String) -> String:
	if card_back_img != "":
		return dir_path + "/" + card_back_img
	if !CARD_BACK_FILES.has(type_name):
		return ""
	return card_backs_dir.path_join(CARD_BACK_FILES[type_name])


static func thing_count(thing) -> int:
	if not thing is Dictionary or not thing.has("count"):
		return 1
	var raw = thing["count"]
	if (raw is int or (raw is float and raw == floor(raw))) and int(raw) >= 0:
		return int(raw)
	push_error("附带物 count 必须是非负整数：" + str(thing.get("thing_name", "")) + " = " + str(raw))
	return 0


static func bind_things_to_buffs(things_data:Array, thing_objs:Array, buffs:Array) -> void:
	var expanded:Array = []
	for data in things_data:
		for copy_i in thing_count(data):
			expanded.append(data)
	things_data = expanded
	for i in range(mini(things_data.size(), thing_objs.size())):
		var buff_name: String = str((things_data[i] as Dictionary).get("relate_buff", ""))
		if buff_name == "":
			continue
		for buff in buffs:
			if str(buff._name) == buff_name:
				thing_objs[i]._relate_buff = buff
				break
