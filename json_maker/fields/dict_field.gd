extends RefCounted

# 字典字段（values / 自由键值字典）：支持候选键名提示与 7 种值类型：
# 是否 / 整数 / 小数 / 文字 / 数字对象(BaseNumber) / 列表 / 子字典。空字典即删键。

const TYPES := ["是否", "整数", "小数", "文字", "数字对象", "列表", "字典"]


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "DictBox"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	if obj.has(key) and not obj[key] is Dictionary:
		var fix_row := HBoxContainer.new()
		fix_row.add_child(ui._hint("该项应为「键 → 值」字典，当前格式异常。"))
		var reset := Button.new()
		reset.text = "重置为空字典"
		reset.pressed.connect(func():
			obj[key] = {}
			ui._changed()
			_paint(ui, box, obj, key))
		fix_row.add_child(reset)
		box.add_child(fix_row)
		return
	_paint(ui, box, obj, key)


func _paint(ui, box:VBoxContainer, obj:Dictionary, key:String) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var d:Dictionary = obj[key] if obj.get(key) is Dictionary else {}
	var rows := VBoxContainer.new()
	rows.name = "DictRows"
	box.add_child(rows)
	for k in d.keys():
		_entry(ui, rows, obj, key, d, str(k), d[k])
	var bar := HBoxContainer.new()
	var add := Button.new()
	add.name = "DictAdd"
	add.text = "＋ 加一项"
	add.pressed.connect(func(): _entry(ui, rows, obj, key, d, "", false))
	bar.add_child(add)
	var preset := OptionButton.new()
	preset.add_item("常用规则键…")
	var hints:Array = ui.maker.kind_choices("dict_key") if ui.maker != null else []
	for h in hints:
		preset.add_item(str(h.get("shown", h.get("v", ""))))
		preset.set_item_metadata(preset.item_count - 1, str(h.get("v", "")))
	preset.item_selected.connect(func(idx):
		if idx <= 0:
			return
		var kid = str(preset.get_item_metadata(idx))
		preset.selected = 0
		if kid == "" or d.has(kid):
			return
		var init_v = "" if kid == "bound_upgrade_skill" else 0
		d[kid] = init_v
		_sync(ui, obj, key, d)
		_entry(ui, rows, obj, key, d, kid, init_v))
	if preset.item_count > 1:
		bar.add_child(preset)
	box.add_child(bar)


func _entry(ui, rows:VBoxContainer, obj:Dictionary, key:String, d:Dictionary, ks:String, val) -> void:
	var wrap := VBoxContainer.new()
	rows.add_child(wrap)
	var line := HBoxContainer.new()
	wrap.add_child(line)
	var name_edit := LineEdit.new()
	name_edit.name = "DictKey"
	name_edit.placeholder_text = "键名"
	name_edit.text = ks
	name_edit.custom_minimum_size = Vector2(120, 0)
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_edit)
	var type_menu := OptionButton.new()
	type_menu.name = "DictType"
	for t in TYPES:
		type_menu.add_item(t)
	type_menu.selected = _type_index(val)
	line.add_child(type_menu)
	var holder := VBoxContainer.new()
	holder.name = "DictValue"
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(holder)
	var del := Button.new()
	del.name = "DictDel"
	del.text = "删除"
	line.add_child(del)
	var warn:Label = ui._hint("")
	warn.add_theme_color_override("font_color", ui.C_WARN)
	warn.visible = false
	wrap.add_child(warn)

	var st := {"ks": ks, "val": val}
	var set_val := func(v):
		st.val = v
		if st.ks != "":
			d[st.ks] = v
			_sync(ui, obj, key, d)
	_value_widget(ui, holder, _type_index(val), val, set_val, warn)

	type_menu.item_selected.connect(func(i):
		st.val = _default_of(i)
		_value_widget(ui, holder, i, st.val, set_val, warn)
		set_val.call(st.val))

	name_edit.text_changed.connect(func(t):
		t = t.strip_edges()
		if t == st.ks:
			return
		if t != "" and d.has(t):
			warn.text = "键名「" + t + "」已存在"
			warn.visible = true
			return
		warn.visible = false
		if st.ks != "":
			d.erase(st.ks)
		st.ks = t
		if t != "":
			d[t] = st.val
		_sync(ui, obj, key, d))

	del.pressed.connect(func():
		if st.ks != "":
			d.erase(st.ks)
			_sync(ui, obj, key, d)
		rows.remove_child(wrap)
		wrap.queue_free())


func _value_widget(ui, holder:VBoxContainer, type_i:int, val, set_val:Callable, warn:Label) -> void:
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	warn.visible = false
	match type_i:
		0:
			var box := CheckBox.new()
			box.button_pressed = bool(val) if val is bool else false
			box.toggled.connect(func(v): set_val.call(v))
			holder.add_child(box)
		1:
			var spin:SpinBox = ui._spin(float(val) if val is int or val is float else 0.0, false)
			spin.value_changed.connect(func(v): set_val.call(int(v)))
			holder.add_child(spin)
		2:
			var spin:SpinBox = ui._spin(float(val) if val is int or val is float else 0.0, true)
			spin.value_changed.connect(func(v): set_val.call(float(v)))
			holder.add_child(spin)
		3:
			var edit := LineEdit.new()
			edit.text = str(val) if val is String else ""
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.text_changed.connect(func(t): set_val.call(t))
			holder.add_child(edit)
		4:
			var nd:Dictionary = val.duplicate(true) if _is_number_dict(val) else {"number": 0, "can_change": true, "is_pure_number": true, "is_float": false}
			var r1 := HBoxContainer.new()
			var spin:SpinBox = ui._spin(float(nd.get("number", 0)), bool(nd.get("is_float", false)))
			spin.value_changed.connect(func(v):
				nd["number"] = float(v) if bool(nd.get("is_float", false)) else int(v)
				set_val.call(nd))
			r1.add_child(spin)
			var cb_cc := CheckBox.new()
			cb_cc.text = "可变"
			cb_cc.button_pressed = bool(nd.get("can_change", true))
			cb_cc.toggled.connect(func(on): nd["can_change"] = on; set_val.call(nd))
			r1.add_child(cb_cc)
			var cb_pn := CheckBox.new()
			cb_pn.text = "纯数值"
			cb_pn.button_pressed = bool(nd.get("is_pure_number", true))
			cb_pn.toggled.connect(func(on): nd["is_pure_number"] = on; set_val.call(nd))
			r1.add_child(cb_pn)
			var cb_fl := CheckBox.new()
			cb_fl.text = "小数"
			cb_fl.button_pressed = bool(nd.get("is_float", false))
			cb_fl.toggled.connect(func(on):
				nd["is_float"] = on
				spin.step = 0.1 if on else 1.0
				nd["number"] = float(spin.value) if on else int(spin.value)
				set_val.call(nd))
			r1.add_child(cb_fl)
			holder.add_child(r1)
		5:
			var arr:Array = val.duplicate(true) if val is Array else []
			_build_simple_list(ui, holder, arr, set_val)
		6:
			var sub:Dictionary = val.duplicate(true) if val is Dictionary else {}
			var wrapper := {"sub": sub}
			var sub_btn := Button.new()
			sub_btn.text = "子字典（%d 项）" % sub.size()
			var sub_box := VBoxContainer.new()
			sub_box.visible = not sub.is_empty()
			sub_btn.pressed.connect(func(): sub_box.visible = not sub_box.visible)
			holder.add_child(sub_btn)
			holder.add_child(sub_box)
			_paint_nested_dict(ui, sub_box, sub, func(new_d):
				sub_btn.text = "子字典（%d 项）" % new_d.size()
				set_val.call(new_d))


func _build_simple_list(ui, holder:VBoxContainer, arr:Array, set_val:Callable) -> void:
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	for i in arr.size():
		var idx := i
		var r := HBoxContainer.new()
		var ed := LineEdit.new()
		ed.text = str(arr[i])
		ed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ed.text_changed.connect(func(t):
			arr[idx] = _parse_scalar(t)
			set_val.call(arr))
		r.add_child(ed)
		var del := Button.new()
		del.text = "×"
		del.pressed.connect(func():
			arr.remove_at(idx)
			set_val.call(arr)
			_build_simple_list(ui, holder, arr, set_val))
		r.add_child(del)
		holder.add_child(r)
	var add := Button.new()
	add.text = "＋ 加元素"
	add.pressed.connect(func():
		arr.append("")
		set_val.call(arr)
		_build_simple_list(ui, holder, arr, set_val))
	holder.add_child(add)


func _paint_nested_dict(ui, box:VBoxContainer, sub:Dictionary, on_change:Callable) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	for k in sub.keys():
		var old_k := str(k)
		var r := HBoxContainer.new()
		var ke := LineEdit.new()
		ke.text = old_k
		ke.placeholder_text = "子键"
		ke.custom_minimum_size = Vector2(90, 0)
		var ve := LineEdit.new()
		ve.text = str(sub[k])
		ve.placeholder_text = "值"
		ve.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var st := {"k": old_k}
		ke.text_changed.connect(func(nt):
			nt = nt.strip_edges()
			if nt == st.k or (nt != "" and sub.has(nt)):
				return
			var v = sub.get(st.k, "")
			if st.k != "":
				sub.erase(st.k)
			st.k = nt
			if nt != "":
				sub[nt] = v
			on_change.call(sub))
		ve.text_changed.connect(func(vt):
			if st.k != "":
				sub[st.k] = _parse_scalar(vt)
				on_change.call(sub))
		var del := Button.new()
		del.text = "×"
		del.pressed.connect(func():
			if st.k != "":
				sub.erase(st.k)
				on_change.call(sub)
			_paint_nested_dict(ui, box, sub, on_change))
		r.add_child(ke)
		r.add_child(ve)
		r.add_child(del)
		box.add_child(r)
	var add := Button.new()
	add.text = "＋ 加子项"
	add.pressed.connect(func():
		var nk := "key_%d" % (sub.size() + 1)
		while sub.has(nk):
			nk += "_"
		sub[nk] = ""
		on_change.call(sub)
		_paint_nested_dict(ui, box, sub, on_change))
	box.add_child(add)


func _parse_scalar(t:String):
	var s := t.strip_edges()
	if s == "true":
		return true
	if s == "false":
		return false
	if s.is_valid_int():
		return int(s)
	if s.is_valid_float():
		return float(s)
	return t


func _is_number_dict(val) -> bool:
	return val is Dictionary and val.has("number") and (val["number"] is int or val["number"] is float)


func _type_index(val) -> int:
	if val is bool:
		return 0
	if val is int:
		return 1
	if val is float:
		return 1 if val == floor(val) else 2
	if val is String:
		return 3
	if _is_number_dict(val):
		return 4
	if val is Array:
		return 5
	return 6


func _default_of(type_i:int):
	match type_i:
		0: return false
		1: return 0
		2: return 0.0
		3: return ""
		4: return {"number": 0, "can_change": true, "is_pure_number": true, "is_float": false}
		5: return []
	return {}


func _sync(ui, obj:Dictionary, key:String, d:Dictionary) -> void:
	if d.is_empty():
		obj.erase(key)
	else:
		obj[key] = d
	ui._changed()
