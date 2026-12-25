class_name JsonMakerCardValidator
extends RefCounted

const RuleLoopAnalysis = preload("res://scripts/net/validation/rule_loop_analysis.gd")

## 卡牌结构与联机大厅校验主控（D6）：
## 负责字段/列表/身份重名/图片存在性与一键「联机大厅预检」（RoomDataValidator + RuleLoopAnalysis + requires），
## 效果与积木脚本部分委托给 JsonMakerEffectValidator。

var _maker_ref:WeakRef
var _maker:
	get: return _maker_ref.get_ref()
var _effect_validator:JsonMakerEffectValidator
var _errors:Array = []
var _warnings:Array = []
var _identity_index = null
var _current_kind := ""
var _current_source_path := ""


func _init(maker) -> void:
	_maker_ref = weakref(maker)
	_effect_validator = JsonMakerEffectValidator.new(maker, self)


func invalidate_identity_index() -> void:
	_identity_index = null


func add_error(msg:String) -> void:
	_errors.append(msg)


func add_warning(msg:String) -> void:
	_warnings.append(msg)


func has_error_containing(substr:String) -> bool:
	return _errors.any(func(e): return str(e).contains(substr))


func validate(data, kind_id:String, source_path:String = "") -> Array:
	return validate_detailed(data, kind_id, source_path).errors


func warnings_of(data, kind_id:String, source_path:String = "") -> Array:
	return validate_detailed(data, kind_id, source_path).warnings


func validate_detailed(data, kind_id:String, source_path:String = "") -> Dictionary:
	var result := validate_structure(data, kind_id, source_path)
	if data is Dictionary and not _maker.kind_spec(kind_id).is_empty():
		_check_images_existence(data, kind_id, source_path)
		result.warnings = _warnings.duplicate()
		result.errors = _errors.duplicate()
	return result


## 不访问草稿指定的图片，资源根验证由调用方单独执行。
func validate_structure(data, kind_id:String, source_path:String = "") -> Dictionary:
	_errors = []
	_warnings = []
	_current_kind = kind_id
	_current_source_path = source_path
	var spec:Dictionary = _maker.kind_spec(kind_id)
	if spec.is_empty():
		_errors.append("未知的卡牌种类：" + kind_id)
		return {"errors": _errors, "warnings": _warnings}
	if not data is Dictionary:
		_errors.append("这一份应该是对象")
		return {"errors": _errors, "warnings": _warnings}
	check_object(data, spec, "", kind_id)
	return {"errors": _errors.duplicate(), "warnings": _warnings.duplicate()}


## 一键「联机大厅预检」：对内存态卡牌直接运行 RoomDataValidator + RuleLoopAnalysis + 路径与依赖检查。
func lobby_precheck(data, kind_id:String, source_path:String = "") -> Dictionary:
	var errs:Array = []
	var warns:Array = []
	var local := validate_detailed(data, kind_id, source_path)
	errs.append_array(local.errors)
	warns.append_array(local.warnings)
	errs.append_array(identity_issues(data, source_path))
	var label := source_path.get_file() if source_path != "" else kind_id + ".json"
	check_rules(data, label, errs, warns)
	var target_path:String = source_path if source_path != "" else str(_maker.suggest_path(kind_id, data))
	if target_path != "":
		var rel:String = target_path.trim_prefix(LoadHelper.get_base_dir()).trim_prefix("/")
		if rel.begins_with("data/"):
			rel = rel.trim_prefix("data/")
		var port_err := _check_portable_path(rel)
		if port_err != "":
			errs.append("跨平台路径检查：" + port_err)
	if data is Dictionary and data.get("requires") is Array:
		_check_requires_live(data.requires, errs)
	return {"ok": errs.is_empty(), "errors": errs, "warnings": warns}


func check_rules(data, label:String, errs:Array, warns:Array) -> void:
	var v := RoomDataValidator.new()
	v.check_value(data, label, 0, false)
	for e in v.errors:
		if not errs.has(str(e)):
			errs.append(str(e))
	var loops:Dictionary = RuleLoopAnalysis.new().inspect([{"path": label, "provider": "local", "data": data}])
	for e in loops.get("errors", []):
		var es := str(e.get("message", e)) if e is Dictionary else str(e)
		if not errs.has(es):
			errs.append(es)
	for w in loops.get("warnings", []):
		var ws := str(w.get("message", w.get("kind", w))) if w is Dictionary else str(w)
		if not warns.has(ws):
			warns.append("循环分析：" + ws)


## 按对象种类隔离查重，且允许同卡多份同名 skill / thing（解除赫拉克勒斯与间桐樱误杀）。
func identity_conflicts(key:String, value:String, source_path:String, object_path:Array) -> Array:
	if value.strip_edges() == "":
		return []
	var id_fields:Dictionary = _maker.types.get("name_rules", {}).get("identity_fields", {})
	if not id_fields.has(key):
		return []
	if _identity_index == null:
		_identity_index = {}
		for kind in _maker.file_kinds():
			for file in _maker.list_files(str(kind.id)):
				_index_identities(_maker.read_json(str(file.path)), id_fields, str(file.path), [])
	var out:Array = []
	for hit in _identity_index.get(key + ":" + value, []):
		if hit.file == source_path and (hit.path == object_path or key in ["skill_name", "thing_name"]):
			continue
		out.append(hit.file)
	return out


func identity_issues(data, source_path:String = "") -> Array:
	var out:Array = []
	_collect_identity_issues(data, source_path, [], {}, out)
	return out


func check_object(data:Dictionary, spec:Dictionary, where:String, obj_kind:String = "") -> void:
	var parent_kind := _current_kind
	if _maker.types.kinds.has(obj_kind):
		_current_kind = obj_kind
	var known:Dictionary = _maker.schema.known_keys_of(spec)
	for k in data:
		if not known.has(str(k)):
			_warnings.append(_pfx(where) + "存在未在规则表声明的键「" + str(k) + "」")
	for field in spec.get("fields", []):
		var key := str(field.key)
		var label := _pfx(where) + str(field.get("shown", key))
		if not data.has(key):
			if bool(field.get("required", false)):
				_errors.append(label + " 没填")
			continue
		_check_value(data[key], field, label, spec, obj_kind)
		_check_name(data[key], key, label)
	if obj_kind == "situation" and bool(data.get("is_climax", false)):
		var cr = data.get("climax_round", 0)
		if not (cr is int or cr is float) or int(cr) < 1:
			_errors.append(_pfx(where) + "高潮局势的高潮回合必须为 ≥ 1 的整数")
	for item in spec.get("lists", []):
		var key := str(item.key)
		var label := _pfx(where) + str(item.get("shown", key))
		if not data.has(key):
			if bool(item.get("required", false)):
				_errors.append(label + " 没填")
			continue
		_check_list(data[key], item, label)
	for group in spec.get("groups", []):
		var key := str(group.key)
		var label := _pfx(where) + str(group.get("shown", key))
		if not data.has(key):
			if bool(group.get("required", false)):
				_errors.append(label + " 没填")
			continue
		if not data[key] is Dictionary:
			_errors.append(label + " 应为对象")
			continue
		var gknown := {}
		for gl in group.get("lists", []):
			gknown[str(gl.key)] = true
		for gk in data[key]:
			if not gknown.has(str(gk)):
				_warnings.append(label + " 中存在未声明分组键「" + str(gk) + "」")
		for sub in group.get("lists", []):
			var skey := str(sub.key)
			if data[key].has(skey):
				_check_list(data[key][skey], sub, label + " / " + str(sub.get("shown", skey)))
	if spec.has("blocks"):
		_effect_validator.check_effect_shape(data, spec, where, obj_kind, _current_kind)
	_current_kind = parent_kind


func _collect_identity_issues(value, source_path:String, at:Array, seen:Dictionary, out:Array) -> void:
	if value is Dictionary:
		var id_fields:Dictionary = _maker.types.get("name_rules", {}).get("identity_fields", {})
		for key in id_fields:
			if not value.has(key) or not value[key] is String:
				continue
			var name := str(value[key]).strip_edges()
			if name == "":
				continue
			var label:String = str(id_fields[key])
			var bucket:String = str(key) + ":" + name
			if seen.has(bucket) and not (key in ["skill_name", "thing_name"]):
				out.append(label + "「" + name + "」在这张卡里重复了")
			seen[bucket] = true
			for file in identity_conflicts(key, name, source_path, at):
				if file != source_path:
					out.append(label + "「" + name + "」已被 " + file.get_file() + " 使用")
		for k in value:
			_collect_identity_issues(value[k], source_path, at + [str(k)], seen, out)
	elif value is Array:
		for i in value.size():
			_collect_identity_issues(value[i], source_path, at + [i], seen, out)


func _index_identities(value, keys:Dictionary, file:String, at:Array) -> void:
	if value is Dictionary:
		for key in keys:
			if value.get(key) is String and str(value[key]).strip_edges() != "":
				var bucket:String = str(key) + ":" + str(value[key]).strip_edges()
				var list:Array = _identity_index.get(bucket, [])
				list.append({"file": file, "path": at})
				_identity_index[bucket] = list
		for k in value:
			_index_identities(value[k], keys, file, at + [str(k)])
	elif value is Array:
		for i in value.size():
			_index_identities(value[i], keys, file, at + [i])


func _check_list(value, item_def:Dictionary, label:String) -> void:
	var item_id := str(item_def.get("item", ""))
	var inline_id := str(item_def.get("inline_item", ""))
	if str(item_def.get("key", "")) == "COMMAND_SPELLS" and value is String:
		if str(value).strip_edges() == "":
			_errors.append(label + " 不能为空")
		return
	if not value is Array:
		_errors.append(label + " 应为列表")
		return
	if item_id == "effect":
		_check_unique_effect_names(value, label)
	var item_spec:Dictionary = _maker.item_spec(item_id)
	var inline_spec:Dictionary = _maker.item_spec(inline_id) if inline_id != "" else {}
	for i in value.size():
		var el = value[i]
		if item_id == "text" or (item_id == "deck_ref" and el is String):
			if not el is String or str(el).strip_edges() == "":
				_errors.append(label + " 第 " + str(i + 1) + " 项为空")
			continue
		if item_id == "deck_ref" and el is Dictionary and not inline_spec.is_empty():
			check_object(el, inline_spec, label + " 第 " + str(i + 1) + " 项", inline_id)
			continue
		if item_spec.is_empty():
			continue
		if not el is Dictionary:
			_errors.append(label + " 第 " + str(i + 1) + " 项应为对象")
			continue
		check_object(el, item_spec, label + " 第 " + str(i + 1) + " 项", item_id)


func _check_name(value, key:String, label:String) -> void:
	var rules:Dictionary = _maker.types.get("name_rules", {})
	if not rules.get("fields", {}).has(key) or not value is String:
		return
	var text := str(value).strip_edges()
	if text == "":
		return
	var rx := RegEx.create_from_string(str(rules.get("pattern", "")))
	if rx != null and rx.search(text) == null:
		_errors.append(label + "「" + text + "」不符合规范：" + str(rules.get("hint", "")))


func _check_unique_effect_names(list:Array, label:String) -> void:
	var seen := {}
	for i in list.size():
		if not list[i] is Dictionary:
			continue
		var name := str(list[i].get("effect_name", "")).strip_edges()
		if name == "":
			continue
		if seen.has(name):
			_errors.append(label + " 里的「" + name + "」与第 " + str(seen[name]) + " 条重名")
		else:
			seen[name] = i + 1


func _check_value(value, field:Dictionary, label:String, owner_spec:Dictionary, obj_kind:String) -> void:
	var control := str(field.get("control", "text"))
	match control:
		"text", "image":
			if not value is String or (bool(field.get("required", false)) and str(value).strip_edges() == ""):
				_errors.append(label + " 没填")
		"bool":
			if not value is bool:
				_errors.append(label + " 应为是/否")
		"int":
			if not (value is int or (value is float and value == floor(value))):
				_errors.append(label + " 应为整数")
			elif field.has("min") and int(value) < int(field.min):
				_errors.append(label + " 不能小于 " + str(int(field.min)))
		"number":
			_check_base_number_dict(value, label)
		"choice":
			_check_choice(value, field, label)
		"zoom_kind":
			if not value is String:
				_errors.append(label + " 应为文字")
			elif str(value) != "" and not LoadHelper.ZOOM_KINDS.has(str(value)):
				_errors.append(label + " 只能是 card / avatar / token")
		"attributes", "lines", "keywords", "requires":
			if not value is Array:
				_errors.append(label + " 应为列表")
		"time_points":
			if not value is Array:
				_errors.append(label + " 应为列表")
			else:
				for tp in value:
					if not tp is String or str(tp).strip_edges() == "":
						_errors.append(label + " 存在空时机")
					elif _maker.catalog.time_point_known(str(tp)) == "":
						_warnings.append(label + " 使用了未登记在 time_points.gd 的自定义时机「" + str(tp) + "」")
		"cost":
			_check_effect_cost(value, label)
		"dict":
			if not value is Dictionary:
				_errors.append(label + " 应为字典")
		"faces":
			if not value is Array:
				_errors.append(label + " 应为列表")
			else:
				for i in value.size():
					if value[i] is Dictionary:
						check_object(value[i], owner_spec, label + " 第 " + str(i + 1) + " 面", obj_kind)
					else:
						_errors.append(label + " 第 " + str(i + 1) + " 面应为对象")
		"select_cards":
			_check_select_cards(value, label)
		"select_players":
			_check_select_players(value, label)
		"select_location":
			if not value is Dictionary:
				_errors.append(label + " 应为对象")
			elif value.has("target_slot") and not RuleConventions.location_target_slot_ids().has(str(value.target_slot)):
				_errors.append(label + " 的席位槽位「" + str(value.target_slot) + "」无效")
		"range":
			_check_range(value, label)


func _check_base_number_dict(value, label:String) -> void:
	if not value is Dictionary or not (value.has("number") and value.has("can_change") and value.has("is_pure_number")):
		_errors.append(label + " 格式不对（需含 number / can_change / is_pure_number）")
		return
	if not (value.number is int or value.number is float):
		_errors.append(label + " 的 number 应为数字")
	if not value.can_change is bool or not value.is_pure_number is bool:
		_errors.append(label + " 的 can_change 与 is_pure_number 应为布尔值")
	if value.has("is_float") and not value.is_float is bool:
		_errors.append(label + " 的 is_float 应为布尔值")


func _check_choice(value, field:Dictionary, label:String) -> void:
	if not value is String:
		_errors.append(label + " 应为文字")
		return
	if str(value) == "":
		if bool(field.get("required", false)):
			_errors.append(label + " 没填")
		return
	if bool(field.get("allow_custom", false)):
		return
	var allowed:Array = []
	if field.has("choices"):
		allowed = field.choices
	elif str(field.get("choice_kind", "")) != "":
		for c in _maker.kind_choices(str(field.choice_kind)):
			allowed.append(str(c.v))
	if not allowed.is_empty() and not allowed.has(str(value)):
		_errors.append(label + "「" + str(value) + "」不在合法枚举内")


func _check_effect_cost(value, label:String) -> void:
	if not value is Dictionary:
		_errors.append(label + " 应为魔力数字或花费字典")
		return
	if value.has("number") and value.has("can_change") and value.has("is_pure_number"):
		_check_base_number_dict(value, label)
		return
	var ctype := str(value.get("type", ""))
	var valid_types:Array = []
	for ct in _maker.types.get("cost_types", []):
		valid_types.append(str(ct.get("type", ct.get("id", ""))))
	if not valid_types.has(ctype):
		_errors.append(label + " 的花费类型「" + ctype + "」不在支持白名单内")
	var amt = value.get("amount", 0)
	if not (amt is int or (amt is float and amt == floor(amt))) or int(amt) <= 0:
		_errors.append(label + " 的花费数量必须为正整数")


func _check_select_cards(value, label:String) -> void:
	if not value is Dictionary:
		_errors.append(label + " 应为对象")
		return
	var mn = value.get("min", 0)
	var mx = value.get("max", 1)
	if (mn is int or mn is float) and int(mn) < 0:
		_errors.append(label + " 的最少张数不能为负数")
	if (mn is int or mn is float) and (mx is int or mx is float) and int(mx) >= 0 and int(mn) > int(mx):
		_errors.append(label + " 的最少张数大于最多张数")
	for ck in ["candidates", "mandatory_candidates"]:
		if value.has(ck):
			if value[ck] is Array:
				for i in value[ck].size():
					_effect_validator.check_block(value[ck][i], label + " / " + ck + " 第 " + str(i + 1) + " 步", false)
			elif value[ck] is Dictionary:
				_effect_validator.check_block(value[ck], label + " / " + ck, false)


func _check_select_players(value, label:String) -> void:
	if not value is Dictionary:
		_errors.append(label + " 应为对象")
		return
	var mn = value.get("min", 0)
	var mx = value.get("max", 1)
	if (mn is int or mn is float) and int(mn) < 0:
		_errors.append(label + " 的最少人数不能为负数")
	if (mn is int or mn is float) and (mx is int or mx is float) and int(mx) >= 0 and int(mn) > int(mx):
		_errors.append(label + " 的最少人数大于最多人数")
	if value.has("candidates"):
		var cand = value.candidates
		if cand is Array:
			for i in cand.size():
				_effect_validator.check_block(cand[i], label + " / candidates 第 " + str(i + 1) + " 步", false)
		elif cand is Dictionary:
			_effect_validator.check_block(cand, label + " / candidates", false)


func _check_range(value, label:String) -> void:
	if not value is Array or value.size() != 2 or not (value[0] is int or value[0] is float) or not (value[1] is int or value[1] is float):
		_errors.append(label + " 应为 [最小, 最大]")
	elif int(value[0]) < 0 or int(value[1]) < 0 or int(value[0]) > int(value[1]):
		_errors.append(label + " 不能为负数且最小不能大于最大")


func _check_images_existence(data:Dictionary, kind_id:String, source_path:String) -> void:
	var folder := source_path.get_base_dir() if source_path != "" else ""
	for hit in _maker.exporter.images_of(data, kind_id):
		var raw := str(hit.obj[hit.field.key])
		var bare := raw.get_file() == raw
		if bare:
			if folder != "" and not FileAccess.file_exists(folder.path_join(raw)):
				_warnings.append("旧图片文件在磁盘缺失（不阻断保存）：" + raw)
		elif not FileAccess.file_exists(raw):
			_errors.append("新选图片文件不存在：" + raw)


func _check_portable_path(rel:String) -> String:
	var reserved := ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
	for seg in rel.split("/", false):
		if seg.ends_with(" ") or seg.ends_with("."):
			return "路径段不能以空格或点结尾：" + seg
		if reserved.has(seg.get_basename().to_upper()):
			return "路径段使用了 Windows 保留名：" + seg
	return ""


func _check_requires_live(reqs:Array, errs:Array) -> void:
	var cat := MatchDataCatalog.new()
	var scanned:Array = cat.scan(LoadHelper.get_base_dir().path_join("data"), "local")
	var entries:Dictionary = {}
	for item in scanned:
		if item is Dictionary and item.has("key"):
			entries[str(item.key)] = true
	for i in reqs.size():
		var item = reqs[i]
		if not item is Dictionary:
			errs.append("requires 第 " + str(i + 1) + " 项应为对象")
			continue
		var c := str(item.get("category", "")).strip_edges()
		var n := str(item.get("name", "")).strip_edges()
		var q := str(item.get("query", "")).strip_edges()
		if c == "" or (n == "" and q == ""):
			errs.append("requires 第 " + str(i + 1) + " 项需填写 category 及 name 或 query")
			continue
		if n != "" and not entries.has(c + "/" + n):
			errs.append("requires 依赖未在当前 data 目录找到：" + c + "/" + n)


func _pfx(where:String) -> String:
	return where + "：" if where != "" else ""
