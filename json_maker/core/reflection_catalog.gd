class_name JsonMakerReflectionCatalog
extends RefCounted

## 负责全部有限规则枚举与动态候选查询：
## 同步 RuleConventions、time_points.gd、Attributes、GameData.new_player_data()、
## ReplayStatePolicy（对象属性读写分离）、selection_modes.json（动态职阶）、
## MapData（动态魔力来源）与全卡库标签/内部名扫描。

const SELECTION_MODES_PATH := "res://data/selection_modes.json"
const TAG_LIST_CACHE_PATH := "res://data/tag_list.json"
const ReplayStatePolicy = preload("res://scripts/match/replay_state_policy.gd")

var _maker
var time_points:Array = []
var attributes:Array = []
var player_keys:Array = []
var player_key_types:Dictionary = {}
var _used_values = null
var _library_names = null
var _value_source_cache := {}
var _servant_classes_cache = null
var _magic_sources_cache = null


func _init(maker) -> void:
	_maker = maker


func reset_caches() -> void:
	_used_values = null
	_library_names = null
	_value_source_cache.clear()
	_servant_classes_cache = null
	_magic_sources_cache = null


func load_all() -> void:
	reset_caches()
	_load_time_points()
	_load_attributes()
	_load_player_keys()


func time_point_shown(point_id:String) -> String:
	var shown := time_point_known(point_id)
	return shown if shown != "" else point_id


func time_point_known(point_id:String) -> String:
	for item in time_points:
		if item.id == point_id:
			return item.shown
	return ""


func time_point_groups() -> Array:
	var out:Array = []
	var placed := {}
	for group in _maker.types.get("time_point_groups", []):
		var items:Array = []
		for point_id in group.get("points", []):
			var shown := time_point_known(str(point_id))
			if shown == "":
				continue
			items.append({"id": str(point_id), "shown": shown})
			placed[str(point_id)] = true
		if not items.is_empty():
			out.append({"shown": str(group.get("shown", "")), "points": items})
	var rest:Array = time_points.filter(func(p): return not placed.has(p.id))
	if not rest.is_empty():
		out.append({"shown": "未分类", "points": rest})
	return out


func kind_choices(kind:String) -> Array:
	match kind:
		"tag_type":
			return _convention_choices(RuleConventions.TAG_TYPES)
		"location_target_slot":
			return _convention_choices(RuleConventions.LOCATION_TARGET_SLOTS)
		"phase_name":
			return _convention_choices(RuleConventions.PHASE_NAMES)
		"phase_mids":
			return _convention_choices(RuleConventions.PHASE_MIDS)
		"payment_purpose":
			return _convention_choices(RuleConventions.PAYMENT_PURPOSES)
		"action_requirement":
			return _convention_choices(RuleConventions.ACTION_REQUIREMENTS)
		"builtin_effect_name":
			return _convention_choices(RuleConventions.BUILTIN_RULE_EFFECTS)
		"keyword", "keywords":
			return _convention_choices(RuleConventions.CARD_KEYWORDS)
		"zoom_kind":
			return _zoom_kind_choices()
		"servant_class":
			return _dynamic_servant_classes()
		"magic_source":
			return _dynamic_magic_sources()
		"log_type":
			return _log_type_choices()
		"initial_zone":
			return _initial_zone_choices()
		"operation_name":
			return _operation_name_choices()
		"dict_key":
			return _dict_key_choices()
	return _maker.types.get("kind_choices", {}).get(kind, [])


func _dict_key_choices() -> Array:
	var out:Array = _maker.types.get("kind_choices", {}).get("dict_key", []).duplicate(true)
	var seen := {}
	for it in out:
		seen[str(it.get("v", ""))] = true
	for src in [RuleConventions.VALUES_MAGIC_KEYS, RuleConventions.KNOWN_INFO_SUBKEYS]:
		for item in src:
			var id := str(item.get("id", ""))
			if id != "" and not seen.has(id):
				seen[id] = true
				out.append({"v": id, "shown": str(item.get("shown", id))})
	return out


func kind_choice_groups(kind:String) -> Array:
	var items:Array = []
	for c in kind_choices(kind):
		var v = _whole_num(c.get("v"))
		items.append({"id": "" if v == null else str(v), "shown": str(c.get("shown", "")), "value": v})
	return [] if items.is_empty() else [{"shown": "可选值", "items": items}]


func card_back_groups() -> Array:
	var names := {"climax_situation": "高潮局势牌"}
	for c in kind_choices("custom_card_type"):
		names[str(c.v)] = str(c.shown)
	var items:Array = []
	for key in LoadHelper.CARD_BACK_FILES:
		var id := str(key)
		items.append({"id": id, "shown": str(names.get(id, _maker.kind_spec(id).get("shown", "")))})
	return [{"shown": "卡背种类", "items": items}]


func used_value_groups(func_name:String, param_name:String) -> Array:
	if not _used_values is Dictionary:
		_used_values = {}
		var param_names := {}
		for kind in _maker.file_kinds():
			for file in _maker.list_files(str(kind.id)):
				_collect_used(_maker.read_json(str(file.path)), param_names)
	var found:Dictionary = _used_values.get(func_name + ":" + param_name, {})
	if found.is_empty():
		return []
	var rows:Array = found.values()
	rows.sort_custom(func(a, b): return a.id < b.id if a.count == b.count else a.count > b.count)
	var items:Array = []
	for row in rows:
		items.append({"id": row.id, "shown": "", "value": row.value})
	return [{"shown": "卡库里用过的", "items": items}]


func internal_name_groups(data, source:String = "") -> Array:
	var rules:Dictionary = _maker.types.get("name_rules", {})
	var fields:Dictionary = rules.get("fields", {})
	var shown_keys:Dictionary = rules.get("shown", {})
	var sources:Dictionary = _maker.types.get("internal_name_sources", {}).get(source, {})
	var allowed_fields:Array = sources.get("fields", [])
	var allowed_kinds:Array = sources.get("kinds", [])
	var found := {}
	_collect_names(data, fields, shown_keys, found)
	var first:Array = []
	var rest:Array = []
	if source == "effect_name":
		var builtin_effs:Array = []
		for item in RuleConventions.BUILTIN_RULE_EFFECTS:
			builtin_effs.append({"id": str(item.id), "shown": str(item.shown) + " [" + str(item.mount) + "]"})
		first.append({"shown": "内置规则效果（系统约定）", "items": builtin_effs})
	elif source == "buff_name":
		var builtin_buffs:Array = []
		for item in RuleConventions.BUILTIN_BUFFS:
			builtin_buffs.append({"id": str(item.id), "shown": str(item.shown)})
		first.append({"shown": "内置系统状态", "items": builtin_buffs})
	for field in fields:
		if found.has(field):
			var group := {"shown": "这张卡里的" + str(fields[field]), "items": found[field]}
			(first if sources.is_empty() or allowed_fields.has(field) else rest).append(group)
	if source == "effect_name" or source == "buff_name":
		var cross_items:Array = _cross_library_field_names(source)
		if not cross_items.is_empty():
			first.append({"shown": "全卡库里的" + str(fields.get(source, source)), "items": cross_items})
	for group in library_name_groups():
		var fit := sources.is_empty()
		for kind in allowed_kinds:
			if str(group.shown) == "卡库里的" + str(_maker.kind_spec(str(kind)).get("shown", kind)):
				fit = true
		(first if fit else rest).append(group)
	for group in rest:
		first.append({"shown": "其他 · " + str(group.shown), "items": group.items})
	return first


func library_name_groups() -> Array:
	if _library_names is Array:
		return _library_names
	_library_names = []
	for kind in _maker.types.get("name_library", {}).get("kinds", []):
		var spec:Dictionary = _maker.kind_spec(str(kind))
		var items:Array = []
		for file in _maker.list_files(str(kind)):
			var card = _maker.read_json(str(file.path))
			var cards:Array = card if card is Array else [card]
			for one in cards:
				if one is Dictionary and str(one.get(spec.get("identity", ""), "")) != "":
					items.append({"id": str(one[spec.identity]), "shown": str(one.get(spec.get("shown_key", ""), ""))})
		if not items.is_empty():
			_library_names.append({"shown": "卡库里的" + str(spec.get("shown", kind)), "items": items})
	return _library_names


func object_property_groups(kind:String = "") -> Array:
	var writable_only := kind == "object_writable_property"
	var rule = _maker.types.get("object_property_filters", {}).get(kind)
	var want_types:Array = rule.get("types", []) if rule is Dictionary else []
	return script_property_groups(_maker.types.get("object_classes", {}).get("scripts", {}), want_types, writable_only)


func property_source_groups(kind:String) -> Array:
	var scripts = _maker.types.get("property_sources", {}).get(kind)
	return script_property_groups(scripts, [], false, true) if scripts is Dictionary else []


func script_property_groups(scripts:Dictionary, want_types:Array = [], writable_only:bool = false, hide_model:bool = false) -> Array:
	var names:Dictionary = _maker.types.get("property_names", {})
	var out:Array = []
	for group in scripts:
		var script_path := str(scripts[group])
		var script = load(script_path) if ResourceLoader.exists(script_path) else null
		if not script is Script:
			continue
		var cls_name := str(script.get_global_name())
		var items:Array = []
		for prop in script.get_script_property_list():
			var pname := str(prop.name)
			if int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 or pname.ends_with(".gd"):
				continue
			if hide_model and pname == "_model":
				continue
			if writable_only and not _is_writable_property(cls_name, pname):
				continue
			if not want_types.is_empty():
				var ptype := str(prop.class_name) if str(prop.get("class_name", "")) != "" else type_string(int(prop.type))
				if not want_types.has(ptype):
					continue
			items.append({"id": pname, "shown": str(names.get(pname, ""))})
		if not items.is_empty():
			out.append({"shown": str(group), "items": items})
	return out


func player_key_groups(kind:String = "") -> Array:
	var names:Dictionary = _maker.types.get("player_key_names", {})
	var rule = _maker.types.get("player_key_filters", {}).get(kind)
	var items:Array = []
	var keys:Array = player_keys.duplicate()
	if kind in ["", "player_key", "player_countable_key"]:
		for dyn in RuleConventions.DYNAMIC_PLAYER_KEYS:
			var dk := str(dyn.id)
			if not keys.has(dk):
				keys.append(dk)
	if rule is Dictionary:
		for extra in rule.get("extra", []):
			if not keys.has(str(extra)):
				keys.append(str(extra))
	for key in keys:
		var kstr := str(key)
		if rule is Dictionary:
			var dotted := kstr.find(".") != -1
			if dotted and not bool(rule.get("dotted", false)):
				continue
			var want:Array = rule.get("values", [])
			var ktype := _effective_player_key_type(kstr)
			if ktype != "" and not want.is_empty() and not want.has(ktype):
				continue
		var base := kstr.split(".")[0]
		var shown := str(names.get(kstr, "")) if names.has(kstr) else (str(names.get(base, base)) + " · " + kstr.get_slice(".", 1) if kstr.find(".") != -1 else "")
		items.append({"id": kstr, "shown": shown})
	return [{"shown": "玩家数据", "items": items}]


func value_source_groups(kind:String) -> Array:
	var rule = _maker.types.get("value_sources", {}).get(kind)
	if not rule is Dictionary:
		return []
	if not _value_source_cache.has(kind):
		var found := {}
		var field := str(rule.get("field", ""))
		for card_kind in rule.get("kinds", []):
			for file in _maker.list_files(str(card_kind)):
				_collect_field(_maker.read_json(str(file.path)), field, found)
		if kind == "card_tag" and FileAccess.file_exists(TAG_LIST_CACHE_PATH):
			_collect_field(_maker.read_json(TAG_LIST_CACHE_PATH), "tag", found)
		var items:Array = []
		var ids := found.keys()
		ids.sort()
		for id in ids:
			items.append({"id": str(id), "shown": ""})
		_value_source_cache[kind] = [] if items.is_empty() else [{"shown": "卡库里的", "items": items}]
	return _value_source_cache[kind]


func _is_writable_property(cls_name:String, prop:String) -> bool:
	if cls_name == "" or not ReplayStatePolicy.TYPES.has(cls_name):
		return false
	var runtime_list:Array = ReplayStatePolicy.RUNTIME_FIELDS.get(cls_name, [])
	if runtime_list.has(prop):
		return false
	var allowed:Array = ReplayStatePolicy.TYPES.get(cls_name, [])
	if not allowed.has(prop):
		return false
	var policy:Dictionary = ReplayStatePolicy.FIELD_POLICY.get(cls_name, {})
	if str(policy.get(prop, "")) == "birth_only":
		return false
	return true


func _effective_player_key_type(key:String) -> String:
	if RuleConventions.PLAYER_NULLABLE_NUMBER_KEYS.has(key):
		return "BaseNumber"
	for dyn in RuleConventions.DYNAMIC_PLAYER_KEYS:
		if str(dyn.id) == key:
			return str(dyn.get("value_type", "Dictionary"))
	return str(player_key_types.get(key, ""))


func _convention_choices(rows:Array) -> Array:
	var out:Array = []
	for item in rows:
		out.append({"v": item.id, "shown": str(item.get("shown", item.id))})
	return out


func _zoom_kind_choices() -> Array:
	var labels := {"card": "卡牌", "avatar": "头像", "token": "标记"}
	var out:Array = []
	for z in LoadHelper.ZOOM_KINDS:
		out.append({"v": str(z), "shown": str(labels.get(str(z), str(z)))})
	return out


func _dynamic_servant_classes() -> Array:
	if _servant_classes_cache is Array:
		return _servant_classes_cache
	var out:Array = _maker.types.get("kind_choices", {}).get("servant_class", []).duplicate(true)
	var seen := {}
	for c in out:
		seen[str(c.v)] = true
	var modes = _maker.read_json(SELECTION_MODES_PATH)
	if modes is Dictionary:
		for key in modes:
			if modes[key] is Dictionary:
				for cls_name in modes[key].get("regular_classes", []):
					var s := str(cls_name).strip_edges()
					if s != "" and not seen.has(s):
						seen[s] = true
						out.append({"v": s, "shown": s})
	for file in _maker.list_files("servant"):
		var card = _maker.read_json(str(file.path))
		if card is Dictionary:
			var s := str(card.get("servant_class", "")).strip_edges()
			if s != "" and not seen.has(s):
				seen[s] = true
				out.append({"v": s, "shown": s})
	_servant_classes_cache = out
	return out


func _dynamic_magic_sources() -> Array:
	if _magic_sources_cache is Array:
		return _magic_sources_cache
	var out:Array = _convention_choices(RuleConventions.KNOWN_MAGIC_SOURCES)
	var seen := {}
	for c in out:
		seen[str(c.v)] = true
	if MapData != null and MapData.areas is Array:
		for area in MapData.areas:
			if area is BaseMapArea and str(area._magic_source) != "" and not seen.has(str(area._magic_source)):
				seen[str(area._magic_source)] = true
				out.append({"v": str(area._magic_source), "shown": str(area._area_name) + " (" + str(area._magic_source) + ")"})
	_magic_sources_cache = out
	return out


func _log_type_choices() -> Array:
	var out:Array = []
	for c in _maker.types.get("kind_choices", {}).get("log_filter", []):
		if c.get("v") is Dictionary and str(c.v.get("type", "")) != "":
			out.append({"v": str(c.v.type), "shown": str(c.get("shown", c.v.type))})
	return out


func _initial_zone_choices() -> Array:
	var out:Array = [
		{"v": "out_of_game.attacks", "shown": "游戏外 · 攻击牌"},
		{"v": "out_of_game.skills", "shown": "游戏外 · 技能牌"},
		{"v": "out_of_game.others", "shown": "游戏外 · 其他"},
	]
	var seen := {"out_of_game.attacks": true, "out_of_game.skills": true, "out_of_game.others": true}
	for grp in player_key_groups("player_zone_path"):
		for item in grp.get("items", []):
			if not seen.has(str(item.id)):
				seen[str(item.id)] = true
				out.append({"v": str(item.id), "shown": str(item.shown) if str(item.shown) != "" else str(item.id)})
	return out


func _operation_name_choices() -> Array:
	var out:Array = []
	for op in _maker.ops.operations:
		if bool(op.get("hidden", false)) or bool(op.get("power_only", false)) or not bool(op.get("registered", false)):
			continue
		out.append({"v": str(op.func_name), "shown": str(op.shown)})
	return out


func _cross_library_field_names(field_key:String) -> Array:
	var rules:Dictionary = _maker.types.get("name_rules", {})
	var shown_keys:Dictionary = rules.get("shown", {})
	var fields := {field_key: field_key}
	var found := {}
	for kind in _maker.file_kinds():
		for file in _maker.list_files(str(kind.id)):
			_collect_names(_maker.read_json(str(file.path)), fields, shown_keys, found)
	return found.get(field_key, [])


func _collect_used(value, param_names:Dictionary) -> void:
	if value is Dictionary:
		if value.get("func_name") is String and value.get("parameters") is Array:
			var fn := str(value.func_name)
			if not param_names.has(fn):
				var list:Array = []
				for p in _maker.ops.operation_of(fn).get("params", []):
					list.append(str(p.name))
				param_names[fn] = list
			var names:Array = param_names[fn]
			var params:Array = value.parameters
			for i in mini(params.size(), names.size()):
				if params[i] != null and not _has_ref(params[i]):
					_add_used(fn + ":" + str(names[i]), _whole_num(params[i]))
		for key in value:
			_collect_used(value[key], param_names)
	elif value is Array:
		for item in value:
			_collect_used(item, param_names)


func _has_ref(value) -> bool:
	if value is Dictionary:
		for key in ["self_var", "number_index", "option_quantity_index", "func_name", "effect_name"]:
			if value.has(key):
				return true
		for key in value:
			if _has_ref(value[key]):
				return true
	elif value is Array:
		for item in value:
			if _has_ref(item):
				return true
	return false


func _add_used(where:String, value) -> void:
	var table:Dictionary = _used_values.get(where, {})
	var key := JSON.stringify(value)
	if not table.has(key):
		table[key] = {"id": value if value is String else key, "value": value, "count": 0}
	table[key].count += 1
	_used_values[where] = table


func _collect_names(value, fields:Dictionary, shown_keys:Dictionary, found:Dictionary) -> void:
	if value is Dictionary:
		for field in fields:
			if value.get(field) is String and str(value[field]) != "":
				var list:Array = found.get(field, [])
				var id := str(value[field])
				if not list.any(func(x): return x.id == id):
					list.append({"id": id, "shown": str(value.get(shown_keys.get(field, ""), ""))})
				found[field] = list
		for key in value:
			_collect_names(value[key], fields, shown_keys, found)
	elif value is Array:
		for item in value:
			_collect_names(item, fields, shown_keys, found)


func _collect_field(value, field:String, found:Dictionary) -> void:
	if value is Dictionary:
		if value.get(field) is String and str(value[field]) != "":
			found[str(value[field])] = true
		if field == "tag" and value.get("tags") is Array:
			for t in value.tags:
				if t is String and str(t) != "":
					found[str(t)] = true
		for key in value:
			_collect_field(value[key], field, found)
	elif value is Array:
		for item in value:
			_collect_field(item, field, found)


func _load_time_points() -> void:
	time_points.clear()
	var script := load("res://scripts/system/time_points.gd")
	var constants:Dictionary = script.get_script_constant_map()
	var shown:Dictionary = constants.get("shown_time_points", {})
	for key in constants:
		var value = constants[key]
		if key.ends_with("_PREFIX") or not value is String:
			continue
		if str(value) == "" or str(value).find(" ") != -1 or not str(value).is_valid_identifier():
			continue
		time_points.append({"id": str(value), "shown": str(shown.get(value, value))})
	time_points.sort_custom(func(a, b): return a.shown < b.shown)


func _load_attributes() -> void:
	attributes.clear()
	for attr in Attributes.get_all_attributes():
		attributes.append({"id": str(attr), "shown": Attributes.get_shown_attribute(str(attr))})


func _load_player_keys() -> void:
	player_keys.clear()
	player_key_types.clear()
	var data := GameData.new_player_data()
	for key in data:
		player_keys.append(str(key))
		player_key_types[str(key)] = _value_type(data[key])
		if data[key] is Dictionary:
			for child in data[key]:
				var path := str(key) + "." + str(child)
				player_keys.append(path)
				player_key_types[path] = _value_type(data[key][child])
	player_keys.sort()


func _value_type(value) -> String:
	if value is Object and value.get_script() != null and str(value.get_script().get_global_name()) != "":
		return str(value.get_script().get_global_name())
	return type_string(typeof(value))


func _whole_num(value):
	if value is float and value == floor(value) and is_finite(value):
		return int(value)
	return value
