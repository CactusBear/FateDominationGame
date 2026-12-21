class_name JsonMakerEffectOptionsPanel
extends RefCounted

## 效果选项列表、前置条件、cost_editor 与 effect_numbers 管理面板（B-06 / B-16 / D9）。

const Shape := preload("res://json_maker/json_style.gd")
const SelectCardsField := preload("res://json_maker/fields/select_cards_field.gd")

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func paint_effect_numbers_box(parent:Node, effect:Dictionary) -> void:
	var nums:Array = effect.get("effect_numbers", []) if effect.get("effect_numbers") is Array else []
	var orphans:Array = []
	for i in nums.size():
		if ui._number_ref_count(effect, i) == 0:
			orphans.append(i)
	var title := "效果数字表（%d 个%s）" % [nums.size(), "，含 %d 个未引用" % orphans.size() if not orphans.is_empty() else ""]
	var fold:VBoxContainer = ui._fold_box(parent, title, false)
	for i in nums.size():
		if not nums[i] is Dictionary:
			continue
		var idx := i
		var nd:Dictionary = nums[i]
		var rc:int = ui._number_ref_count(effect, idx)
		var row := HBoxContainer.new()
		row.add_child(ui._label("#%d" % idx, 13, ui.C_WARN if rc == 0 else ui.C_GOLD2))
		var is_fl = bool(nd.get("is_float", false))
		var s:SpinBox = ui._spin(float(nd.get("number", 0)), is_fl)
		s.custom_minimum_size = Vector2(76, 0)
		s.value_changed.connect(func(v): nd["number"] = float(v) if bool(nd.get("is_float", false)) else int(v); ui._changed())
		row.add_child(s)
		var cb_cc := CheckBox.new()
		cb_cc.text = "可变"
		cb_cc.button_pressed = bool(nd.get("can_change", true))
		cb_cc.toggled.connect(func(on): nd["can_change"] = on; ui._changed())
		row.add_child(cb_cc)
		var cb_fl := CheckBox.new()
		cb_fl.text = "小数"
		cb_fl.button_pressed = is_fl
		cb_fl.toggled.connect(func(on):
			nd["is_float"] = on
			s.step = 0.01 if on else 1.0
			nd["number"] = float(s.value) if on else int(s.value)
			ui._changed())
		row.add_child(cb_fl)
		var cb_pn := CheckBox.new()
		cb_pn.text = "纯数值"
		cb_pn.button_pressed = bool(nd.get("is_pure_number", true))
		cb_pn.toggled.connect(func(on): nd["is_pure_number"] = on; ui._changed())
		row.add_child(cb_pn)
		row.add_child(ui._label("引用:%d" % rc, 12, ui.C_WARN if rc == 0 else ui.HINT))
		fold.add_child(row)
	var bar := HBoxContainer.new()
	var add := Button.new()
	add.text = "＋ 新增效果数字"
	add.pressed.connect(func():
		if not effect.get("effect_numbers") is Array:
			effect["effect_numbers"] = []
		effect.effect_numbers.append({"number": 0, "can_change": true, "is_pure_number": true})
		ui._refresh_scripts())
	bar.add_child(add)
	if not orphans.is_empty():
		var clean := Button.new()
		clean.text = "清理未引用的 %d 个数字" % orphans.size()
		clean.pressed.connect(func(): _prune_orphan_numbers(effect))
		bar.add_child(clean)
	fold.add_child(bar)


func _prune_orphan_numbers(effect:Dictionary) -> void:
	ui._commit()
	var nums:Array = effect.get("effect_numbers", []) if effect.get("effect_numbers") is Array else []
	var remap := {}
	var kept:Array = []
	for i in nums.size():
		if ui._number_ref_count(effect, i) > 0:
			remap[i] = kept.size()
			kept.append(nums[i])
	if kept.size() == nums.size():
		return
	if kept.is_empty():
		effect.erase("effect_numbers")
	else:
		effect["effect_numbers"] = kept
	_remap_number_indices(effect, remap)
	ui._load_effects()
	ui._refresh_all()
	ui._set_status("已清理未引用的效果数字")


func _remap_number_indices(node, remap:Dictionary) -> void:
	if node is Dictionary:
		if node.has("number_index") and node.size() == 1 and remap.has(int(node.number_index)):
			node["number_index"] = int(remap[int(node.number_index)])
			return
		for k in node:
			if k != "effect_numbers":
				_remap_number_indices(node[k], remap)
	elif node is Array:
		for item in node:
			_remap_number_indices(item, remap)


func options_view(view:Dictionary) -> Control:
	var col := VBoxContainer.new()
	var effect:Dictionary = view.effect
	for oi in view.options.size():
		var idx = oi
		var ov:Dictionary = view.options[oi]
		var option:Dictionary = ov.option
		var head := PanelContainer.new()
		head.add_theme_stylebox_override("panel", Shape.new("stack", Color("#77522C")))
		var row := HBoxContainer.new()
		head.add_child(row)
		row.add_child(ui._block_label("选项 " + str(oi + 1)))
		var nm := LineEdit.new()
		nm.text = str(option.get("shown_option_name", ""))
		nm.placeholder_text = "玩家看到的选项文字"
		nm.custom_minimum_size = Vector2(220, 0)
		nm.text_changed.connect(func(v): option["shown_option_name"] = v; ui._changed())
		row.add_child(nm)
		var dup := Button.new()
		dup.text = "复制"
		dup.pressed.connect(func():
			ui._commit()
			effect.options.insert(idx + 1, option.duplicate(true))
			ui._load_effects()
			ui._refresh_scripts())
		row.add_child(dup)
		var del := Button.new()
		del.text = "删掉此项"
		del.pressed.connect(func():
			forget_option_stacks(option)
			effect.options.remove_at(idx)
			view.options.remove_at(idx)
			reindex_option_qty(view.options, idx)
			if effect.options.is_empty():
				effect.erase("options")
				view.lists["funcs"] = []
				effect["funcs"] = []
			ui._refresh_scripts())
		row.add_child(del)
		var connected := VBoxContainer.new()
		connected.add_theme_constant_override("separation", -int(Shape.NOTCH_D))
		connected.add_child(head)
		var body:Control = ui._stack_view(ov.nodes, "option")
		if not ov.nodes.is_empty():
			body.get_child(0).custom_minimum_size.y = 0
		connected.add_child(body)
		col.add_child(connected)
		var settings:VBoxContainer = ui._fold_box(col, "选项的限制", false)
		ui._paint_fields(settings, option, ui._spec_without(ui.maker.item_spec("option"), ["shown_option_name"]))
		requirements_view(col, ov)
	var add := Button.new()
	add.text = "＋ 再加一个选项"
	add.pressed.connect(func():
		var option := {"shown_option_name": "选项" + str(view.options.size() + 1), "funcs": []}
		effect.options.append(option)
		view.options.append({"option": option, "nodes": [], "reqs": []})
		ui._refresh_scripts())
	col.add_child(add)
	return col


func requirements_view(parent:Node, ov:Dictionary) -> void:
	var option:Dictionary = ov.option
	var reqs:Array = option.get("activation_requirements", []) if option.get("activation_requirements") is Array else []
	var fold:VBoxContainer = ui._fold_box(parent, "发动前必须满足（" + str(reqs.size()) + "）", not reqs.is_empty())
	fold.name = "Requirements"
	fold.add_child(ui._hint("最后一块积木算出「是」才能选这一项；做不到时玩家看到下面填的提示。"))
	var spec = ui.maker.item_spec("requirement")
	for ri in reqs.size():
		if not reqs[ri] is Dictionary:
			continue
		var ridx := ri
		while ov.reqs.size() <= ri:
			ov.reqs.append([])
		var head := HBoxContainer.new()
		head.add_child(ui._label("条件 " + str(ri + 1), 14, ui.C_TEXT))
		var del := Button.new()
		del.text = "删掉这条"
		del.pressed.connect(func():
			reqs.remove_at(ridx)
			ov.reqs.remove_at(ridx)
			if reqs.is_empty():
				option.erase("activation_requirements")
			ui._refresh_scripts())
		head.add_child(del)
		fold.add_child(head)
		ui._paint_fields(fold, reqs[ri], spec)
		fold.add_child(ui._stack_view(ov.reqs[ri], "requirement"))
	var add := Button.new()
	add.name = "AddRequirement"
	add.text = "＋ 加一条前置条件"
	add.pressed.connect(func():
		var req = ui.maker.blank_required("requirement")
		req["funcs"] = []
		reqs.append(req)
		option["activation_requirements"] = reqs
		ov.reqs.append([])
		ui._refresh_scripts())
	fold.add_child(add)


func cost_editor(parent:Node, obj:Dictionary, key:String) -> void:
	var cost = obj.get(key, {})
	var menu := OptionButton.new()
	menu.add_item("不花费")
	menu.add_item("魔力")
	for t in ui.maker.types.get("cost_types", []):
		menu.add_item(str(t.shown))
	if not cost is Dictionary or cost.is_empty():
		menu.selected = 0
	elif cost.has("type"):
		var idx := 2
		for t in ui.maker.types.get("cost_types", []):
			if str(t.type) == str(cost.type):
				menu.selected = idx
			idx += 1
	else:
		menu.selected = 1
	menu.item_selected.connect(func(i):
		if i == 0:
			obj.erase(key)
		elif i == 1:
			obj[key] = {"number": 1, "can_change": true, "is_pure_number": true}
		else:
			obj[key] = {"type": str(ui.maker.types.cost_types[i - 2].type), "amount": 1}
		ui._changed()
		ui.call_deferred("_paint_scripts"))
	parent.add_child(menu)
	if cost is Dictionary and cost.has("number"):
		var s:SpinBox = ui._spin(float(cost.number), bool(cost.get("is_float", false)))
		s.value_changed.connect(func(v): cost.number = float(v) if bool(cost.get("is_float", false)) else int(v); ui._changed())
		parent.add_child(s)
		var cb_cc := CheckBox.new()
		cb_cc.text = "可变"
		cb_cc.button_pressed = bool(cost.get("can_change", true))
		cb_cc.toggled.connect(func(on): cost["can_change"] = on; ui._changed())
		parent.add_child(cb_cc)
	elif cost is Dictionary and cost.has("amount"):
		var s:SpinBox = ui._spin(maxf(1.0, float(cost.amount)), false)
		s.min_value = 1
		s.allow_lesser = false
		s.value_changed.connect(func(v): cost.amount = maxi(1, int(v)); ui._changed())
		parent.add_child(s)


func forget_option_stacks(option:Dictionary) -> void:
	for k in ["select_cards", "select_players"]:
		if option.get(k) is Dictionary:
			SelectCardsField.forget(ui, option[k], "")


func reindex_option_qty(nodes_tree, removed_idx:int) -> void:
	if nodes_tree is Dictionary:
		if str(nodes_tree.get("s", "")) == "qty":
			var cur = int(nodes_tree.get("i", 0))
			if cur > removed_idx:
				nodes_tree["i"] = cur - 1
			elif cur == removed_idx:
				nodes_tree["i"] = -1
			return
		for k in nodes_tree:
			if k != "option" and k != "opt":
				reindex_option_qty(nodes_tree[k], removed_idx)
	elif nodes_tree is Array:
		for item in nodes_tree:
			reindex_option_qty(item, removed_idx)
