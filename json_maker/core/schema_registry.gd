class_name JsonMakerSchemaRegistry
extends RefCounted

## 负责 types.json 的种类/条目继承解析、干净最小模板构造（blank/blank_required）、
## 自定义牌定位与导出配置覆写管理。

const TYPES_PATH := "res://json_maker/types.json"
const EXPORT_CFG := "user://json_maker_export.cfg"
const EXPORT_KEYS := ["root", "folder_name", "serial_digits", "pattern_defaults", "sub_image_prefix", "zip_layout"]
const ZIP_LAYOUTS := ["project", "root", "folder", "flat"]

var types:Dictionary = {}
var export_overrides:Dictionary = {}


func load_types() -> void:
	var raw := FileAccess.get_file_as_string(TYPES_PATH)
	var parsed = JSON.parse_string(raw)
	types = parsed if parsed is Dictionary else {}


func kind_spec(kind_id:String) -> Dictionary:
	var kinds:Dictionary = types.get("kinds", {})
	var raw:Dictionary = kinds.get(kind_id, {})
	if raw.is_empty():
		return {}
	if not raw.has("extends"):
		return raw
	var base := kind_spec(str(raw.extends)).duplicate(true)
	for key in raw:
		if key != "extends" and key != "fields_extra":
			base[key] = raw[key]
	if raw.has("fields_extra"):
		var merged:Array = base.get("fields", []).duplicate(true)
		var index_by_key := {}
		for i in merged.size():
			index_by_key[str(merged[i].get("key", ""))] = i
		for extra in raw.fields_extra:
			var ek := str(extra.get("key", ""))
			if index_by_key.has(ek):
				merged[int(index_by_key[ek])] = extra
			else:
				merged.append(extra)
		base["fields"] = merged
	return base


func item_spec(item_id:String) -> Dictionary:
	if types.get("kinds", {}).has(item_id):
		return kind_spec(item_id)
	return types.get("items", {}).get(item_id, {})


func file_kinds() -> Array:
	var out:Array = []
	for kind_id in types.get("kinds", {}):
		var spec := kind_spec(str(kind_id))
		if bool(spec.get("nested_only", false)):
			continue
		out.append({"id": str(kind_id), "shown": str(spec.get("shown", kind_id))})
	return out


func default_zoom_for(spec:Dictionary, field_key:String) -> String:
	for field in spec.get("fields", []):
		if str(field.get("key", "")) == field_key:
			var dz := str(field.get("default_zoom", ""))
			if dz != "":
				return dz
	if field_key == "header_img":
		return "avatar"
	if field_key == "buff_img":
		return "token"
	var id_key := str(spec.get("identity", ""))
	if id_key == "buff_name" or id_key == "thing_name":
		return "token"
	return "card"


## 新建空白顶层卡：只写必填键（彻底消除 faces:"" / zoom_kind:"" / climax_round:0 等污染）。
func blank(kind_id:String) -> Dictionary:
	if kind_id == "map": return {"version":1,"id":"","name":"","areas":[],"edges":[]}
	if kind_id == "map_area":
		return {"id":"","name":"","aliases":[],"score":0,"move_cost":0,"score_need_win":false,
			"can_deploy":true,"can_move_to":true,"magic_source":"","locations":[]}
	if kind_id == "map_location":
		return {"id":"","magic":0,"benefit":0,"capacity":1,"can_deploy":true,"will_move_to":true}
	if kind_id == "ruleset":
		return {
			"version": 1, "id": "", "name": "",
			"initial_resources": {
				"magic": 4, "score": 0, "lives": 1,
				"command_spell_count": 3, "command_spell_limit": 3,
				"magic_limit": 12, "hand_limit": 3, "skill_zone_magic_limit": 8,
				"play_limit": 2, "regular_play_min": 2,
			},
			"card_deal_rules": [
				{"special_key": "ATTACKS", "area": "deck", "shuffle": true, "concealed": false},
				{"special_key": "SKILLS", "area": "servant_skills", "shuffle": false, "concealed": false},
			],
			"refill_reshuffle_discard": true, "route_mode": "player", "route_max_steps": 0,
			"total_rounds": 11, "event_placements": [], "climax_schedule": {}, "climax_keep_counts": {},
			"battle_scoring": {"competition_min_players": 2, "tie_rounding": "ceil"},
			"victory_tiebreak_area_id": "", "phases": [],
		}
	if kind_id == "ruleset_phase":
		return {"name": "", "label": "", "start": "prepare_phase_start", "mid": "prepare_phase", "end": "prepare_phase_end"}
	if kind_id == "ruleset_operation":
		return {"type": "operation", "func_name": "edit_score", "target": "all_active", "amount": 1, "next": ""}
	if kind_id == "game_mode":
		return {
			"version": 1, "id": "", "name": "",
			"map": "", "ruleset": "", "selection": "",
			"players": {"min": 1, "max": 4},
			"card_pool": "all",
			"area_roles": {},
		}
	var spec := kind_spec(kind_id)
	if spec.is_empty():
		return {}
	var data := blank_required(kind_id)
	if kind_id == "attack":
		var defaults:Dictionary = spec.get("pattern_defaults", {})
		if defaults.has("category") and str(data.get("category", "")) == "":
			data["category"] = str(defaults.category)
	return data


## 只填标了 required 的键；用于新建卡牌、子牌与条目，保证干净零冗余。
func blank_required(item_id:String) -> Dictionary:
	var spec := item_spec(item_id)
	var data := {}
	for field in spec.get("fields", []):
		if bool(field.get("required", false)):
			data[field.key] = default_of(field)
	for item in spec.get("lists", []):
		if bool(item.get("required", false)):
			data[item.key] = []
	for group in spec.get("groups", []):
		if bool(group.get("required", false)):
			data[group.key] = {}
	for block in spec.get("blocks", []):
		if bool(block.get("required", false)):
			data[block.key] = []
	if item_id == "effect" and not data.has("options") and not data.has("funcs"):
		data["funcs"] = []
	return data


func default_of(field:Dictionary):
	if field.has("default"):
		var d = field["default"]
		if d is Dictionary or d is Array:
			return d.duplicate(true)
		return d
	match str(field.get("control", "text")):
		"bool":
			return false
		"int":
			return int(field.get("min", 0))
		"number":
			return {"number": 0, "can_change": true, "is_pure_number": true}
		"attributes", "time_points", "lines", "keywords", "requirements", "faces", "requires":
			return []
		"dict":
			return {}
		"choice":
			var choices:Array = field.get("choices", [])
			return str(choices[0]) if not choices.is_empty() else ""
	return ""


func known_keys_of(spec:Dictionary) -> Dictionary:
	var out := {}
	for field in spec.get("fields", []):
		out[str(field.key)] = true
	for item in spec.get("lists", []):
		out[str(item.key)] = true
	for group in spec.get("groups", []):
		out[str(group.key)] = true
	for block in spec.get("blocks", []):
		out[str(block.key)] = true
	return out


func custom_card_kind(type_id:String) -> String:
	for item in types.get("custom_card_types", []):
		if str(item.type) == type_id:
			return str(item.kind)
	return ""


func infer_card_kind_from_data(card:Dictionary) -> String:
	if card.has("attack_name"):
		return "attack"
	if card.has("skill_name"):
		return "upgrade_skill" if card.has("is_awakened") else "skill"
	if card.has("buff_name"):
		return "buff"
	if card.has("thing_name"):
		return "thing"
	if card.has("magic") and card.has("card_name"):
		return "situation"
	if card.has("score") and card.has("card_name"):
		return "event"
	if card.has("card_name"):
		return "command_spell"
	return ""


func custom_cards(value, catalog, out:Array = []) -> Array:
	if value is Dictionary:
		if value.has("func_name"):
			out.append_array(_custom_cards_of_block(value, catalog))
		for key in value:
			custom_cards(value[key], catalog, out)
	elif value is Array:
		for item in value:
			custom_cards(item, catalog, out)
	return out


func _custom_cards_of_block(block:Dictionary, catalog) -> Array:
	var out:Array = []
	var func_name := str(block.get("func_name", ""))
	var op:Dictionary = catalog.operation_of(func_name)
	var params:Array = block.get("parameters", []) if block.get("parameters") is Array else []
	var data_at := -1
	var type_at := -1
	for i in op.get("params", []).size():
		match catalog.param_kind(func_name, str(op.params[i].name)):
			"card_data":
				data_at = i
			"custom_card_type":
				type_at = i
	if data_at < 0 or data_at >= params.size() or not params[data_at] is Dictionary:
		return out
	var type_id := str(params[type_at]) if type_at >= 0 and type_at < params.size() and params[type_at] is String else ""
	var kind := custom_card_kind(type_id)
	if kind == "":
		kind = infer_card_kind_from_data(params[data_at])
	if kind != "":
		out.append({"card": params[data_at], "kind": kind})
	return out


# =============== 导出设置覆写 ===============

func export_spec(item_id:String) -> Dictionary:
	var spec := item_spec(item_id)
	var own:Dictionary = export_overrides.get(item_id, {})
	if own.is_empty():
		return spec
	var merged := spec.duplicate(true)
	for key in EXPORT_KEYS:
		if own.has(key):
			merged[key] = own[key]
	var images:Dictionary = own.get("images", {})
	for field in merged.get("fields", []):
		if images.has(str(field.key)):
			field["file_name"] = images[str(field.key)]
	return merged


func export_fields(item_id:String) -> Dictionary:
	var spec := item_spec(item_id)
	var images:Array = []
	for field in spec.get("fields", []):
		if str(field.get("control", "")) == "image":
			images.append({"key": str(field.key), "shown": str(field.get("shown", field.key)), "default": str(field.get("file_name", "{identity}"))})
	return {"root": str(spec.get("root", "")), "file": str(spec.get("file", "")), "images": images}


func export_kinds() -> Array:
	var out:Array = []
	for kind_id in types.get("kinds", {}):
		var fields := export_fields(str(kind_id))
		if fields.root != "" or not fields.images.is_empty():
			out.append({"id": str(kind_id), "shown": str(kind_spec(str(kind_id)).get("shown", kind_id))})
	return out


func set_export(item_id:String, key:String, value) -> void:
	if not export_overrides.has(item_id):
		export_overrides[item_id] = {}
	if value == null:
		export_overrides[item_id].erase(key)
	else:
		export_overrides[item_id][key] = value
	if export_overrides[item_id].is_empty():
		export_overrides.erase(item_id)


func set_export_image(item_id:String, field_key:String, pattern) -> void:
	var images:Dictionary = export_overrides.get(item_id, {}).get("images", {}).duplicate()
	if pattern == null:
		images.erase(field_key)
	else:
		images[field_key] = pattern
	set_export(item_id, "images", null if images.is_empty() else images)


func reset_export(item_id:String) -> void:
	export_overrides.erase(item_id)


func global_export(key:String, fallback):
	return export_overrides.get("_global", {}).get(key, fallback)


func load_export_settings(cfg_path := EXPORT_CFG) -> void:
	export_overrides = {}
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) != OK:
		return
	for key in cfg.get_section_keys("export") if cfg.has_section("export") else []:
		var value = cfg.get_value("export", key)
		if value is Dictionary:
			export_overrides[key] = value


func save_export_settings(cfg_path := EXPORT_CFG) -> bool:
	var cfg := ConfigFile.new()
	for key in export_overrides:
		cfg.set_value("export", key, export_overrides[key])
	return cfg.save(cfg_path) == OK
