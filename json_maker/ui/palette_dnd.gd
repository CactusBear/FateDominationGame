class_name JsonMakerPaletteDnd
extends RefCounted

## 左侧积木箱（执行/取值双标签 + 分类栏 + 搜索 + 拖放）及积木实例工厂：
## - 对齐 json_maker.tscn 真实节点：%ActionTab / %ValueTab / %CategoryBar / %PaletteBox / %PaletteScroll / %Search / %PaletteHint；
## - 隐藏 pay_magic 等运行期内部操作，忽略 context 等内部默认参；
## - 拖放严格区分 funcs 与 power_query 上下文（power_query 仅允许 BoardPowerQuery.supports_descriptor）。

var ui
const Shape := preload("res://json_maker/json_style.gd")


func _init(owner_ui) -> void:
	ui = owner_ui


func set_palette_section(section_id:String) -> void:
	ui.palette_section = section_id
	ui.palette_hint.text = "执行：放进效果顺序，完成一项操作。" if section_id == "action" else "取值：算出一个值，供其他积木引用。"
	for tab in [ui.action_tab, ui.value_tab]:
		var selected:bool = (tab == ui.action_tab) == (section_id == "action")
		tab.add_theme_stylebox_override("normal", ui._flat(ui.C_GOLD3 if selected else ui.C_PANEL, 4, 6, ui.C_GOLD if selected else ui.C_GOLD3))
		tab.add_theme_color_override("font_color", ui.C_GOLD2 if selected else ui.C_DIM)
	rebuild_categories()
	fill_palette()


func rebuild_categories() -> void:
	ui._clear(ui.category_bar)
	var is_val:bool = ui.palette_section == "value"
	var first := ""
	for cat in ui.maker.categories():
		if bool(cat.get("reporter", false)) != is_val:
			continue
		var cid := str(cat.id)
		if first == "":
			first = cid
		var btn := Button.new()
		btn.text = str(cat.shown)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var active:bool = ui.palette_cat_id == cid
		btn.add_theme_stylebox_override("normal", ui._flat(Color(str(cat.get("color", "#454A55"))) if active else ui.C_PANEL, 3, 5))
		btn.pressed.connect(func():
			ui.palette_cat_id = cid
			rebuild_categories()
			fill_palette())
		ui.category_bar.add_child(btn)
	if ui.palette_cat_id == "" or not ui.maker.categories().any(func(c): return str(c.id) == ui.palette_cat_id and bool(c.get("reporter", false)) == is_val):
		ui.palette_cat_id = first


func fill_palette() -> void:
	ui._clear(ui.palette_box)
	var needle:String = ui.search.text.strip_edges().to_lower()
	var is_val:bool = ui.palette_section == "value"
	if needle == "" and ui.palette_cat_id == "control" and not is_val:
		ui.palette_box.add_child(_palette_block({"kind": "if"}, {"t": "if", "cond": ui._empty_slot(), "body": []}))
	if needle == "" and is_val and ui.palette_cat_id == "var":
		ui.palette_box.add_child(_palette_block({"kind": "var_ref", "slot": {"s": "var", "n": 0}}, {"t": "slot_only", "slot": {"s": "var", "n": 0}}))
		ui.palette_box.add_child(_palette_block({"kind": "var_ref", "slot": {"s": "qty", "i": 0}}, {"t": "slot_only", "slot": {"s": "qty", "i": 0}}))
		ui.palette_box.add_child(_palette_block({"kind": "var_ref", "slot": {"s": "lit", "v": null, "loop": true}}, {"t": "slot_only", "slot": {"s": "lit", "v": null, "loop": true}}))
	for op in ui.maker.operations:
		var fn := str(op.func_name)
		if ui.maker.is_hidden_op(fn):
			continue
		var cat:Dictionary = ui.maker.category_of(str(op.category))
		if needle == "":
			if bool(cat.get("reporter", false)) != is_val:
				continue
			if ui.palette_cat_id != "" and str(op.category) != ui.palette_cat_id:
				continue
		else:
			var hay:String = (fn + " " + ui.maker.say_of(fn) + " " + ui.maker.help_of(fn)).to_lower()
			if hay.find(needle) == -1:
				continue
		ui.palette_box.add_child(_palette_block({"kind": "op", "func": fn}, new_op(fn)))


func _palette_block(payload_new:Dictionary, preview_node:Dictionary) -> Control:
	var ctrl:Control = ui.block_canvas.render_node(preview_node, {"palette": true})
	ctrl.set_drag_forwarding(func(_p): return begin_drag({"new": payload_new}, ctrl), Callable(), Callable())
	ctrl.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			ui._show_help_for(preview_node))
	return ctrl


func palette_slot_widget(label:String, _type_name:String = "", _kind_key:String = "") -> Control:
	var p := PanelContainer.new()
	p.name = "PaletteSlot"
	p.add_theme_stylebox_override("panel", Shape.new("reporter", ui.SLOT_FILL_SOFT))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lbl:Label = ui._label(label if label != "" else "…", 12, ui.C_DIM)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(lbl)
	return p


# =============== 积木工厂 ===============

func node_from_palette(spec:Dictionary) -> Dictionary:
	match str(spec.get("kind", "")):
		"if":
			return {"t": "if", "cond": ui._empty_slot(), "body": []}
		"var_ref":
			return {"t": "slot_only", "slot": (spec.slot as Dictionary).duplicate(true)}
		"array_item":
			var n := new_op("get_card_by_index_fr_arr")
			n.params[0] = {"s": "var", "n": int(spec.variable)}
			n.params[1] = {"s": "lit", "v": int(spec.index)}
			return n
		_:
			return new_op(str(spec.func))


func new_op(func_name:String) -> Dictionary:
	var op:Dictionary = ui.maker.operation_of(func_name)
	var params:Array = []
	var containers:Array = ui.codec.container_params.get(func_name, [])
	var opt_pos:Array = ui.codec.option_params.get(func_name, [])
	var op_params:Array = op.get("params", [])
	for i in op_params.size():
		if containers.has(i):
			params.append({"s": "script", "body": []})
		elif opt_pos.has(i) and bool(op_params[i].required):
			params.append({"s": "options", "items": []})
		elif bool(op_params[i].required):
			params.append(ui._empty_slot())
		else:
			params.append(omit_for(op, i))
	return {"t": "op", "func": func_name, "params": params, "var": -1, "cond": null, "extra": {}, "keys": []}


func omit_for(op:Dictionary, index:int) -> Dictionary:
	var params:Array = op.get("params", [])
	if index >= params.size():
		return {"s": "omit", "d": null}
	var p:Dictionary = params[index]
	var slot := {"s": "omit", "d": p.get("default")}
	if slot.d is Dictionary and slot.d.get("_base_number", false):
		slot["number_default"] = slot.d.number
	elif str(p.get("type", "")) == "BaseNumber" and (p.get("default") is int or p.get("default") is float):
		slot["number_default"] = p.get("default")
	return slot


func fresh_copy(node:Dictionary) -> Dictionary:
	var copy := node.duplicate(true)
	_strip_var_marks(copy)
	return copy


func _strip_var_marks(value) -> void:
	if value is Dictionary:
		if value.has("tag_var"):
			value.erase("tag_var")
		if value.has("t") and value.has("var"):
			value["var"] = -1
		for k in value:
			_strip_var_marks(value[k])
	elif value is Array:
		for item in value:
			_strip_var_marks(item)


# =============== 拖放 ===============

func begin_drag(payload:Dictionary, source:Control) -> Variant:
	var preview := source.duplicate(0) as Control
	preview.modulate = Color(1, 1, 1, 0.8)
	ui.set_drag_preview(preview)
	return payload


func drop_of(target:Control, at:Vector2) -> Dictionary:
	if target.has_meta("drop_fn"):
		return (target.get_meta("drop_fn") as Callable).call(at)
	if target.has_meta("drop"):
		return target.get_meta("drop")
	return {}


func clear_drop_hint() -> void:
	if ui.drop_marker:
		ui.drop_marker.visible = false
	if is_instance_valid(ui.hover_target):
		ui.hover_target.modulate = Color(1, 1, 1)
	ui.hover_target = null


func show_drop_hint(target:Control, drop:Dictionary) -> void:
	clear_drop_hint()
	if drop.has("marker"):
		var r:Rect2 = drop.marker
		ui.drop_marker.position = r.position
		ui.drop_marker.size = r.size
		ui.drop_marker.visible = true
	else:
		target.modulate = Color(1.0, 0.95, 0.6)
		ui.hover_target = target


func resolve_drop(target:Control, at:Vector2, payload) -> Dictionary:
	if not payload is Dictionary:
		return {}
	var node = payload_node(payload)
	if node == null:
		return {}
	var global := target.get_global_transform() * at
	var c:Node = target
	while c is Control and c != ui.script_box:
		if c.has_meta("drop") or c.has_meta("drop_fn"):
			var local := (c as Control).get_global_transform().affine_inverse() * global
			var drop := drop_of(c, local)
			if accepts(drop, node, payload):
				return {"target": c, "drop": drop}
		c = c.get_parent()
	if target.name == "SlotPicker":
		var parent := target.get_parent()
		while parent is Control and parent != ui.script_box:
			if parent.has_meta("drop") and str(parent.get_meta("drop").get("kind", "")) == "slot":
				if (parent as Control).get_global_rect().grow(6).has_point(global) and accepts(parent.get_meta("drop"), node, payload):
					return {"target": parent, "drop": parent.get_meta("drop")}
				break
			parent = parent.get_parent()
	return {}


func accepts(drop:Dictionary, node:Dictionary, payload:Dictionary) -> bool:
	if drop.is_empty():
		return false
	var ctx := str(drop.get("context", ""))
	if node.t == "op":
		var fn := str(node.get("func", ""))
		if ctx == "power_query" and not ui.maker.is_power_query_op(fn):
			return false
		if ctx != "power_query" and ui.maker.is_power_only_op(fn):
			return false
		if ui.maker.block_spec(fn).get("event_root_only", false):
			if ui.subpage.effective_card_kind() != "event" or not drop.has("list"):
				return false
			if not ui.effects_view.any(func(v): return is_same(v.lists.get("power_query"), drop.list)):
				return false
	if drop.kind == "stack":
		return node.t != "slot_only" and not (payload.has("node") and _contains_list(payload.node, drop.list))
	if node.t == "op":
		var want := str(drop.get("type", ""))
		var ret:String = ui.maker.result_of(str(node.get("func", "")))
		if ret == "none" or not ui.maker.type_fits(want, ret):
			return false
	return (node.t == "slot_only" or node.t == "op") and not (payload.has("node") and _contains_holder(payload.node, drop.holder))


func can_drop_on(at:Vector2, payload, target:Control) -> bool:
	var found := resolve_drop(target, at, payload)
	if found.is_empty():
		clear_drop_hint()
		return false
	show_drop_hint(found.target, found.drop)
	return true


func drop_on(at:Vector2, payload, target:Control) -> void:
	clear_drop_hint()
	var found := resolve_drop(target, at, payload)
	if found.is_empty():
		return
	var drop:Dictionary = found.drop
	var node = payload_node(payload)
	var index := 0
	if drop.kind == "stack":
		index = mini(int(drop.index), drop.list.size())
		if payload.has("node") and payload.from.has("list") and is_same(payload.from.list, drop.list) and int(payload.from.index) < index:
			index -= 1
	if payload.has("node"):
		detach(payload.node, payload.from)
	if drop.kind == "stack":
		drop.list.insert(mini(index, drop.list.size()), node)
	else:
		if node.t == "slot_only":
			drop.holder[drop.key] = node.slot.duplicate(true)
		else:
			drop.holder[drop.key] = {"s": "block", "b": node}
	ui._refresh_scripts()
	ui._show_help_for(node)


func payload_node(payload:Dictionary):
	if payload.has("new"):
		return node_from_palette(payload.new)
	if payload.has("node"):
		return payload.node
	return null


func detach(node:Dictionary, from:Dictionary) -> void:
	if from.has("list"):
		var list:Array = from.list
		for i in list.size():
			if is_same(list[i], node):
				list.remove_at(i)
				return
	elif from.has("slot_parent"):
		from.slot_parent[from.slot_key] = ui._empty_slot()


func palette_can_drop(_at:Vector2, payload) -> bool:
	clear_drop_hint()
	return payload is Dictionary and payload.has("node")


func palette_drop(_at:Vector2, payload) -> void:
	detach(payload.node, payload.from)
	ui._refresh_scripts()
	ui._set_status("已删掉一块积木")


func _contains_list(node, list:Array) -> bool:
	if node is Dictionary:
		for key in node:
			var v = node[key]
			if (v is Array and is_same(v, list)) or _contains_list(v, list):
				return true
	elif node is Array:
		for item in node:
			if _contains_list(item, list):
				return true
	return false


func _contains_holder(node, holder) -> bool:
	if is_same(node, holder):
		return true
	if node is Dictionary:
		for key in node:
			if typeof(node[key]) in [TYPE_DICTIONARY, TYPE_ARRAY] and _contains_holder(node[key], holder):
				return true
	elif node is Array:
		for item in node:
			if typeof(item) in [TYPE_DICTIONARY, TYPE_ARRAY] and _contains_holder(item, holder):
				return true
	return false
