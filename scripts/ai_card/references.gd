extends RefCounted

## 仅接收本地读取的卡库与资源授权。候选包含原文和绝对路径等本地数据，不能作为协议响应。
const Maker = preload("res://json_maker/json_maker.gd")
const Index = preload("res://scripts/ai_card/reference_index.gd")
const Resources = preload("res://scripts/ai_card/resource_check.gd")
const UNVERIFIED_IMAGES := ["unsafe_image_dir", "dynamic_card"]
var _maker: Maker
var _lookup_slots := {}

func _init(maker: Maker = null) -> void:
	_maker = maker if maker != null else Maker.new()
	for op in _maker.operations:
		if op.func_name in ["create_buff", "create_card", "get_effect_number", "queue_optional_effect_for_players"]: continue
		for i in op.params.size():
			if _maker.param_kind(op.func_name, op.params[i].name) == "internal_name":
				_lookup_slots.get_or_add(op.func_name, []).append(i)

func validate(preview: Dictionary, context: Dictionary, publish := false) -> Dictionary:
	var result := {"ok":false, "diagnostics":[], "candidates":[], "assets":[]}
	var kind := str(preview.get("kind", ""))
	if not preview.get("ok", false) or not preview.get("card") is Dictionary or not context.get("cards") is Array or not _maker.file_kinds().any(func(item): return item.id == kind) or not preview.get("text") is String or not preview.get("resources") is Array or preview.get("mode") not in ["create", "modify", "save_as"]:
		_issue(result, "invalid_preview", [], "完整宿主与可信卡库", kind, "重新读取并预览")
		return result
	var modify: bool = preview.get("mode") == "modify"
	var base: Dictionary = preview.base if preview.get("base") is Dictionary else {}
	var id := str(base.get("id", "") if modify else context.get("id", "@candidate"))
	result.candidate_id = id
	var key: String = _maker.kind_spec(kind).identity
	var name = preview.card.get(key)
	if not name is String or name.strip_edges() == "":
		_issue(result, "missing_identity", [key], "非空内部名", name, "填写内部名")
		return result
	var text: String = preview.text
	var row := {"ok":true,"id":id,"name":name,"kind":kind,"card":preview.card,"version":text.sha256_text(),"text":text}
	var original := {}
	for other in context.cards:
		if other.id == id:
			if not modify or other.kind != kind or other.version != base.get("version") or not original.is_empty():
				_issue(result, "stale_base", [], "唯一且版本一致的原卡", id, "刷新卡库并重新比较")
				return result
			original = other
			result.candidates.append(row)
		else:
			result.candidates.append(other)
			if other.kind == kind and other.card.get(key) == name:
				_issue(result, "duplicate_identity", [key], "同类唯一内部名", name, "修改内部名并更新引用")
	if modify and original.is_empty():
		_issue(result, "stale_base", [], "原卡仍存在", id, "刷新卡库并重新比较")
		return result
	if not modify: result.candidates.append(row)
	var current := Index.new(_maker, result.candidates)
	var before := Index.new(_maker, context.cards)
	var past_target := _scan(original, before, true) if modify else {}
	var now_target := _scan(row, current, true)
	var removed := {}
	for old_name in past_target.get("definitions", {}):
		if not now_target.definitions.has(old_name): removed[old_name] = true
	for item in result.candidates:
		var target: bool = item.id == id
		var past := past_target if target else _scan(item, before, false)
		var now := now_target if target else _scan(item, current, false)
		for at in now.lookups:
			if removed.has(now.lookups[at]):
				_issue(result, "renamed_reference", at if target else ["cards", item.id] + at, "仍存在的名称", now.lookups[at], "核对改名或删除对动态查找的影响", "warning")
		if target:
			if not now.diagnostics.any(func(d): return d.code in UNVERIFIED_IMAGES):
				result["resources_checked"] = true
				Resources.check(result, context, preview.resources, now.images, past.get("images", {}), publish)
		for diagnostic in now.diagnostics:
			if diagnostic in past.get("diagnostics", []):
				if not target: continue
				if diagnostic.code not in UNVERIFIED_IMAGES: diagnostic.severity = "warning"
			if not target: diagnostic.path = ["cards", item.id] + diagnostic.path
			result.diagnostics.append(diagnostic)
		for path in now.bindings:
			var prior = past.get("bindings", {}).get(path)
			var hit: Array = now.bindings[path]
			if prior != null and prior[0] == hit[0] and prior[1] != hit[1]:
				_issue(result, "changed_binding", path if target else ["cards", item.id] + path, prior[1], hit[1], "核对原引用指向的定义")
	result.ok = not result.diagnostics.any(func(d): return d.severity == "error")
	return result.duplicate(true)

func _issue(result: Dictionary, code: String, path: Array, expected, actual, suggestion: String, severity := "error") -> void:
	result.diagnostics.append({"stage":"references", "code":code, "path":path, "expected":expected,
		"actual":actual, "suggestion":suggestion, "severity":severity})

func _scan(row: Dictionary, index: Index, target: bool) -> Dictionary:
	var scan := {"diagnostics":[],"bindings":{},"images":{},"index":index,"target":target,"definitions":{},"lookups":{}}
	var requires = row.card.get("requires", [])
	if not requires is Array:
		_issue(scan, "invalid_dependency", ["requires"], "依赖数组", requires, "提供依赖列表")
	else:
		for i in requires.size():
			if not index.dependency_ok(requires[i]):
				_issue(scan, "invalid_dependency", ["requires", i], "唯一匹配", requires[i], "核对类别、名称或查询条件")
	_object(scan, row.card, _maker.kind_spec(row.kind), [])
	return scan

func _object(scan: Dictionary, obj: Dictionary, spec: Dictionary, path: Array, face := false) -> void:
	var identity = obj.get(spec.get("identity", ""))
	if scan.target and identity is String: scan.definitions[identity] = true
	if obj.get("related_effect_names") is Array:
		for i in obj.related_effect_names.size(): scan.lookups[path + ["related_effect_names", i]] = obj.related_effect_names[i]
	for field in spec.get("fields", []):
		if field.get("control") == "image" and scan.target:
			if obj.has(field.key) or (not face and field.get("required", false)):
				scan.images[path + [field.key]] = {"value":obj.get(field.key, ""),"required":field.get("required", false)}
	if obj.get("faces") is Array:
		for i in obj.faces.size():
			if obj.faces[i] is Dictionary: _object(scan, obj.faces[i], spec, path + ["faces", i], true)
	for group in spec.get("groups", []):
		if obj.get(group.key) is Dictionary: _object(scan, obj[group.key], group, path + [group.key])
	for slot in spec.get("lists", []):
		var items = obj.get(slot.key)
		if not items is Array: continue
		var kind: String = slot.get("inline_item", slot.item)
		var child := _maker.item_spec(kind)
		var seen := {}
		for i in items.size():
			var at := path + [slot.key, i]
			var item = items[i]
			# 御主列表标为 attack，从者标为 deck_ref，加载器对两者都解析字符串。
			if kind == "attack" and not item is Dictionary:
				var hit: String = scan.index.resolve_attack(item)
				if hit == "": _issue(scan, "missing_attack", at, "可解析的攻击牌", item, "核对属性:威力或 special:内部名")
				else: scan.bindings[at] = [item, hit]
				continue
			if not item is Dictionary: continue
			var key: String = "effect_name" if kind == "effect" else child.get("identity", "")
			if scan.target and key in _maker.types.name_rules.unique_in_list and item.get(key) is String:
				if seen.has(item[key]): _issue(scan, "duplicate_identity", at + [key], "同一列表中唯一", item[key], "更换内部名并更新引用")
				seen[item[key]] = true
			if kind == "effect":
				if scan.target and item.get(key) is String: scan.definitions[item[key]] = true
				_operations(scan, item, at, obj)
			elif not child.is_empty(): _object(scan, item, child, at)
			if scan.target and kind == "thing" and item.get("relate_buff", "") != "":
				var buffs = obj.specials.get("BUFFS") if obj.get("specials") is Dictionary else null
				if not buffs is Array or not buffs.any(func(buff): return buff is Dictionary and buff.get("buff_name") == item.relate_buff):
					_issue(scan, "missing_buff", at + ["relate_buff"], "宿主状态名", item.relate_buff, "更新附带物绑定")

func _operations(scan: Dictionary, value, path: Array, owner: Dictionary, delayed := false) -> void:
	if value is Array:
		for i in value.size(): _operations(scan, value[i], path + [i], owner)
		return
	if not value is Dictionary: return
	var params = value.get("parameters")
	if params is Array:
		var at := path if delayed else path + ["parameters"]
		for i in _lookup_slots.get(value.get("func_name"), []):
			if i < params.size() and params[i] is String: scan.lookups[at + [i]] = params[i]
		match value.get("func_name"):
			"create_func":
				if params.size() >= 2 and params[0] is String and params[1] is Array:
					_operations(scan, {"func_name":params[0],"parameters":params[1]}, at + [1], owner, true)
					return
			"create_buff":
				if scan.target and params.size() >= 2:
					scan.images[at + [1]] = {"value":params[1],"required":false}
			"get_effect_number":
				_number(scan, params, at, owner)
			"create_card":
				if not _fixed_card(params):
					_issue(scan, "dynamic_reference", at, "固定卡名和类型", params, "在对局中验证动态卡名", "warning")
				else:
					var hit: String = scan.index.resolve_card(params[0], params[1] if params.size() > 1 else "", _maker.types.card_sources)
					if hit == "": _issue(scan, "missing_card", at, "卡库定义", params, "核对卡名和卡种")
					else: scan.bindings[at] = [params.slice(0, 2), hit]
			"build_card":
				if params.size() > 3 and params[3] != "":
					_issue(scan, "unsafe_image_dir", at + [3], "宿主图片目录", params[3], "省略 image_dir")
				if params.size() >= 2 and params[0] is Dictionary and params[1] is String:
					var kind := _maker.schema.custom_card_kind(params[1])
					if kind != "":
						_object(scan, params[0], _maker.kind_spec(kind), at + [0])
						for i in range(1, params.size()): _operations(scan, params[i], at + [i], owner)
						return
				_issue(scan, "dynamic_card", at, "可核对图片的构造数据", params, "提供完整卡种和卡面")
	if delayed: _operations(scan, params, path, owner)
	else:
		for key in value: _operations(scan, value[key], path + [key], owner)

func _fixed_card(args: Array) -> bool:
	return not args.is_empty() and args[0] is String and (args.size() == 1 or args[1] is String)

func _source(scan: Dictionary, selector, owner: Dictionary) -> Dictionary:
	if selector == null: return owner
	if not selector is Dictionary: return {}
	var args = selector.get("parameters", [])
	if not args is Array: return {}
	if selector.get("func_name") == "get_eff_source_card" and args.is_empty(): return owner
	if selector.get("func_name") == "create_card" and _fixed_card(args):
		var id: String = scan.index.resolve_card(args[0], args[1] if args.size() > 1 else "", _maker.types.card_sources)
		return scan.index.cards_by_id.get(id, {})
	if selector.get("func_name") == "build_card" and not args.is_empty() and args[0] is Dictionary: return args[0]
	return {}

func _number(scan: Dictionary, params: Array, path: Array, owner: Dictionary) -> void:
	var index = params[1] if params.size() > 1 else 0
	var source := _source(scan, params[2] if params.size() > 2 else null, owner)
	if params.is_empty() or not params[0] is String or not (index is float or index is int) or source.is_empty():
		if not params.is_empty(): scan.lookups[path + [0]] = params[0]
		_issue(scan, "dynamic_reference", path, "当前对象的固定效果和下标", params, "对局中验证目标及效果数字", "warning")
		return
	for effect in source.effects if source.get("effects") is Array else []:
		if not effect is Dictionary or effect.get("effect_name") != params[0]: continue
		var numbers = effect.get("effect_numbers")
		if numbers is Array and index == floor(index) and index >= 0 and index < numbers.size(): return
	_issue(scan, "invalid_effect_number", path, "现有效果数字", params, "核对同一对象上的效果名与从零开始的下标")
