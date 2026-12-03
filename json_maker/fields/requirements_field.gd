extends RefCounted

# 打出条件（play_requirements）编辑器：
# - 补齐 shown_note 文本字段编辑（B-13）；
# - 切换条件类型时保留共有键（含 shown_note），不无条件清空；
# - 未知条件提供保留或重置为已知类型。

var _ui
var _box:VBoxContainer
var _obj:Dictionary
var _key:String


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	_ui = ui
	_obj = obj
	_key = key
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_box)
	_paint()


func _decl() -> Dictionary:
	return _ui.maker.types.get("requirement_types", {})


func _paint() -> void:
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	var reqs = _obj.get(_key)
	if reqs is Array:
		for i in reqs.size():
			_box.add_child(_entry_row(i))
	var add := Button.new()
	add.text = "＋ 加一条打出条件"
	add.pressed.connect(func():
		var keys := _decl().keys()
		if keys.is_empty():
			return
		if not (_obj.get(_key) is Array):
			_obj[_key] = []
		var entry := {}
		_switch_type(entry, str(keys[0]))
		_obj[_key].append(entry)
		_edited())
	_box.add_child(add)


func _entry_row(i:int) -> Control:
	var entry = _obj[_key][i]
	var line := VBoxContainer.new()
	var top := HBoxContainer.new()
	line.add_child(top)
	var decl := _decl()
	var type = str(entry.get("type", "")) if entry is Dictionary else ""
	if not (entry is Dictionary) or not decl.has(type):
		top.add_child(_ui._label("未知条件", 13, _ui.HINT))
		var reset := Button.new()
		reset.text = "改为已知类型"
		reset.pressed.connect(func():
			var keys := decl.keys()
			if keys.is_empty():
				return
			var fixed := {}
			_switch_type(fixed, str(keys[0]))
			_obj[_key][i] = fixed
			_edited())
		top.add_child(reset)
		var text:Label = _ui._hint(JSON.stringify(entry))
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(text)
	else:
		var types := decl.keys()
		var menu := OptionButton.new()
		for t in types:
			menu.add_item(str(decl[t].get("shown", t)))
		menu.selected = types.find(type)
		menu.item_selected.connect(func(idx):
			_switch_type(entry, str(types[idx]))
			_edited())
		top.add_child(menu)
		for p in decl[type].get("params", []):
			top.add_child(_ui._label(str(p.get("shown", p.key)), 13, _ui.HINT))
			top.add_child(_param_control(entry, p))
		var note_row := HBoxContainer.new()
		note_row.add_child(_ui._label("说明文字", 12, _ui.HINT))
		var note_edit := LineEdit.new()
		note_edit.placeholder_text = "可选：不满足条件时给玩家看的提示（shown_note）"
		note_edit.text = str(entry.get("shown_note", ""))
		note_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		note_edit.text_changed.connect(func(t):
			if t.strip_edges() == "":
				entry.erase("shown_note")
			else:
				entry["shown_note"] = t
			_ui._changed())
		note_row.add_child(note_edit)
		line.add_child(note_row)
	var del := Button.new()
	del.text = "删除"
	del.pressed.connect(func():
		var reqs:Array = _obj[_key]
		reqs.remove_at(i)
		if reqs.is_empty():
			_obj.erase(_key)
		_edited())
	top.add_child(del)
	return line


func _param_control(entry:Dictionary, p:Dictionary) -> Control:
	var k := str(p.key)
	if str(p.get("control", "int")) == "attributes":
		var flow := HFlowContainer.new()
		flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for attr in _ui.maker.attributes:
			var cb := CheckBox.new()
			cb.text = str(attr.shown)
			var cur = entry.get(k, [])
			cb.button_pressed = cur is Array and cur.has(attr.id)
			cb.toggled.connect(func(on, id = attr.id):
				if not (entry.get(k) is Array):
					entry[k] = []
				if on and not entry[k].has(id):
					entry[k].append(id)
				elif not on:
					entry[k].erase(id)
				_ui._changed())
			flow.add_child(cb)
		return flow
	var spin:SpinBox = _ui._spin(float(entry.get(k, _default(p))), false)
	spin.value_changed.connect(func(v): entry[k] = int(v); _ui._changed())
	return spin


func _default(p:Dictionary):
	if str(p.get("control", "int")) == "attributes":
		return []
	return int(p.get("default", 0))


# 切换类型时保留共有键与 shown_note，仅移除新类型不声明的参数键
func _switch_type(entry:Dictionary, new_type:String) -> void:
	var kept := {}
	if entry.has("shown_note"):
		kept["shown_note"] = entry["shown_note"]
	var new_params:Array = _decl().get(new_type, {}).get("params", [])
	for p in new_params:
		var k := str(p.key)
		if entry.has(k):
			kept[k] = entry[k]
		else:
			kept[k] = _default(p)
	entry.clear()
	entry["type"] = new_type
	for k in kept:
		entry[k] = kept[k]


func _edited() -> void:
	_ui._changed()
	_paint()
