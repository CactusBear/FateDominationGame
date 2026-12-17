extends RefCounted

# 复合 log_filter 结构化构造器（S2 + R4 Top 1，覆盖全部 14 张官卡 32 处复合筛选）：
# - 顶部：type 日志类型下拉（全部 32 种日志类型 + 可清空）；
# - 中部：可增删的附加条件行（actor / target / place / object / tags / round / phase / data.<field>）；
# - 值支持：字面量（文本/整数/布尔/数组） / 变量 self_var / 常用快捷值（actor=-1 当前执行者）；
# - 自动在「纯字典 lit」与「含占位符 dict 槽」之间无损互转。

const TOP_KEYS := [
	["actor", "执行者 (actor)"],
	["target", "目标 (target)"],
	["place", "地点 (place)"],
	["object", "涉及对象 (object)"],
	["tags", "标签 (tags)"],
	["round", "回合数 (round)"],
	["phase", "阶段 (phase)"],
	["data", "扩展字段 (data.*)"]
]


static func summary_of(slot:Dictionary, ui) -> String:
	var model := slot_to_model(slot)
	var t = str(model.get("type", ""))
	var shown_t = t
	if ui != null and ui.maker != null and t != "":
		for g in ui.maker.kind_choice_groups("log_type"):
			for it in g.items:
				if str(it.id) == t:
					shown_t = str(it.shown)
					break
	var extras:Array = model.get("conds", [])
	if t == "" and extras.is_empty():
		return "点击配置日志筛选…"
	if extras.is_empty():
		return shown_t
	return "%s（+%d 条筛选）" % [shown_t if shown_t != "" else "任意日志", extras.size()]


static func open_dialog(ui, slot:Dictionary, holder, on_apply:Callable) -> void:
	var dlg := AcceptDialog.new()
	dlg.title = "配置日志筛选条件（log_filter）"
	dlg.ok_button_text = "应用筛选"
	dlg.size = Vector2i(700, 480)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(660, 380)
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(root)
	dlg.add_child(scroll)

	var model := slot_to_model(slot)
	var log_types:Array = []
	for g in ui.maker.kind_choice_groups("log_type"):
		for it in g.items:
			log_types.append(it)
	var data_fields:Array = []
	for g in ui.maker.kind_choice_groups("log_field"):
		for it in g.items:
			data_fields.append(it)
	var vars:Array = []
	var scope := preload("res://json_maker/ui/result_writer.gd").new().scope_nodes(ui, holder)
	var seen := {}
	for node in scope:
		if is_same(node.params, holder): break
		var n := int(node.var if node.var >= 0 else node.get("tag_var", -1))
		if n >= 0 and not seen.has(n):
			seen[n] = true
			vars.append({"id": n, "shown": "结果 %d · %s" % [n, ui.slot_menus.say_text(node.func)]})

	var type_row := HBoxContainer.new()
	type_row.add_child(ui._label("日志类型 (type)", 13))
	var type_menu := OptionButton.new()
	type_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_menu.add_item("不限类型")
	type_menu.set_item_metadata(0, "")
	var cur_t = str(model.get("type", ""))
	if model.has("type_slot"):
		cur_t = _slot_text(model.type_slot)
	var matched = cur_t == ""
	for it in log_types:
		type_menu.add_item("%s (%s)" % [str(it.shown), str(it.id)])
		type_menu.set_item_metadata(type_menu.item_count - 1, str(it.id))
		if str(it.id) == cur_t:
			type_menu.selected = type_menu.item_count - 1
			matched = true
	if not matched:
		type_menu.add_item(cur_t + "（自定义）")
		type_menu.set_item_metadata(type_menu.item_count - 1, cur_t)
		type_menu.selected = type_menu.item_count - 1
	type_menu.item_selected.connect(func(i):
		if model.has("type_slot") and i == type_menu.item_count - 1: return
		model.erase("type_slot")
		model["type"] = str(type_menu.get_item_metadata(i)))
	type_row.add_child(type_menu)
	root.add_child(type_row)

	root.add_child(ui._hint("执行者 -1 表示当前玩家。可在条件中直接引用前面步骤的结果，查询时按当前值筛选。"))
	var rows := VBoxContainer.new()
	root.add_child(rows)
	var repaint_ref := [Callable()]
	dlg.tree_exiting.connect(func(): repaint_ref.clear())
	repaint_ref[0] = func():
		for c in rows.get_children():
			rows.remove_child(c)
			c.queue_free()
		var conds:Array = model["conds"]
		for i in conds.size():
			_paint_cond_row(ui, rows, conds, i, data_fields, vars, repaint_ref[0])
	repaint_ref[0].call()

	var add_bar := HBoxContainer.new()
	var add_btn := Button.new()
	add_btn.text = "＋ 加一条筛选条件"
	add_btn.pressed.connect(func():
		model["conds"].append({"scope": "actor", "subkey": "", "kind": "lit", "val": -1})
		repaint_ref[0].call())
	add_bar.add_child(add_btn)
	var add_data := Button.new()
	add_data.text = "＋ 加 data 字段条件"
	add_data.pressed.connect(func():
		model["conds"].append({"scope": "data", "subkey": "key", "kind": "lit", "val": ""})
		repaint_ref[0].call())
	add_bar.add_child(add_data)
	root.add_child(add_bar)

	dlg.confirmed.connect(func():
		var new_slot := model_to_slot(model)
		on_apply.call(new_slot)
		dlg.queue_free())
	dlg.canceled.connect(func(): dlg.queue_free())
	ui.add_child(dlg)
	dlg.popup_centered()


static func _paint_cond_row(ui, rows:VBoxContainer, conds:Array, idx:int, data_fields:Array, vars:Array, repaint:Callable) -> void:
	var c:Dictionary = conds[idx]
	var line := HBoxContainer.new()
	var scope_menu := OptionButton.new()
	for pair in TOP_KEYS:
		scope_menu.add_item(pair[1])
		scope_menu.set_item_metadata(scope_menu.item_count - 1, pair[0])
	var cur_scope = str(c.get("scope", "actor"))
	for i in scope_menu.item_count:
		if str(scope_menu.get_item_metadata(i)) == cur_scope:
			scope_menu.selected = i
	scope_menu.item_selected.connect(func(i):
		c["scope"] = str(scope_menu.get_item_metadata(i))
		if c["scope"] == "data" and str(c.get("subkey", "")) == "":
			c["subkey"] = "key"
		repaint.call())
	line.add_child(scope_menu)

	if cur_scope == "data":
		var fk_edit := LineEdit.new()
		fk_edit.placeholder_text = "data 子键"
		fk_edit.text = str(c.get("subkey", ""))
		fk_edit.custom_minimum_size = Vector2(110, 0)
		fk_edit.text_changed.connect(func(t): c["subkey"] = t.strip_edges())
		line.add_child(fk_edit)
		var fk_pick := OptionButton.new()
		fk_pick.add_item("常用…")
		for it in data_fields:
			fk_pick.add_item("%s (%s)" % [str(it.shown), str(it.id)])
			fk_pick.set_item_metadata(fk_pick.item_count - 1, str(it.id))
		fk_pick.item_selected.connect(func(i):
			if i <= 0:
				return
			var fid = str(fk_pick.get_item_metadata(i))
			c["subkey"] = fid
			fk_edit.text = fid
			fk_pick.selected = 0)
		line.add_child(fk_pick)

	var kind_menu := OptionButton.new()
	kind_menu.add_item("定值")
	kind_menu.add_item("变量")
	kind_menu.add_item("多项列表")
	kind_menu.add_item("效果数字")
	kind_menu.add_item("选项数量")
	var kind = str(c.get("kind", "lit"))
	var kinds := ["lit", "var", "list", "num", "qty"]
	if c.has("source") and kind == "structured":
		kind_menu.add_item("嵌套条件")
		kinds.append("structured")
	kind_menu.selected = kinds.find(kind)
	kind_menu.item_selected.connect(func(i):
		if kinds[i] == kind: return
		c["kind"] = kinds[i]
		if i == 1:
			c["val"] = int(vars[0].id) if not vars.is_empty() else 0
		elif i == 2:
			c["val"] = [str(c.get("val", ""))] if not c.get("val") is Array else c["val"]
		elif i >= 3:
			c["val"] = 0
		else:
			c["val"] = -1 if cur_scope == "actor" else ""
		repaint.call())
	line.add_child(kind_menu)

	if kind == "var":
		var vm := OptionButton.new()
		vm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var vn = int(c.get("val", 0))
		var found := false
		for it in vars:
			vm.add_item(str(it.shown))
			vm.set_item_metadata(vm.item_count - 1, int(it.id))
			if int(it.id) == vn:
				vm.selected = vm.item_count - 1
				found = true
		if not found:
			vm.add_item("变量 #%d" % vn)
			vm.set_item_metadata(vm.item_count - 1, vn)
			vm.selected = vm.item_count - 1
		vm.item_selected.connect(func(i): c["val"] = int(vm.get_item_metadata(i)))
		line.add_child(vm)
	elif kind in ["num", "qty"]:
		var index:SpinBox = ui._spin(float(c.val), false)
		index.min_value = 0
		index.allow_lesser = false
		index.prefix = "编号"
		index.value_changed.connect(func(v): c.val = int(v))
		line.add_child(index)
	elif kind == "structured":
		line.add_child(ui._label(_slot_text(c.source), 13))
	elif kind == "list":
		var arr:Array = c.get("val", []) if c.get("val") is Array else []
		var le := LineEdit.new()
		le.placeholder_text = "多项用英文逗号分隔，如 tag1, tag2"
		le.text = ", ".join(arr.map(func(x): return str(x)))
		le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		le.text_changed.connect(func(t):
			var parts:Array = []
			for p in t.split(","):
				var s = p.strip_edges()
				if s != "":
					parts.append(_parse_val(s))
			c["val"] = parts)
		line.add_child(le)
	else:
		var ve := LineEdit.new()
		ve.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ve.placeholder_text = "-1=当前执行者 / 文本 / true / 数字" if cur_scope == "actor" else "文本 / 数字 / true / false"
		ve.text = str(c.get("val", ""))
		ve.text_changed.connect(func(t): c["val"] = _parse_val(t))
		line.add_child(ve)

	var del := Button.new()
	del.text = "删除"
	del.pressed.connect(func():
		conds.remove_at(idx)
		repaint.call())
	line.add_child(del)
	rows.add_child(line)


static func slot_to_model(slot:Dictionary) -> Dictionary:
	var model := {"type": "", "conds": []}
	var s = str(slot.get("s", "lit"))
	if s == "lit":
		var v = slot.get("v")
		if v is String:
			model["type"] = v
		elif v is Dictionary:
			_unpack_dict_to_model(v, model, false)
	elif s == "dict":
		_unpack_dict_to_model(slot.get("entries", {}), model, true)
	return model


static func _unpack_dict_to_model(d:Dictionary, model:Dictionary, is_slots:bool) -> void:
	for k in d:
		var ks := str(k)
		var v = d[k]
		if ks == "type":
			if is_slots and v.s != "lit":
				model["type_slot"] = v
			else:
				model["type"] = str(v.v) if is_slots else str(v)
		elif ks == "data":
			if is_slots and v.s not in ["dict", "lit"]:
				model["conds"].append(_unpack_cond(ks, "", v, true))
				continue
			var sub = v.get("entries", {}) if is_slots and v is Dictionary and str(v.get("s", "")) == "dict" else (v.get("v", {}) if is_slots and v is Dictionary else v)
			if sub is Dictionary:
				for dk in sub:
					model["conds"].append(_unpack_cond("data", str(dk), sub[dk], is_slots and str(v.get("s", "")) == "dict"))
		else:
			model["conds"].append(_unpack_cond(ks, "", v, is_slots))


static func _unpack_cond(scope:String, subkey:String, raw, is_slot:bool) -> Dictionary:
	if is_slot and raw is Dictionary:
		var s = str(raw.get("s", "lit"))
		if s == "var":
			return {"scope": scope, "subkey": subkey, "kind": "var", "val": int(raw.get("n", 0))}
		if s == "block":
			return {"scope": scope, "subkey": subkey, "kind": "var", "val": int(raw.b.var), "source": raw}
		if s in ["num", "qty"]:
			return {"scope": scope, "subkey": subkey, "kind": s, "val": raw.i}
		if s != "lit":
			return {"scope": scope, "subkey": subkey, "kind": "structured", "source": raw}
		var v = raw.get("v")
		if v is Array:
			return {"scope": scope, "subkey": subkey, "kind": "list", "val": v.duplicate()}
		return {"scope": scope, "subkey": subkey, "kind": "lit", "val": v}
	if raw is Dictionary and raw.has("self_var"):
		return {"scope": scope, "subkey": subkey, "kind": "var", "val": int(raw.self_var)}
	if raw is Array:
		return {"scope": scope, "subkey": subkey, "kind": "list", "val": raw.duplicate()}
	return {"scope": scope, "subkey": subkey, "kind": "lit", "val": raw}


static func model_to_slot(model:Dictionary) -> Dictionary:
	var t = str(model.get("type", "")).strip_edges()
	var conds:Array = model.get("conds", [])
	var has_var := model.has("type_slot")
	for c in conds:
		if c.kind not in ["lit", "list"]:
			has_var = true
			break
	if not has_var:
		var d := {}
		if t != "":
			d["type"] = t
		var data_d := {}
		for c in conds:
			var sc = str(c.get("scope", ""))
			if sc == "data":
				var sk = str(c.get("subkey", "")).strip_edges()
				if sk != "":
					data_d[sk] = c.get("val", "")
			elif sc != "":
				d[sc] = c.get("val", "")
		if not data_d.is_empty():
			d["data"] = data_d
		return {"s": "lit", "v": d}
	var entries := {}
	if model.has("type_slot"):
		entries["type"] = model.type_slot
	elif t != "":
		entries["type"] = {"s": "lit", "v": t}
	var data_entries := {}
	for c in conds:
		var sc = str(c.get("scope", ""))
		var cs := _cond_to_slot(c)
		if sc == "data" and c.get("subkey", "") == "":
			entries["data"] = cs
		elif sc == "data":
			var sk = str(c.get("subkey", "")).strip_edges()
			if sk != "":
				data_entries[sk] = cs
		elif sc != "":
			entries[sc] = cs
	if not data_entries.is_empty():
		entries["data"] = {"s": "dict", "entries": data_entries}
	return {"s": "dict", "entries": entries}


static func _cond_to_slot(c:Dictionary) -> Dictionary:
	var kind = str(c.get("kind", "lit"))
	if kind == "structured": return c.source
	if kind in ["num", "qty"]: return {"s": kind, "i": int(c.val)}
	if kind == "var":
		if c.has("source") and c.source.s == "block" and c.source.b.var == c.val:
			return c.source
		return {"s": "var", "n": int(c.get("val", 0))}
	return {"s": "lit", "v": c.get("val", "")}


static func _slot_text(slot:Dictionary) -> String:
	match slot.s:
		"var": return "结果 %d" % slot.n
		"block": return "结果 %d" % slot.b.var
		"num": return "效果数字 %d" % slot.i
		"qty": return "选项数量 %d" % slot.i
		"list": return "[" + ", ".join(slot.items.map(_slot_text)) + "]"
		"dict": return "字典（%d 项）" % slot.entries.size()
	return str(slot.get("v", slot.s))


static func _parse_val(t:String):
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
