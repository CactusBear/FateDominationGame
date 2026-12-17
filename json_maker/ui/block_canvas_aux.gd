class_name JsonMakerBlockCanvasAux
extends RefCounted

## 积木画布辅助：选项嘴渲染、结果变量胶囊（含展开数组）、删除按钮与插入线绑定。

const Shape := preload("res://json_maker/json_style.gd")

var ui
var canvas:
	get: return ui.block_canvas


func _init(owner_ui) -> void:
	ui = owner_ui


func option_mouths(wrap:VBoxContainer, slot:Dictionary, color:Color) -> void:
	for oi in slot.get("items", []).size():
		var idx = oi
		var item:Dictionary = slot.items[oi]
		var head := PanelContainer.new()
		head.add_theme_stylebox_override("panel", ui._flat(color, 0, 4))
		head.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var row := HBoxContainer.new()
		head.add_child(row)
		row.add_child(ui._block_label("  选项 " + str(oi + 1)))
		var nm := LineEdit.new()
		nm.text = str(item.opt.get("shown_option_name", ""))
		nm.placeholder_text = "玩家看到的选项文字"
		nm.custom_minimum_size = Vector2(200, 0)
		nm.text_changed.connect(func(v): item.opt["shown_option_name"] = v; ui._changed())
		row.add_child(nm)
		var dup := Button.new()
		dup.text = "复制"
		dup.flat = true
		dup.pressed.connect(func():
			slot.items.insert(idx + 1, item.duplicate(true))
			ui._refresh_scripts())
		row.add_child(dup)
		var del := Button.new()
		del.text = "✕"
		del.flat = true
		del.tooltip_text = "删掉这一项"
		del.add_theme_color_override("font_color", ui.C_DIM)
		del.pressed.connect(func():
			ui.effect_panel.opts_panel.forget_option_stacks(item.opt)
			slot.items.remove_at(idx)
			ui.effect_panel.opts_panel.reindex_option_qty(slot.items, idx)
			ui._refresh_scripts())
		row.add_child(del)
		wrap.add_child(head)
		var mouth := HBoxContainer.new()
		mouth.add_theme_constant_override("separation", 0)
		var arm := Panel.new()
		arm.custom_minimum_size = Vector2(16, 0)
		arm.add_theme_stylebox_override("panel", ui._flat(color, 0, 0))
		mouth.add_child(arm)
		mouth.add_child(canvas.stack_view(item.body, "option"))
		wrap.add_child(mouth)
		var settings:VBoxContainer = ui._fold_box(wrap, "这一项的限制", false)
		ui._paint_fields(settings, item.opt, ui._spec_without(ui.maker.item_spec("option"), ["shown_option_name"]))
		if not item.has("reqs"):
			item["reqs"] = []
		ui.effect_panel.opts_panel.requirements_view(wrap, {"option": item.opt, "reqs": item.reqs})
	var add_row := HBoxContainer.new()
	var arm2 := Panel.new()
	arm2.custom_minimum_size = Vector2(16, 0)
	arm2.add_theme_stylebox_override("panel", ui._flat(color, 0, 0))
	add_row.add_child(arm2)
	var add := Button.new()
	add.name = "AddOption"
	add.text = "＋ 再加一个选项"
	add.pressed.connect(func():
		if slot.s != "options":
			slot.clear()
			slot.merge({"s": "options", "items": []})
		slot.items.append({"opt": {"shown_option_name": "选项" + str(slot.items.size() + 1)}, "keys": ["shown_option_name", "funcs"], "body": [], "reqs": []})
		ui._refresh_scripts())
	add_row.add_child(add)
	wrap.add_child(add_row)


func result_tag(node:Dictionary) -> Control:
	var n = int(node.get("var", -1))
	if n < 0:
		if node.t == "op" and not ui.maker.has_result(str(node.get("func", ""))):
			return null
		if int(node.get("tag_var", -1)) < 0:
			node["tag_var"] = ui.codec.max_var(ui._all_nodes_of_current()) + 1
		n = int(node.tag_var)
	var tag := PanelContainer.new()
	tag.name = "ResultTag"
	tag.add_theme_stylebox_override("panel", Shape.new("reporter", ui.VAR_COLOR))
	var tag_label:Label = ui._block_label("结果 " + str(n))
	tag_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_child(tag_label)
	tag.mouse_filter = Control.MOUSE_FILTER_STOP
	tag.mouse_default_cursor_shape = Control.CURSOR_DRAG
	tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tag.tooltip_text = "「结果」相当于变量：记住这一步算出的值，供后面的步骤引用。" + ("" if int(node.get("var", -1)) >= 0 else "\n没有地方用它时不会写进 JSON。")
	var slot := {"s": "var", "n": n}
	tag.set_drag_forwarding(func(_p): return ui._begin_drag({"new": {"kind": "var_ref", "slot": slot}}, tag), Callable(), Callable())
	var ret = ui.maker.result_of(str(node.get("func", ""))) if node.t == "op" else ""
	if node.t != "op" or not (ret == "Array" or ret.begins_with("Array[")):
		return tag
	var expanded := VBoxContainer.new()
	var heading := HBoxContainer.new()
	expanded.add_child(heading)
	heading.add_child(tag)
	var toggle := Button.new()
	var count = int(node.get("array_items", 0))
	toggle.text = "收起" if count > 0 else "展开数组"
	toggle.pressed.connect(func(): node["array_items"] = 0 if count > 0 else 1; ui._refresh_scripts())
	heading.add_child(toggle)
	for index in count:
		var item := PanelContainer.new()
		item.name = "ArrayItemTag_" + str(index)
		item.add_theme_stylebox_override("panel", Shape.new("reporter", ui.VAR_COLOR))
		var item_label:Label = ui._block_label("第 " + str(index + 1) + " 项")
		item_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_child(item_label)
		item.mouse_default_cursor_shape = Control.CURSOR_DRAG
		item.set_drag_forwarding(func(_p): return ui._begin_drag({"new": {"kind": "array_item", "variable": n, "index": index}}, item), Callable(), Callable())
		expanded.add_child(item)
	if count > 0:
		var add := Button.new()
		add.text = "＋ 下一项"
		add.pressed.connect(func(): node["array_items"] = count + 1; ui._refresh_scripts())
		expanded.add_child(add)
	return expanded


func add_delete_button(row:Container, node:Dictionary, where:Dictionary) -> void:
	if where.get("palette", false) or not (where.has("list") or where.has("slot_parent")):
		return
	var del := Button.new()
	del.name = "DeleteBlock"
	del.text = "✕"
	del.flat = true
	del.tooltip_text = "删除这块积木"
	del.focus_mode = Control.FOCUS_NONE
	del.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		del.add_theme_color_override(c, ui.C_DIM)
	del.add_theme_stylebox_override("hover", ui._flat(Color(0, 0, 0, 0.25), 8, 2))
	del.add_theme_stylebox_override("pressed", ui._flat(Color(0, 0, 0, 0.35), 8, 2))
	del.pressed.connect(func():
		ui._detach(node, where, {})
		ui._refresh_scripts()
		ui._set_status("已删掉一块积木"))
	row.add_child(del)


func wire_block(panel:Control, node:Dictionary, where:Dictionary, block:Control = null, mouth = null) -> void:
	if where.get("palette", false):
		return
	panel.set_meta("block", node)
	var drag = func(_p): return ui._begin_drag({"node": node, "from": where}, panel)
	if not wire_insert(panel, block if block != null else panel, where, mouth, false, drag):
		panel.set_drag_forwarding(drag, Callable(), Callable())
	panel.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed:
			if ev.button_index == MOUSE_BUTTON_LEFT:
				ui._show_help_for(node)
			elif ev.button_index == MOUSE_BUTTON_RIGHT:
				ui._open_context(node, where, panel.get_global_mouse_position()))


func wire_insert(target:Control, block:Control, where:Dictionary, mouth, is_foot:bool, drag := Callable()) -> bool:
	if where.has("list"):
		var ctx = str(where.get("context", "funcs"))
		target.set_meta("drop_fn", func(at:Vector2) -> Dictionary:
			var index := int(where.index)
			if is_foot:
				return {"kind": "stack", "list": where.list, "index": index + 1, "context": ctx, "marker": _line_below(block)}
			if at.y < target.size.y * 0.5:
				return {"kind": "stack", "list": where.list, "index": index, "context": ctx, "marker": _line_above(block)}
			if mouth is Array:
				return {"kind": "stack", "list": mouth, "index": 0, "context": ctx, "marker": _line_below(target, 16.0)}
			return {"kind": "stack", "list": where.list, "index": index + 1, "context": ctx, "marker": _line_below(block)})
	elif where.has("slot_parent"):
		target.set_meta("drop", {"kind": "slot", "holder": where.slot_parent, "key": where.slot_key, "type": ""})
	else:
		return false
	target.set_drag_forwarding(drag, ui._can_drop_on.bind(target), ui._drop_on.bind(target))
	return true


func _line_above(c:Control) -> Rect2:
	var r := c.get_global_rect()
	return Rect2(r.position + Vector2(0, -2), Vector2(maxf(r.size.x, 160), 4))


func _line_below(c:Control, indent := 0.0) -> Rect2:
	var r := c.get_global_rect()
	return Rect2(Vector2(r.position.x + indent, r.end.y - 2), Vector2(maxf(r.size.x - indent, 160), 4))
