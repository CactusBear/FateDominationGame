extends RefCounted

# 词条（keywords）字段编辑器（D4 + D7）：
# - 内置词条（反射自 RuleConventions.CARD_KEYWORDS，如 true_name_release）直接复选勾选；
# - 同时支持添加/删除任意自定义词条；空数组自动删键。


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "KeywordsBox"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	_paint(ui, box, obj, key)


func _paint(ui, box:VBoxContainer, obj:Dictionary, key:String) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var picked:Array = []
	if obj.get(key) is Array:
		for item in obj[key]:
			var s := str(item).strip_edges()
			if s != "" and not picked.has(s):
				picked.append(s)
	var builtin_ids:Array = []
	var flow := HFlowContainer.new()
	for kw in RuleConventions.CARD_KEYWORDS:
		var kid := str(kw.id)
		builtin_ids.append(kid)
		var cb := CheckBox.new()
		cb.text = "%s（%s）" % [str(kw.shown), kid]
		cb.button_pressed = picked.has(kid)
		cb.toggled.connect(func(on):
			_toggle(ui, obj, key, kid, on))
		flow.add_child(cb)
	box.add_child(flow)

	for s in picked:
		if builtin_ids.has(s):
			continue
		var custom_id = s
		var line := HBoxContainer.new()
		var lbl = ui._label("自定义词条：" + custom_id, 13)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(lbl)
		var del := Button.new()
		del.text = "删除"
		del.pressed.connect(func():
			_toggle(ui, obj, key, custom_id, false)
			_paint(ui, box, obj, key))
		line.add_child(del)
		box.add_child(line)

	var add_row := HBoxContainer.new()
	var edit := LineEdit.new()
	edit.placeholder_text = "输入自定义词条并添加（可选）"
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var add_btn := Button.new()
	add_btn.text = "＋ 添加词条"
	add_btn.pressed.connect(func():
		var t := edit.text.strip_edges()
		if t == "":
			return
		_toggle(ui, obj, key, t, true)
		_paint(ui, box, obj, key))
	add_row.add_child(edit)
	add_row.add_child(add_btn)
	box.add_child(add_row)


static func _toggle(ui, obj:Dictionary, key:String, kid:String, on:bool) -> void:
	var arr:Array = (obj.get(key) as Array).duplicate() if obj.get(key) is Array else []
	if on and not arr.has(kid):
		arr.append(kid)
	elif not on:
		arr.erase(kid)
	if arr.is_empty():
		obj.erase(key)
	else:
		obj[key] = arr
	ui._changed()
