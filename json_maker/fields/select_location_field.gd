extends RefCounted

# 挑席位（选项里的 select_location 对象）：
# - 目标格下拉反射自 RuleConventions.LOCATION_TARGET_SLOTS；
# - 战区候选动态合并基础 MapData.areas 与当前御主 specials.MAP_AREAS，并支持输入自定义战区名；
# - 彻底消除只读 JSON 死胡同。

const AREA_LISTS := [["allowed_origin_areas", "只能从这些区域出发"], ["forbidden_target_areas", "不能去这些区域"]]


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var wrap := VBoxContainer.new()
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(wrap)
	var toggle := Button.new()
	toggle.text = "不挑席位了" if obj.has(key) else "＋ 让玩家挑席位"
	toggle.pressed.connect(func():
		if obj.has(key):
			obj.erase(key)
		else:
			obj[key] = {}
		ui._refresh_scripts())
	wrap.add_child(toggle)
	if not obj.has(key):
		return
	if not obj[key] is Dictionary:
		var fix := HBoxContainer.new()
		fix.add_child(ui._hint("挑席位配置格式异常。"))
		var reset := Button.new()
		reset.text = "重置为空对象"
		reset.pressed.connect(func():
			obj[key] = {}
			ui._refresh_scripts())
		fix.add_child(reset)
		wrap.add_child(fix)
		return
	var spec:Dictionary = obj[key]

	var slots:Array = []
	for item in RuleConventions.LOCATION_TARGET_SLOTS:
		slots.append([str(item.shown), str(item.id)])
	var slot = str(spec.get("target_slot", ""))
	if not slots.any(func(s): return s[1] == slot):
		slots.append([slot + "（未知值）", slot])
	var menu := OptionButton.new()
	for i in slots.size():
		menu.add_item(slots[i][0], i)
		if slots[i][1] == slot:
			menu.select(i)
	menu.item_selected.connect(func(i):
		if slots[i][1] == "":
			spec.erase("target_slot")
		else:
			spec["target_slot"] = slots[i][1]
		ui._changed())
	wrap.add_child(ui._label("目标格", 13, ui.HINT))
	wrap.add_child(menu)

	var areas:Array = _collect_areas(ui)
	for pair in AREA_LISTS:
		var list_key:String = pair[0]
		var picked:Array = spec.get(list_key) if spec.get(list_key) is Array else []
		var choices := areas.duplicate()
		for n in picked:
			if not choices.has(str(n)):
				choices.append(str(n))
		wrap.add_child(ui._label(pair[1], 13, ui.HINT))
		var flow := HFlowContainer.new()
		for n in choices:
			var box := CheckBox.new()
			box.text = str(n)
			box.button_pressed = picked.has(str(n))
			box.toggled.connect(func(on): _set_area(on, ui, spec, list_key, str(n)))
			flow.add_child(box)
		wrap.add_child(flow)
		var custom_row := HBoxContainer.new()
		var custom_edit := LineEdit.new()
		custom_edit.placeholder_text = "输入自定义战区名后添加"
		custom_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var custom_add := Button.new()
		custom_add.text = "＋ 添加"
		custom_add.pressed.connect(func():
			var cname := custom_edit.text.strip_edges()
			if cname == "":
				return
			_set_area(true, ui, spec, list_key, cname)
			ui._refresh_scripts())
		custom_row.add_child(custom_edit)
		custom_row.add_child(custom_add)
		wrap.add_child(custom_row)


static func _collect_areas(ui) -> Array:
	var areas:Array = []
	for group in ui._area_groups():
		for item in group.items:
			var aid := str(item.id)
			if not areas.has(aid):
				areas.append(aid)
	if ui.data is Dictionary and ui.data.get("specials") is Dictionary:
		var custom_areas = ui.data.specials.get("MAP_AREAS", [])
		if custom_areas is Array:
			for a in custom_areas:
				if a is Dictionary:
					var nm = str(a.get("area_name", "")).strip_edges()
					if nm != "" and not areas.has(nm):
						areas.append(nm)
	return areas


static func _set_area(on:bool, ui, spec:Dictionary, list:String, id:String) -> void:
	var arr:Array = (spec.get(list) as Array).duplicate() if spec.get(list) is Array else []
	if on and not arr.has(id):
		arr.append(id)
	elif not on:
		arr.erase(id)
	if arr.is_empty():
		spec.erase(list)
	else:
		spec[list] = arr
	ui._changed()
