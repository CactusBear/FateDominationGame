class_name JsonMakerSlotEditors
extends RefCounted

## 积木空位核心分发、字面值/列表/效果数字编辑器（复杂结构化空位委托给 JsonMakerSlotStructuredEditors）。

const Shape := preload("res://json_maker/json_style.gd")

var ui
var structured:JsonMakerSlotStructuredEditors


func _init(owner_ui) -> void:
	ui = owner_ui
	structured = JsonMakerSlotStructuredEditors.new(owner_ui)


func slot_widget(holder, key, label:String, type_name:String, kind_key:String, required:bool, where:Dictionary = {}) -> Control:
	if where.get("palette", false):
		return ui.palette_dnd.palette_slot_widget(label, type_name, kind_key)
	var slot = holder[key]
	if not slot is Dictionary or not slot.has("s"):
		slot = {"s": "lit", "v": slot}
		holder[key] = slot
	var box := PanelContainer.new()
	var s := str(slot.s)
	if s == "lit" or s == "omit":
		box.custom_minimum_size = Vector2(96, 36)
	var is_bool := type_name == "bool"
	var kind := slot_kind(kind_key)
	var content:Control
	if kind == "card_data" and (s == "lit" or s == "omit"):
		s = "card_data"
	elif kind == "effect_data" and (s == "lit" or s == "omit"):
		s = "effect_data"
	elif kind == "log_filter" and (s == "lit" or s == "omit" or s == "dict"):
		s = "log_filter"
	match s:
		"card_data":
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL))
			content = structured.card_data_editor(holder, key, kind_key)
		"effect_data":
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL))
			content = structured.effect_data_editor(holder, key)
		"log_filter":
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL))
			content = structured.log_filter_editor(holder, key, type_name, kind, kind_key)
		"block", "desc":
			content = ui.block_canvas.render_op(slot.b, {"slot_parent": holder, "slot_key": key, "context": where.get("context", "funcs")})
			box.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		"var":
			box.add_theme_stylebox_override("panel", Shape.new("reporter", ui.VAR_COLOR))
			var var_button := slot_picker(holder, key, type_name, kind, kind_key, "结果 " + str(slot.n) + " ▾")
			var_button.flat = true
			var_button.add_theme_color_override("font_color", ui.C_GOLD2)
			var_button.tooltip_text = "「结果」相当于变量：这里引用前面步骤算出的值。"
			content = var_button
		"qty":
			box.add_theme_stylebox_override("panel", Shape.new("reporter", ui.VAR_COLOR))
			content = structured.qty_editor(slot, holder, key, type_name, kind, kind_key)
		"num":
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL))
			content = _number_editor(slot, holder, key, type_name)
			if content is HBoxContainer:
				content.add_child(slot_picker(holder, key, type_name, kind, kind_key, "▾"))
		"script":
			content = ui._block_label("（一串积木）")
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL))
		"options":
			content = ui._block_label("（" + str(slot.items.size()) + " 个选项，在下面）")
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL_SOFT))
		"list":
			content = _list_editor(slot, holder, key, type_name, kind, kind_key)
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL_SOFT))
		"dict":
			box.add_theme_stylebox_override("panel", Shape.new("slot", ui.SLOT_FILL))
			content = structured.dict_slot_editor(holder, key, type_name, kind, kind_key)
		"omit":
			var shape = Shape.new("boolean" if is_bool else "empty", ui.LOOP_ITEM_COLOR if slot.get("loop", false) else ui.SLOT_FILL_SOFT)
			box.add_theme_stylebox_override("panel", shape)
			content = _literal_editor(holder, key, slot, type_name, kind, kind_key, label, true)
		_:
			var empty:bool = slot.get("v") == null and not slot.get("loop", false)
			var shape = Shape.new("boolean" if is_bool and empty else "slot", ui.SLOT_FILL if not slot.get("loop", false) else ui.LOOP_ITEM_COLOR)
			shape.highlight = empty and required and ui.slot_menus.null_label(kind_key) == ""
			box.add_theme_stylebox_override("panel", shape)
			content = _literal_editor(holder, key, slot, type_name, kind, kind_key, label, false)
	box.add_child(content)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.tooltip_text = label + (("（" + ui._type_shown(type_name) + "）") if type_name != "" else "") + "\n可以直接填，也可以把积木拖进来。"
	if kind == "effect_number_only":
		box.tooltip_text = "填写倍率或选择已有的效果数字，计算地利时无法读取步骤结果。"
		return box
	box.set_meta("drop", {"kind": "slot", "holder": holder, "key": key, "type": type_name, "context": where.get("context", "funcs")})
	box.set_drag_forwarding(Callable(), ui._can_drop_on.bind(box), ui._drop_on.bind(box))
	var eff = ui._render_effect
	box.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT and s in ["var", "num", "lit", "qty", "list", "dict", "omit", "log_filter"]:
			ui.widgets.open_slot_menu(holder, key, eff, box.get_global_mouse_position(), kind_key))
	return box


func _literal_editor(holder, key, slot:Dictionary, type_name:String, kind:String, kind_key:String, label:String, omitted:bool) -> Control:
	if slot.get("loop", false):
		return _with_picker(ui._block_label("↻ 当前这一项"), holder, key, type_name, kind, kind_key)
	var value = slot.get("d") if omitted else slot.get("v")
	if value == null and not omitted:
		var null_label:String = ui.slot_menus.null_label(kind_key)
		if null_label != "": return slot_picker(holder, key, type_name, kind, kind_key, null_label + " ▾")
	if kind_key == "edit_card_attributes:set_attributes":
		return structured.set_attributes_editor(holder, key, value, omitted, type_name, kind, kind_key)
	if kind == "time_points" or kind == "attributes":
		return ui.slot_menus.multi_menu(kind, value, omitted, holder, key)
	var eff = ui._render_effect
	var declared:Array = ui.slot_menus.kind_groups(kind, kind_key)
	if not declared.is_empty() and type_name == "Array" and (value == null or value is Array):
		return _with_picker(ui.slot_menus.multi_menu(kind, value, omitted, holder, key, kind_key), holder, key, type_name, kind, kind_key)
	if value is Array or (type_name == "Array" and value == null):
		var row := HBoxContainer.new()
		var edit := Button.new()
		edit.text = "编辑列表" if value is Array else "新建列表"
		edit.pressed.connect(func(): ui.slot_menus.apply_pick(holder, key, {"_pick": "list"}, type_name, eff))
		row.add_child(edit)
		row.add_child(slot_picker(holder, key, type_name, kind, kind_key, short_text(ui.slot_menus.picked_text(value, declared, omitted, label), 28) + " ▾"))
		return row
	if declared.is_empty() and (type_name == "Dictionary" or value is Dictionary):
		return structured.dict_slot_editor(holder, key, type_name, kind, kind_key)
	if declared.is_empty() and (type_name == "bool" or value is bool):
		var box := CheckBox.new()
		box.button_pressed = value if value is bool else false
		box.text = "是" if box.button_pressed else ("默认" if omitted else "否")
		box.add_theme_color_override("font_color", ui.C_TEXT)
		box.toggled.connect(func(on):
			box.text = "是" if on else "否"
			holder[key] = {"s": "lit", "v": on}
			ui._changed())
		return _with_picker(box, holder, key, type_name, kind, kind_key)
	if declared.is_empty() and type_name == "BaseNumber" and not omitted and value == null:
		var s:SpinBox = ui._spin(0.0, false)
		s.name = "NewNumber"
		s.custom_minimum_size = Vector2(76, 0)
		s.modulate = Color(1, 1, 1, 0.6)
		s.tooltip_text = "填一个数字。它会记成这条效果的数字，别的效果可以改它；也可以把算数字的积木拖进来，或点 ▾ 选。"
		s.value_changed.connect(func(v):
			holder[key] = new_number_slot(v if s.step < 1.0 else int(v), eff)
			ui._refresh_scripts())
		return _with_picker(s, holder, key, type_name, kind, kind_key)
	if declared.is_empty() and type_name == "BaseNumber" and omitted:
		var add := Button.new()
		add.text = "默认"
		add.flat = true
		add.add_theme_color_override("font_color", ui.HINT)
		add.pressed.connect(func():
			holder[key] = new_number_slot(0, eff)
			ui._refresh_scripts())
		return _with_picker(add, holder, key, type_name, kind, kind_key)
	if declared.is_empty() and (type_name in ["int", "float"] or value is int or value is float):
		var is_float:bool = type_name == "float" or (type_name != "int" and value is float and value != floor(value))
		var s:SpinBox = ui._spin(float(value) if (value is int or value is float) else 0.0, is_float)
		s.custom_minimum_size = Vector2(76, 0)
		if omitted:
			s.modulate = Color(1, 1, 1, 0.6)
		s.value_changed.connect(func(v):
			holder[key] = {"s": "lit", "v": v if is_float else int(v)}
			ui._changed())
		var row := _with_picker(s, holder, key, type_name, kind, kind_key)
		if not omitted and not type_name in ["int", "float", "bool", "String"]:
			row.add_child(_number_mode_button([["改成可被更改的效果数字", func(): holder[key] = new_number_slot(value, eff); ui._refresh_scripts(), false]]))
		return row
	var full:String = ui.slot_menus.picked_text(value, declared + ui.slot_menus.used_groups(kind_key), omitted, label)
	var button := slot_picker(holder, key, type_name, kind, kind_key, short_text(full, 36) + " ▾")
	if full.length() > 36:
		button.tooltip_text = full + "\n\n" + button.tooltip_text
	button.add_theme_color_override("font_color", ui.C_TEXT)
	return button


func _list_editor(slot:Dictionary, holder, key, type_name:String, kind:String, kind_key:String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	row.add_child(ui._block_label("["))
	for i in slot.items.size():
		var idx = i
		row.add_child(slot_widget(slot.items, idx, "第 " + str(idx + 1) + " 个", "", "", false))
		var del := Button.new()
		del.text = "✕"
		del.flat = true
		del.tooltip_text = "删掉第 %d 项" % (idx + 1)
		del.add_theme_color_override("font_color", ui.C_DIM)
		del.pressed.connect(func():
			slot.items.remove_at(idx)
			ui._refresh_scripts())
		row.add_child(del)
	var add := Button.new()
	add.name = "AddListItem"
	add.text = "＋"
	add.flat = true
	add.pressed.connect(func(): slot.items.append({"s": "lit", "v": null}); ui._refresh_scripts())
	row.add_child(add)
	row.add_child(ui._block_label("]"))
	row.add_child(slot_picker(holder, key, type_name, kind, kind_key, "▾"))
	return row


func _number_editor(slot:Dictionary, holder = null, key = null, type_name := "") -> Control:
	var effect = ui._render_effect
	var numbers:Array = effect.get("effect_numbers", []) if effect is Dictionary else []
	var i := int(slot.i)
	if i < 0 or i >= numbers.size() or not numbers[i] is Dictionary:
		return ui._block_label("数字 #" + str(i) + " 不存在")
	var num:Dictionary = numbers[i]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var is_fl = bool(num.get("is_float", false))
	var s:SpinBox = ui._spin(float(num.get("number", 0)), is_fl)
	s.custom_minimum_size = Vector2(76, 0)
	var shared:bool = number_ref_count(effect, i) > 1
	var fixed = not bool(num.get("can_change", true))
	s.tooltip_text = ("固定数字，不可被更改" if fixed else "效果数字 #%d，可以被别的效果更改" % i) + ("\n这个数字有多处在用，改一处会一起变" if shared else "")
	s.value_changed.connect(func(v): num["number"] = float(v) if bool(num.get("is_float", false)) else int(v); ui._changed())
	row.add_child(s)
	if fixed:
		row.add_child(ui._label("🔒", 12, ui.C_TEXT))
	if holder == null:
		return row
	var to_fixed := func():
		if type_name == "BaseNumber": num["can_change"] = false
		else: holder[key] = {"s": "lit", "v": num.get("number", 0)}
		ui._refresh_scripts()
	var entries:Array = [
		["改回可被更改的效果数字", func(): num["can_change"] = true; ui._refresh_scripts(), false] if fixed else ["改成固定数字，不可被更改", to_fixed, true],
		["切回整数" if is_fl else "切为小数 (is_float)", func(): num["is_float"] = not bool(num.get("is_float", false)); ui._refresh_scripts(), false],
		["切换纯数值 (当前: %s)" % ("是" if bool(num.get("is_pure_number", true)) else "否"), func(): num["is_pure_number"] = not bool(num.get("is_pure_number", true)); ui._refresh_scripts(), false]
	]
	row.add_child(_number_mode_button(entries))
	return row


func _number_mode_button(entries:Array) -> MenuButton:
	var menu := MenuButton.new()
	menu.name = "NumberMode"
	menu.text = "⚙"
	menu.flat = true
	menu.tooltip_text = "数字的写法与属性"
	menu.add_theme_color_override("font_color", ui.C_TEXT)
	var popup := menu.get_popup()
	for i in entries.size():
		popup.add_item(str(entries[i][0]), i)
	popup.id_pressed.connect(func(id):
		var entry:Array = entries[id]
		if bool(entry[2]):
			ui._confirm("改成固定数字", "固定数字不能再被任何效果更改。\n确定要改成固定数字吗？", "改成固定数字", entry[1], "FixNumberConfirm")
		else:
			(entry[1] as Callable).call())
	return menu


func new_number_slot(value, effect = null) -> Dictionary:
	if not effect is Dictionary:
		return {"s": "lit", "v": value}
	if not effect.get("effect_numbers") is Array:
		effect["effect_numbers"] = []
	effect.effect_numbers.append({"number": value, "can_change": true, "is_pure_number": true})
	return {"s": "num", "i": effect.effect_numbers.size() - 1}


func number_ref_count(effect:Dictionary, index:int) -> int:
	var text := JSON.stringify(effect)
	return text.count("\"number_index\":" + str(index)) + text.count("\"number_index\":" + str(index) + ".0")


func slot_picker(holder, key, type_name:String, kind:String, kind_key:String, text:String) -> Button:
	var eff = ui._render_effect
	var button := Button.new()
	button.name = "SlotPicker"
	button.text = text
	button.tooltip_text = "点开可以按分类选，也可以搜索；找不到就直接打字回车。"
	if kind == "effect_number_only":
		button.tooltip_text = "新建或复用效果数字"
		button.pressed.connect(func():
			ui._open_search_popup(button, ui.slot_menus.slot_groups(type_name, kind, kind_key, eff),
				func(v): ui.slot_menus.apply_pick(holder, key, v, type_name, eff), false))
		return button
	button.set_drag_forwarding(Callable(), ui._can_drop_on.bind(button), ui._drop_on.bind(button))
	button.pressed.connect(func():
		ui._open_search_popup(button, ui.slot_menus.slot_groups(type_name, kind, kind_key, eff),
			func(v): ui.slot_menus.apply_pick(holder, key, v, type_name, eff), true,
			func(t): ui.slot_menus.apply_typed(holder, key, str(t), type_name, eff),
			func(): return ui.slot_menus.slot_more_groups(type_name, kind_key, eff)))
	return button


func _with_picker(control:Control, holder, key, type_name:String, kind:String, kind_key:String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	row.add_child(control)
	var more := slot_picker(holder, key, type_name, kind, kind_key, "▾")
	more.flat = true
	row.add_child(more)
	return row


func slot_kind(kind_key:String) -> String:
	if kind_key == "":
		return ""
	var parts := kind_key.split(":")
	return ui.maker.param_kind(parts[0], parts[1]) if parts.size() == 2 else ""


func short_text(text:String, limit:int) -> String:
	return text if text.length() <= limit else text.left(limit - 1) + "…"
