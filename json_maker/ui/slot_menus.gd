class_name JsonMakerSlotMenus
extends RefCounted

## 空位候选分组、多选芯片与拾取值写入：
## - 完整对接 4.4 节全部动态枚举（object_writable_property / builtin_effect_name / tag_type / servant_class / func_name / magic_source 等）；
## - _var_groups 接入 field_stacks（B-15），支持引用挑牌/挑人候选栈中前面步骤的变量；
## - _area_groups 合并 MapData.areas 与当前御主 specials.MAP_AREAS（D9）；
## - 支持复用本效果已有 effect_numbers（共享引用，B-16）与一键切换列表/空字典。

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func all_field_groups() -> Array:
	var out:Array = []
	for kind in ui.maker.types.get("kind_choices", {}):
		for g in ui.maker.kind_choice_groups(str(kind)):
			out.append({"shown": "可选值 · " + str(kind), "items": g.items})
	out.append_array(ui.maker.player_key_groups())
	out.append_array(ui.maker.object_property_groups())
	for kind in ui.maker.types.get("property_sources", {}):
		out.append_array(ui.maker.property_source_groups(str(kind)))
	for kind in ui.maker.types.get("value_sources", {}):
		for g in ui.maker.value_source_groups(str(kind)):
			out.append({"shown": str(g.shown) + " · " + str(kind), "items": g.items})
	out.append_array(ui.maker.internal_name_groups(ui.data))
	out.append_array(ui.maker.card_back_groups())
	out.append_array(ui._time_point_groups())
	out.append_array(area_groups())
	return out


func slot_more_groups(type_name:String, kind_key:String, eff) -> Array:
	var accept := slot_accept(type_name, kind_key)
	var out:Array = var_groups(eff, accept, false)
	out.append_array(block_groups(accept, false))
	out.append_array(all_field_groups())
	return out


func slot_accept(type_name:String, kind_key:String) -> String:
	var parts := kind_key.split(":")
	return ui.maker.param_accept(parts[0], parts[1], type_name) if parts.size() == 2 else type_name


func slot_groups(type_name:String, kind:String, kind_key:String, eff) -> Array:
	var accept := slot_accept(type_name, kind_key)
	var out:Array = []
	var declared := kind_groups(kind, kind_key)
	if declared.is_empty() and type_name == "bool":
		declared = [{"shown": "可选值", "items": [{"id": "true", "shown": "是", "value": true}, {"id": "false", "shown": "否", "value": false}]}]
	out.append_array(declared)
	for group in used_groups(kind_key):
		var items:Array = group.items.filter(func(it): return _slot_accepts(type_name, it.value) and find_item(declared, it.value).is_empty())
		if not items.is_empty():
			out.append({"shown": group.shown, "items": items})
	if not out.is_empty():
		out[0] = (out[0] as Dictionary).duplicate()
		out[0]["open"] = true
	out.append_array(var_groups(eff, accept, true))
	var special:Array = [{"id": "", "shown": "清空这一格", "value": {"_pick": "clear"}}]
	var empty_label := null_label(kind_key)
	if empty_label != "":
		special[0].shown = empty_label
	if ui.maker.type_fits(accept, "BaseNumber"):
		special.append({"id": "", "shown": "新建效果数字", "value": {"_pick": "number"}, "tip": "记成这条效果的新数字，别的效果可以改它"})
		if eff is Dictionary and eff.get("effect_numbers") is Array:
			for ni in (eff.effect_numbers as Array).size():
				var nd = eff.effect_numbers[ni]
				if nd is Dictionary:
					special.append({"id": "num_" + str(ni), "shown": "复用效果数字 #%d（%s）" % [ni, str(nd.get("number", 0))], "value": {"_pick": "reuse_num", "i": ni}, "tip": "与其他空位共享同一个效果数字"})
	if kind == "effect_number_only":
		return [{"shown": "效果数字", "items": special}]
	if not type_name in ["bool", "int", "float"]:
		special.append({"id": "", "shown": "↻ 当前这一项", "value": {"_pick": "loop"}, "tip": "在循环积木里代表正在处理的对象"})
		special.append({"id": "", "shown": "切换为列表 [ ]", "value": {"_pick": "list"}, "tip": "可放入多项字面值、变量或嵌套积木"})
		special.append({"id": "", "shown": "设为空字典 { }", "value": {"_pick": "empty_dict"}, "tip": "例如 clone_object({}) 等空字典入参"})
	out.append({"shown": "特殊", "items": special})
	out.append_array(block_groups(accept, true))
	return out


func null_label(kind_key:String) -> String:
	var parts := kind_key.split(":")
	if parts.size() != 2: return ""
	var op:Dictionary = ui.maker.operation_of(parts[0])
	var index:int = ui._param_index(op, parts[1])
	return str(op.params[index].get("null_label", "")) if index >= 0 else ""


func _slot_accepts(type_name:String, value) -> bool:
	match type_name:
		"String": return value is String
		"bool": return value is bool
		"int": return value is int
		"float", "BaseNumber": return value is int or value is float
		"Array": return value is Array
		"Dictionary": return value is Dictionary
	return true


func kind_groups(kind:String, kind_key:String = "") -> Array:
	if kind == "":
		return []
	match kind:
		"player_key":
			return ui.maker.player_key_groups()
		"area_name":
			return area_groups()
		"object_property":
			return ui.maker.object_property_groups()
		"object_writable_property":
			return ui.maker.object_writable_property_groups()
		"internal_name":
			var parts := kind_key.split(":")
			return ui.maker.internal_name_groups(ui.data, parts[1] if parts.size() == 2 else "")
		"time_point":
			return ui._time_point_groups()
		"card_back_type":
			return ui.maker.card_back_groups()
		"func_name":
			return ui.maker.kind_choice_groups("operation_name")
		"player_zone_paths":
			return ui.maker.kind_choice_groups("player_zone_path")
	var declared = ui.maker.kind_choice_groups(kind)
	if not declared.is_empty():
		return declared
	if ui.maker.types.get("player_key_filters", {}).has(kind):
		return ui.maker.player_key_groups(kind)
	if ui.maker.types.get("object_property_filters", {}).has(kind):
		return ui.maker.object_property_groups(kind)
	if ui.maker.types.get("value_sources", {}).has(kind):
		return ui.maker.value_source_groups(kind)
	return ui.maker.property_source_groups(kind)


func used_groups(kind_key:String) -> Array:
	var parts := kind_key.split(":")
	return ui.maker.used_value_groups(parts[0], parts[1]) if parts.size() == 2 else []


func var_groups(eff, accept := "", fit := true) -> Array:
	var found := {}
	for view in ui.effects_view:
		if is_same(view.effect, eff):
			_collect_vars(view.lists, found)
			for ov in view.options:
				_collect_vars(ov.nodes, found)
				_collect_vars(ov.reqs, found)
	for entry in ui.field_stacks:
		if is_same(entry.get("effect"), eff):
			_collect_vars(entry.nodes, found)
	var keys := found.keys()
	keys.sort()
	var items:Array = []
	for n in keys:
		var result = ui.maker.result_of(str(found[n].func)) if str(found[n].func) != "" else ""
		var ok = result != "none" and ui.maker.type_fits(accept, result)
		if ok != fit:
			continue
		items.append({"id": "结果 " + str(n), "shown": "结果 " + str(n) + " · " + str(found[n].text), "value": {"_pick": "var", "n": n}})
	return [] if items.is_empty() else [{"shown": "前面的结果" if fit else "类型不符的结果", "items": items}]


func _collect_vars(value, found:Dictionary) -> void:
	if value is Dictionary:
		if str(value.get("t", "")) == "op":
			var n = int(value.get("var", -1))
			if n < 0:
				n = int(value.get("tag_var", -1))
			if n >= 0 and not found.has(n):
				found[n] = {"text": say_text(str(value.get("func", ""))), "func": str(value.get("func", ""))}
		for k in value:
			_collect_vars(value[k], found)
	elif value is Array:
		for item in value:
			_collect_vars(item, found)


func block_groups(accept := "", fit := true) -> Array:
	var out:Array = []
	for cat in ui.maker.categories():
		var items:Array = []
		for op in ui.maker.operations:
			var fname := str(op.func_name)
			if str(op.category) != str(cat.id) or not ui.maker.has_result(fname) or ui.maker.result_of(fname) == "none":
				continue
			if ui.maker.type_fits(accept, ui.maker.result_of(fname)) != fit:
				continue
			items.append({"id": fname, "shown": say_text(fname), "value": {"_pick": "op", "func": fname}, "tip": ui.maker.help_of(fname)})
		if not items.is_empty():
			out.append({"shown": ("积木 · " if fit else "类型不符的积木 · ") + str(cat.shown), "items": items})
	return out


func say_text(func_name:String) -> String:
	var parts:Array = []
	for part in ui._split_say(ui.maker.say_of(func_name)):
		parts.append(ui.maker.param_shown(part.substr(1, part.length() - 2)) if part.begins_with("{") else part.strip_edges())
	return " ".join(PackedStringArray(parts.filter(func(x): return x != ""))).strip_edges()


func find_item(groups:Array, value) -> Dictionary:
	for group in groups:
		for item in group.items:
			if _same_value(item.get("value", str(item.id)), value):
				return item
	return {}


func _same_value(a, b) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b


func picked_text(value, groups:Array, omitted:bool, empty_text:String) -> String:
	if value == null:
		return "默认" if omitted else empty_text
	var text = str(value) if value is String else JSON.stringify(ui.maker._whole_numbers(value))
	var item := find_item(groups, value)
	var shown = str(item.get("shown", ""))
	if shown != "":
		text = shown if item.has("value") or shown == text else shown + "  " + text
	return ("默认 " if omitted else "") + text


func apply_pick(holder, key, value, type_name:String, eff) -> void:
	if value is Dictionary and value.has("_pick"):
		match str(value._pick):
			"var": holder[key] = {"s": "var", "n": int(value.n)}
			"op": holder[key] = {"s": "block", "b": ui._new_op(str(value.func))}
			"clear": holder[key] = ui._empty_slot()
			"number": holder[key] = ui._new_number_slot(0, eff)
			"reuse_num": holder[key] = {"s": "num", "i": int(value.i)}
			"loop": holder[key] = {"s": "lit", "v": null, "loop": true}
			"list": holder[key] = as_list(holder[key])
			"empty_dict": holder[key] = {"s": "lit", "v": {}}
	elif type_name == "BaseNumber" and (value is int or value is float):
		holder[key] = ui._new_number_slot(value, eff)
	else:
		holder[key] = {"s": "lit", "v": ui.maker._whole_numbers(value) if value is float else value}
	ui._refresh_scripts()


func as_list(slot:Dictionary) -> Dictionary:
	if slot.s == "list": return slot
	var value = slot.get("v", slot.get("d"))
	var items:Array = []
	if value is Array:
		for item in value:
			items.append({"s": "lit", "v": item})
	return {"s": "list", "items": items}


func apply_typed(holder, key, text:String, type_name:String, eff) -> void:
	var parsed = null
	var ok := false
	var parser := JSON.new()
	if parser.parse(text) == OK:
		parsed = ui.maker._whole_numbers(parser.data)
		ok = true
	match type_name:
		"String":
			apply_pick(holder, key, text, type_name, eff)
			return
		"int", "float", "BaseNumber":
			if not (ok and (parsed is int or parsed is float)):
				ui._set_status("这一格要填数字")
				return
		"bool":
			if text in ["是", "否"]:
				parsed = text == "是"
			elif not (ok and parsed is bool):
				ui._set_status("这一格要填 是 或 否")
				return
		"Array", "Dictionary":
			if not ok or (type_name == "Array" and not parsed is Array) or (type_name == "Dictionary" and not parsed is Dictionary):
				ui._set_status("这一格要按 JSON 写，例如 [\"magic\"] 或 {\"type\": \"battle\"}")
				return
		_:
			if not ok:
				parsed = text
	apply_pick(holder, key, parsed, type_name, eff)


func area_groups() -> Array:
	var seen := {}
	var items:Array = []
	for area in MapData.areas:
		var nm := str(area._area_name)
		if nm != "" and not seen.has(nm):
			seen[nm] = true
			items.append({"id": nm, "shown": nm})
	var custom:Array = []
	if ui.data is Dictionary and ui.data.get("specials") is Dictionary:
		for ma in ui.data.specials.get("MAP_AREAS", []):
			if ma is Dictionary:
				var nm = str(ma.get("area_name", ""))
				if nm != "" and not seen.has(nm):
					seen[nm] = true
					custom.append({"id": nm, "shown": nm + "（本卡自定义战区）"})
	var groups:Array = [{"shown": "基础战区", "items": items}]
	if not custom.is_empty():
		groups.append({"shown": "本御主自定义战区", "items": custom})
	return groups


func multi_menu(kind:String, value, omitted:bool, holder, key, kind_key := "") -> Control:
	var list:Array = value.duplicate() if value is Array else []
	var row := HBoxContainer.new()
	var groups:Array = [] if kind in ["time_points", "attributes"] else kind_groups(kind, kind_key)
	for i in list.size():
		var idx := i
		var chip := Button.new()
		match kind:
			"time_points": chip.text = ui.maker.time_point_shown(str(list[i]))
			"attributes": chip.text = Attributes.get_shown_attribute(str(list[i]))
			_: chip.text = picked_text(list[i], groups, false, "")
		chip.text += " ✕"
		chip.pressed.connect(func():
			list.remove_at(idx)
			holder[key] = {"s": "lit", "v": list}
			ui._refresh_scripts())
		row.add_child(chip)
	var add_one := func(v):
		list.append(v)
		holder[key] = {"s": "lit", "v": list}
		ui._refresh_scripts()
	match kind:
		"time_points":
			row.add_child(ui._time_point_button("＋", add_one))
		"attributes":
			row.add_child(ui._search_button("＋", func(): return [{"shown": "属性", "items": ui.maker.attributes, "open": true}], add_one, true, "点开可以搜索；找不到就直接打字回车，写自定义属性。"))
		_:
			row.add_child(ui._search_button("＋", _opened_first.bind(kind, kind_key), add_one, true, "点开可以搜索；找不到就直接打字回车。", all_field_groups))
	if list.is_empty() and omitted:
		row.add_child(ui._block_label("默认"))
	return row


func _opened_first(kind:String, kind_key:String) -> Array:
	var gs:Array = kind_groups(kind, kind_key).duplicate()
	if not gs.is_empty():
		gs[0] = (gs[0] as Dictionary).duplicate()
		gs[0]["open"] = true
	return gs
