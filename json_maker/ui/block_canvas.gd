class_name JsonMakerBlockCanvas
extends RefCounted

## 积木画布核心渲染（选项嘴/变量胶囊/插入线委托给 JsonMakerBlockCanvasAux）。

const Shape := preload("res://json_maker/json_style.gd")

var ui
var aux:JsonMakerBlockCanvasAux


func _init(owner_ui) -> void:
	ui = owner_ui
	aux = JsonMakerBlockCanvasAux.new(owner_ui)


func stack_view(list:Array, context:String) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	for i in list.size():
		col.add_child(_gap(list, i, context))
		col.add_child(render_node(list[i], {"list": list, "index": i, "context": context}))
	col.add_child(_gap(list, list.size(), context, true))
	return col


func _gap(list:Array, index:int, context:String, is_empty := false) -> Control:
	var zone := Panel.new()
	zone.custom_minimum_size = Vector2(160 if is_empty else 200, 30 if is_empty else 8)
	zone.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var s := StyleBoxFlat.new()
	s.bg_color = Color(1, 1, 1, 0.04) if is_empty else Color(0, 0, 0, 0)
	s.set_corner_radius_all(4)
	if is_empty:
		s.border_color = ui.C_GOLD3
		s.set_border_width_all(1)
	zone.add_theme_stylebox_override("panel", s)
	if is_empty:
		var lab:Label = ui._label("把积木拖到这里", 13, ui.HINT)
		lab.position = Vector2(10, 6)
		lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
		zone.add_child(lab)
		zone.tooltip_text = "右键可粘贴剪贴板中的积木"
		zone.gui_input.connect(func(event:InputEvent):
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
				ui.context_target = {"paste_zone": zone}
				ui.context_menu.clear()
				ui.context_menu.add_item("粘贴", 2)
				ui.context_menu.set_item_disabled(0, ui.clipboard == null or not ui._accepts(zone.get_meta("drop"), ui.clipboard, {}))
				ui.context_menu.position = Vector2i(zone.get_global_mouse_position())
				ui.context_menu.popup())
	zone.set_meta("drop", {"kind": "stack", "list": list, "index": index, "context": context})
	if not is_empty:
		zone.set_meta("drop_fn", func(_at:Vector2) -> Dictionary:
			var r := zone.get_global_rect()
			return {"kind": "stack", "list": list, "index": index, "context": context, "marker": Rect2(Vector2(r.position.x, r.get_center().y - 2), Vector2(r.size.x, 4))})
	zone.set_drag_forwarding(Callable(), ui._can_drop_on.bind(zone), ui._drop_on.bind(zone))
	return zone


func render_node(node:Dictionary, where:Dictionary) -> Control:
	match str(node.t):
		"if": return _render_if(node, where)
		"raw": return _render_raw(node, where)
		"slot_only": return _render_slot_value(node.slot)
	return render_op(node, where)


func render_op(node:Dictionary, where:Dictionary) -> Control:
	var op_name = str(node.get("func", ""))
	var op = ui.maker.operation_of(op_name)
	var color:Color = ui._color_of(node)
	var shape:String = ui._shape_of(node, where)
	var spec = ui.maker.block_spec(op_name)
	var containers:Array = ui.codec.container_params.get(op_name, [])
	var opt_positions:Array = ui.codec.option_params.get(op_name, [])
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Shape.new(shape, color))
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	wrap.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	panel.add_child(row)
	var params:Array = node.params
	var used:Dictionary = {}
	for part in ui._split_say(ui.maker.say_of(op_name)):
		if part.begins_with("{"):
			var pname:String = part.substr(1, part.length() - 2)
			var pi:int = ui._param_index(op, pname)
			if pi < 0 or containers.has(pi) or opt_positions.has(pi):
				continue
			while params.size() <= pi:
				params.append(ui._omit_for(op, params.size()))
			used[pi] = true
			row.add_child(ui._slot_widget(params, pi, ui.maker.param_shown(pname), str(op.params[pi].type), op_name + ":" + pname, bool(op.params[pi].required), where))
		elif part.strip_edges() != "":
			row.add_child(ui._block_label(part.strip_edges()))

	var extra:Array = []
	var hidden:Array = spec.get("hide", [])
	var op_params:Array = op.get("params", [])
	for i in maxi(params.size(), op_params.size()):
		if used.has(i) or containers.has(i) or opt_positions.has(i): continue
		if i < op_params.size() and (ui.maker.ops.is_internal_param(op_params[i]) or hidden.has(str(op_params[i].name))): continue
		extra.append(i)
	if not extra.is_empty() and not where.get("palette", false):
		var more_on:bool = node.get("_more", false) or params.size() > op_params.size()
		for i in extra:
			if i < params.size() and params[i] is Dictionary and not (str(params[i].get("s", "")) == "omit" or (str(params[i].get("s", "")) == "lit" and params[i].get("v") == null and not params[i].get("loop", false))):
				more_on = true
		var more := Button.new()
		more.text = "▾" if more_on else "…"
		more.flat = true
		more.add_theme_color_override("font_color", ui.C_GOLD2)
		more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		more.pressed.connect(func(): node["_more"] = not more_on; ui._refresh_scripts())
		row.add_child(more)
		if more_on:
			for i in extra:
				while params.size() <= i:
					params.append(ui._omit_for(op, params.size()))
				var pname := str(op_params[i].name) if i < op_params.size() else "参数" + str(i + 1)
				var ptype := str(op_params[i].type) if i < op_params.size() else ""
				var req:bool = i < op_params.size() and bool(op_params[i].required)
				row.add_child(ui._block_label(ui.maker.param_shown(pname)))
				row.add_child(ui._slot_widget(params, i, ui.maker.param_shown(pname), ptype, op_name + ":" + pname, req, where))
				if op.get("variadic", false) and i >= op_params.size():
					var remove := Button.new()
					remove.text = "移除参数"
					remove.pressed.connect(func():
						params.remove_at(i)
						ui._refresh_scripts())
					row.add_child(remove)
	if op.get("variadic", false) and not where.get("palette", false):
		var add := Button.new()
		add.text = "＋ 参数"
		add.pressed.connect(func():
			while params.size() < op_params.size():
				params.append(ui._omit_for(op, params.size()))
			params.append(ui._empty_slot())
			ui._refresh_scripts())
		row.add_child(add)

	if node.get("cond") is Dictionary and not where.get("palette", false):
		row.add_child(ui._block_label("仅当"))
		row.add_child(ui._slot_widget(node, "cond", "条件", "bool", "", true, where))
	if not where.has("slot_parent") and not where.get("palette", false):
		var tag := aux.result_tag(node)
		if tag != null:
			row.add_child(tag)
	aux.add_delete_button(row, node, where)

	var parent_ctx = str(where.get("context", "script"))
	for ci in containers:
		while params.size() <= ci:
			params.append({"s": "script", "body": []})
		if not params[ci] is Dictionary or str(params[ci].get("s", "")) != "script":
			continue
		if where.get("palette", false):
			var foot_only := PanelContainer.new()
			foot_only.custom_minimum_size = Vector2(120, 16)
			foot_only.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			foot_only.add_theme_stylebox_override("panel", Shape.new("c_bottom", color))
			wrap.add_child(foot_only)
			continue
		_mark_loop_items(node, op, params[ci].body)
		if not opt_positions.is_empty():
			var sub_head := PanelContainer.new()
			sub_head.add_theme_stylebox_override("panel", ui._flat(color, 0, 3))
			sub_head.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			var pname_c = ui.maker.param_shown(str(op_params[ci].name)) if ci < op_params.size() else "执行内容"
			sub_head.add_child(ui._block_label("  " + pname_c))
			wrap.add_child(sub_head)
		var mouth := HBoxContainer.new()
		mouth.add_theme_constant_override("separation", 0)
		var arm := Panel.new()
		arm.custom_minimum_size = Vector2(16, 0)
		arm.add_theme_stylebox_override("panel", ui._flat(color, 0, 0))
		mouth.add_child(arm)
		mouth.add_child(stack_view(params[ci].body, "power_query" if parent_ctx == "power_query" else "script"))
		wrap.add_child(mouth)
		if opt_positions.is_empty():
			var foot := PanelContainer.new()
			foot.custom_minimum_size = Vector2(120, 18)
			foot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			foot.add_theme_stylebox_override("panel", Shape.new("c_bottom", color))
			wrap.add_child(foot)
			aux.wire_insert(foot, wrap, where, null, true)

	if not where.get("palette", false):
		for oi in opt_positions:
			while params.size() <= oi:
				params.append(ui._omit_for(op, params.size()))
			var slot:Dictionary = params[oi]
			if slot.s == "options" or slot.s == "omit" or (slot.s == "lit" and slot.get("v") == null):
				aux.option_mouths(wrap, slot, color)
		if not opt_positions.is_empty():
			var foot := PanelContainer.new()
			foot.custom_minimum_size = Vector2(120, 18)
			foot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			foot.add_theme_stylebox_override("panel", Shape.new("c_bottom", color))
			wrap.add_child(foot)
			aux.wire_insert(foot, wrap, where, null, true)

	ui._add_block_help_icon(row, node)
	aux.wire_block(panel, node, where, wrap, _first_mouth(node, containers))
	wrap.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return wrap


func _mark_loop_items(node:Dictionary, op:Dictionary, body:Array) -> void:
	var fill_name = str(ui.maker.block_spec(str(node.get("func", ""))).get("fill", ""))
	if fill_name == "":
		return
	var fi:int = ui._param_index(op, fill_name)
	var fill := 0
	if fi >= 0 and fi < node.params.size():
		var slot = node.params[fi]
		if slot is Dictionary and str(slot.get("s", "")) == "lit" and (slot.v is int or slot.v is float):
			fill = int(slot.v)
	for child in body:
		if not child is Dictionary or not child.has("params"):
			continue
		for i in child.params.size():
			var slot = child.params[i]
			if not slot is Dictionary: continue
			var s = str(slot.get("s", ""))
			if i == fill and ((s == "lit" and slot.get("v") == null) or s == "omit"):
				slot["loop"] = true
			elif i != fill and (s == "lit" or s == "omit"):
				slot.erase("loop")


func _render_if(node:Dictionary, where:Dictionary) -> Control:
	var color := Color("#77602C")
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	var top := PanelContainer.new()
	top.add_theme_stylebox_override("panel", Shape.new("stack", color))
	wrap.add_child(top)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	top.add_child(row)
	row.add_child(ui._block_label("如果"))
	row.add_child(ui._slot_widget(node, "cond", "条件", "bool", "", true, where))
	row.add_child(ui._block_label("那么"))
	ui._add_block_help_icon(row, node)
	aux.add_delete_button(row, node, where)
	if not where.get("palette", false):
		var mouth := HBoxContainer.new()
		mouth.add_theme_constant_override("separation", 0)
		var arm := Panel.new()
		arm.custom_minimum_size = Vector2(16, 0)
		arm.add_theme_stylebox_override("panel", ui._flat(color, 0, 0))
		mouth.add_child(arm)
		var pctx = str(where.get("context", "script"))
		mouth.add_child(stack_view(node.body, "power_query" if pctx == "power_query" else "script"))
		wrap.add_child(mouth)
	var foot := PanelContainer.new()
	foot.custom_minimum_size = Vector2(120, 18)
	foot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	foot.add_theme_stylebox_override("panel", Shape.new("c_bottom", color))
	wrap.add_child(foot)
	aux.wire_insert(foot, wrap, where, null, true)
	aux.wire_block(top, node, where, wrap, node.body)
	wrap.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return wrap


func _render_raw(node:Dictionary, where:Dictionary) -> Control:
	var is_dep = bool(node.get("deprecated_sub_func", false))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Shape.new("stack", Color("#7A2830") if is_dep else Color("#454A55")))
	var row := HBoxContainer.new()
	panel.add_child(row)
	row.add_child(ui._block_label("⚠ 已废弃 sub_func（请删除并改用操作积木）" if is_dep else "未知积木（原样保留）"))
	ui._add_block_help_icon(row, node)
	aux.add_delete_button(row, node, where)
	panel.tooltip_text = JSON.stringify(node.v)
	aux.wire_block(panel, node, where)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return panel


func _render_slot_value(slot:Dictionary) -> Control:
	var panel := PanelContainer.new()
	var color:Color = ui.LOOP_ITEM_COLOR if slot.get("loop", false) else ui.VAR_COLOR
	panel.add_theme_stylebox_override("panel", Shape.new("reporter", color))
	var text := "结果 " + str(slot.n) if str(slot.s) == "var" else ("选项 " + str(int(slot.i) + 1) + " 选的数量" if str(slot.s) == "qty" else "↻ 当前这一项")
	var node := {"t": "slot_only", "slot": slot}
	var row := HBoxContainer.new()
	row.add_child(ui._block_label(text))
	ui._add_block_help_icon(row, node)
	panel.add_child(row)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return panel


func _first_mouth(node:Dictionary, containers:Array):
	for ci in containers:
		if ci < node.params.size() and node.params[ci] is Dictionary and str(node.params[ci].get("s", "")) == "script":
			return node.params[ci].body
	return null
