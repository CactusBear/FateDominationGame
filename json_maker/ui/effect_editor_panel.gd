class_name JsonMakerEffectEditorPanel
extends RefCounted

## 效果脚本区主面板：解码/回写、options/funcs 互斥模式、power_query 显隐与内嵌效果编辑。

const Shape := preload("res://json_maker/json_style.gd")

var ui
var opts_panel:JsonMakerEffectOptionsPanel


func _init(owner_ui) -> void:
	ui = owner_ui
	opts_panel = JsonMakerEffectOptionsPanel.new(owner_ui)


func load_effects() -> void:
	ui.effects_view.clear()
	ui.field_stacks.clear()
	var obj = ui._focus_obj()
	if not obj is Dictionary:
		return
	if ui.subpage.current_mode() == "effect":
		add_effect_view(obj, "内嵌效果")
		ui.selected_effect = 0
		return
	for effect in obj.get("effects", []):
		if effect is Dictionary:
			add_effect_view(effect, "")
	ui.selected_effect = 0 if not ui.effects_view.is_empty() else -1


func add_effect_view(effect:Dictionary, owner:String) -> void:
	var view := {"effect": effect, "owner": owner, "lists": {}, "options": []}
	for key in ["funcs", "power_query"]:
		if effect.get(key) is Array:
			view.lists[key] = ui.codec.decode_list(effect[key])
	for option in effect.get("options", []):
		if not option is Dictionary:
			continue
		var ov = {"option": option, "nodes": ui.codec.decode_list(option.get("funcs", [])) if option.get("funcs") is Array else [], "reqs": []}
		for req in option.get("activation_requirements", []):
			if req is Dictionary and req.get("funcs") is Array:
				ov.reqs.append(ui.codec.decode_list(req.funcs))
			else:
				ov.reqs.append([])
		view.options.append(ov)
	ui.effects_view.append(view)


func field_stack(holder:Dictionary, key:String, drop_if_empty := false) -> Array:
	for entry in ui.field_stacks:
		if is_same(entry.holder, holder) and entry.key == key:
			entry["drop_if_empty"] = drop_if_empty
			return entry.nodes
	var nodes:Array = ui.codec.decode_list(holder.get(key, [])) if holder.get(key) is Array else []
	ui.field_stacks.append({"holder": holder, "key": key, "nodes": nodes, "drop_if_empty": drop_if_empty, "effect": ui._render_effect})
	return nodes


func commit() -> void:
	for entry in ui.field_stacks:
		var eff = entry.get("effect")
		if eff is Dictionary:
			_walk_fill(entry.nodes, eff)
		if bool(entry.get("drop_if_empty", false)) and (entry.nodes as Array).is_empty():
			entry.holder.erase(entry.key)
		elif entry.holder.has(entry.key) or not (entry.nodes as Array).is_empty():
			entry.holder[entry.key] = ui.codec.encode_effect_list(entry.nodes)
	for view in ui.effects_view:
		var effect:Dictionary = view.effect
		fill_middle_numbers(view, effect)
		var is_opt_mode:bool = effect.get("options") is Array and not (effect.options as Array).is_empty()
		for key in view.lists:
			if key == "funcs" and is_opt_mode and (view.lists[key] as Array).is_empty():
				effect.erase("funcs")
				continue
			effect[key] = ui.codec.encode_effect_list(view.lists[key])
		for oi in view.options.size():
			var ov:Dictionary = view.options[oi]
			if ov.option.has("funcs") or not (ov.nodes as Array).is_empty():
				ov.option["funcs"] = ui.codec.encode_effect_list(ov.nodes)
			var reqs:Array = ov.option.get("activation_requirements", [])
			for ri in mini(reqs.size(), ov.reqs.size()):
				if reqs[ri] is Dictionary:
					reqs[ri]["funcs"] = ui.codec.encode_effect_list(ov.reqs[ri])


func fill_middle_numbers(view:Dictionary, effect:Dictionary) -> void:
	var lists:Array = view.lists.values()
	for ov in view.options:
		lists.append(ov.nodes)
		lists.append_array(ov.reqs)
	for entry in ui.field_stacks:
		if is_same(entry.get("effect"), effect):
			lists.append(entry.nodes)
	for list in lists:
		_walk_fill(list, effect)


func _walk_fill(value, effect:Dictionary) -> void:
	if value is Array:
		for item in value:
			_walk_fill(item, effect)
	elif value is Dictionary:
		if value.has("params") and value.params is Array:
			var params:Array = value.params
			var last := params.size() - 1
			while last >= 0 and params[last] is Dictionary and str(params[last].get("s", "")) == "omit":
				last -= 1
			for i in last:
				if params[i] is Dictionary and str(params[i].get("s", "")) == "omit" and params[i].has("number_default") and not params[i].get("loop", false):
					params[i] = ui._new_number_slot(params[i].number_default, effect)
		for key in value:
			if key != "extra" and key != "keys":
				_walk_fill(value[key], effect)


func all_nodes_of_current() -> Array:
	var out:Array = []
	for view in ui.effects_view:
		out.append(view.lists)
		for ov in view.options:
			out.append(ov.nodes)
			out.append(ov.reqs)
	for entry in ui.field_stacks:
		out.append(entry.nodes)
	return out


func paint_scripts() -> void:
	ui._clear(ui.script_box)
	if not ui.data is Dictionary:
		ui.script_box.add_child(ui._welcome_card())
		return
	var mode:String = ui.subpage.current_mode()
	var spec = ui._focus_spec()
	var obj = ui._focus_obj()
	if mode == "effect":
		ui.script_box.add_child(ui._label("正在编辑内嵌效果（build_effect.effect_data）", 15, ui.C_GOLD))
		for i in ui.effects_view.size():
			ui.script_box.add_child(_effect_script(i, true))
		return
	var has_effects = (mode == "face") or spec.get("lists", []).any(func(it): return str(it.key) == "effects")
	ui.script_box.add_child(ui._label("正在编辑：" + str(spec.get("shown", "卡")) + " " + ui._owner_name(obj, ""), 15, ui.C_GOLD))
	for i in ui.effects_view.size():
		ui.script_box.add_child(_effect_script(i, false))
	var add := Button.new()
	add.text = "＋ 给「" + ui._owner_name(obj, str(spec.get("shown", "卡"))) + "」加一条效果"
	add.custom_minimum_size = Vector2(0, 40)
	add.visible = has_effects
	add.pressed.connect(add_effect)
	ui.script_box.add_child(add)
	if ui.effects_view.is_empty():
		ui.script_box.add_child(ui._hint("这张牌还没有效果。点上面的按钮加一条，然后从左边拖积木进来。子牌的效果在左边「子牌」里点那张牌再编辑。"))


func add_effect() -> void:
	var obj = ui._focus_obj()
	if not obj is Dictionary:
		return
	if not obj.get("effects") is Array:
		obj["effects"] = []
	var effect = ui.maker.blank_required("effect")
	effect["effect_name"] = "effect_" + str(obj.effects.size() + 1)
	effect["priority"] = 0
	effect["is_pure_passive"] = false
	effect["need_activate"] = true
	effect["is_manual"] = false
	effect["once_per_game"] = false
	effect["source_bound"] = false
	obj.effects.append(effect)
	add_effect_view(effect, "")
	ui._refresh_scripts()


func _effect_script(index:int, embedded:bool) -> Control:
	var view:Dictionary = ui.effects_view[index]
	var effect:Dictionary = view.effect
	ui._render_effect = effect
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	var info := PanelContainer.new()
	info.add_theme_stylebox_override("panel", ui._flat(Color(ui.C_GOLD, 0.08), 3, 8, Color(ui.C_GOLD, 0.35)))
	col.add_child(info)
	var info_col := VBoxContainer.new()
	info.add_child(info_col)
	var title_row := HBoxContainer.new()
	info_col.add_child(title_row)
	var owner := str(view.owner).trim_prefix("/")
	title_row.add_child(ui._label(("【" + owner + "】 ") if owner != "" else "", 13, ui.C_GOLD2))
	var text := LineEdit.new()
	text.placeholder_text = "照抄卡面上这条效果的原文"
	text.text = str(effect.get("shown_effect_name", ""))
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.text_changed.connect(func(v): effect["shown_effect_name"] = v; ui._changed())
	title_row.add_child(text)
	if not embedded:
		var dup := Button.new()
		dup.text = "复制效果"
		dup.pressed.connect(func(): _duplicate_effect(index))
		title_row.add_child(dup)
		var del := Button.new()
		del.text = "删除效果"
		del.pressed.connect(func():
			ui._confirm("删除效果", "确定要删除效果「%s」吗？" % str(effect.get("shown_effect_name", effect.get("effect_name", ""))), "删除", func(): _delete_effect(index)))
		title_row.add_child(del)

	var is_opt_mode:bool = effect.get("options") is Array and not (effect.options as Array).is_empty()
	var mode_row := HBoxContainer.new()
	mode_row.add_child(ui._label("执行模式：", 13, ui.HINT))
	var mode_btn := OptionButton.new()
	mode_btn.add_item("直接执行（funcs）")
	mode_btn.add_item("多选一选项（options）")
	mode_btn.selected = 1 if is_opt_mode else 0
	mode_btn.item_selected.connect(func(mi): _switch_effect_mode(view, mi == 1))
	mode_row.add_child(mode_btn)
	info_col.add_child(mode_row)

	var settings:VBoxContainer = ui._fold_box(info_col, "发动方式与限制", false)
	ui._paint_fields(settings, effect, _spec_for_effect(is_opt_mode))
	opts_panel.paint_effect_numbers_box(info_col, effect)

	var power_only:bool = view.lists.has("power_query") and (effect.get("time_points", []) as Array).is_empty() and (view.lists.get("funcs", []) as Array).is_empty() and not is_opt_mode
	if not power_only:
		col.add_child(_hat_block(effect))
		if is_opt_mode:
			col.add_child(opts_panel.options_view(view))
		else:
			if not view.lists.has("funcs"):
				view.lists["funcs"] = []
			col.add_child(ui._stack_view(view.lists.funcs, "funcs"))

	var supports_pq:bool = ui.subpage.effective_card_kind() in ["situation", "event"]
	if view.lists.has("power_query"):
		if not supports_pq:
			var warn_row := HBoxContainer.new()
			var wl:Label = ui._label("⚠ 当前卡种运行时不会执行威力计算（power_query 仅局势/事件生效）。", 12, ui.C_WARN)
			wl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			warn_row.add_child(wl)
			var clr := Button.new()
			clr.text = "清空威力计算"
			clr.pressed.connect(_delete_power_query.bind(view))
			warn_row.add_child(clr)
			col.add_child(warn_row)
		col.add_child(_power_hat(view))
		col.add_child(ui._stack_view(view.lists.power_query, "power_query"))

	var tools := HBoxContainer.new()
	col.add_child(tools)
	var gen := Button.new()
	gen.name = "GenerateCard"
	gen.text = "生成牌"
	gen.pressed.connect(ui.open_generate.bind(view))
	tools.add_child(gen)
	if not is_opt_mode:
		var to_opt := Button.new()
		to_opt.text = "在下面加选项" if not (view.lists.get("funcs", []) as Array).is_empty() else "改成让玩家选一项"
		to_opt.pressed.connect(func():
			if not (view.lists.get("funcs", []) as Array).is_empty():
				view.lists.funcs.append(ui._new_op("ask_player_option"))
				ui._refresh_scripts()
			else:
				_switch_effect_mode(view, true))
		tools.add_child(to_opt)
	if supports_pq and not view.lists.has("power_query"):
		var add_power := Button.new()
		add_power.text = "＋ 加威力计算"
		add_power.pressed.connect(func():
			view.lists["power_query"] = []
			effect["power_query"] = []
			ui._refresh_scripts())
		tools.add_child(add_power)
	return col


func _spec_for_effect(is_opt_mode:bool) -> Dictionary:
	var base:Dictionary = ui.maker.item_spec("effect").duplicate(true)
	base.fields = base.get("fields", []).filter(func(f):
		var k = str(f.get("key", ""))
		if k in ["shown_effect_name", "time_points"]:
			return false
		if not is_opt_mode and bool(f.get("options_only", false)):
			return false
		return true)
	return base


func _switch_effect_mode(view:Dictionary, to_options:bool) -> void:
	var effect:Dictionary = view.effect
	if to_options:
		var old_nodes:Array = view.lists.get("funcs", [])
		effect.erase("funcs")
		view.lists.erase("funcs")
		var opt := {"shown_option_name": "选项一", "funcs": []}
		effect["options"] = [opt]
		view.options = [{"option": opt, "nodes": old_nodes.duplicate(), "reqs": []}]
	else:
		var carried:Array = view.options[0].nodes.duplicate() if not view.options.is_empty() else []
		for ov in view.options:
			opts_panel.forget_option_stacks(ov.option)
		effect.erase("options")
		for k in ["max_choices", "max_total_uses", "reset_counts_each_round", "consumes_source_resource"]:
			effect.erase(k)
		view.options.clear()
		view.lists["funcs"] = carried
		effect["funcs"] = []
	ui._refresh_scripts()


func _duplicate_effect(index:int) -> void:
	ui._commit()
	var obj = ui._focus_obj()
	if not obj is Dictionary or not obj.get("effects") is Array:
		return
	var copy:Dictionary = (ui.effects_view[index].effect as Dictionary).duplicate(true)
	copy["effect_name"] = str(copy.get("effect_name", "effect")) + "_copy"
	obj.effects.insert(index + 1, copy)
	ui._load_effects()
	ui._refresh_scripts()


func _delete_effect(index:int) -> void:
	var effect:Dictionary = ui.effects_view[index].effect
	for ov in ui.effects_view[index].options:
		opts_panel.forget_option_stacks(ov.option)
	_remove_effect_from(ui._focus_obj(), effect)
	ui.effects_view.remove_at(index)
	ui._refresh_scripts()


func _remove_effect_from(node, effect:Dictionary) -> bool:
	if node is Dictionary:
		for key in node:
			if _remove_effect_from(node[key], effect):
				return true
	elif node is Array:
		for i in node.size():
			if typeof(node[i]) == TYPE_DICTIONARY and is_same(node[i], effect):
				node.remove_at(i)
				return true
			if _remove_effect_from(node[i], effect):
				return true
	return false


func _hat_block(effect:Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Shape.new("hat", Color("#77602C")))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	panel.add_child(row)
	row.add_child(ui._block_label("当"))
	var points:Array = effect.get("time_points", []) if effect.get("time_points") is Array else []
	for i in points.size():
		var idx := i
		var chip := Button.new()
		chip.text = ui.maker.time_point_shown(str(points[i])) + " ✕"
		chip.add_theme_stylebox_override("normal", Shape.new("reporter", ui.SLOT_FILL))
		chip.add_theme_color_override("font_color", ui.C_GOLD2)
		chip.pressed.connect(func():
			points.remove_at(idx)
			effect["time_points"] = points
			ui._refresh_scripts())
		row.add_child(chip)
		if i < points.size() - 1:
			row.add_child(ui._block_label("并且" if bool(effect.get("require_all_time_points", false)) else "或"))
	row.add_child(ui._time_point_button("＋ 时机", func(point_id):
		points.append(point_id)
		effect["time_points"] = points
		ui._refresh_scripts()))
	row.add_child(ui._block_label("时"))
	if points.is_empty():
		row.add_child(ui._block_label("（还没选时机）"))
	return panel


func _power_hat(view:Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Shape.new("hat", Color("#2C7752")))
	var row := HBoxContainer.new()
	panel.add_child(row)
	row.add_child(ui._block_label("计算合计威力时"))
	var del := Button.new()
	del.name = "DeletePowerQuery"
	del.text = "✕"
	del.flat = true
	del.add_theme_color_override("font_color", ui.C_DIM)
	del.pressed.connect(_delete_power_query.bind(view))
	row.add_child(del)
	return panel


func _delete_power_query(view:Dictionary) -> void:
	view.lists.erase("power_query")
	view.effect.erase("power_query")
	ui._refresh_scripts()
