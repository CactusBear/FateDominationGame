class_name JsonMakerSlotStructuredEditors
extends RefCounted

## 复杂结构化空位编辑器：
## - build_card.card_data（B-05，支持未定种类时选模板）；
## - build_effect.effect_data（S2 + B-03，入栈编辑内嵌效果）；
## - log_filter（S2 + R4 Top 1，弹出 LogFilterField 构造器）；
## - dict / Dictionary 空位（B-10 + 言峰绮礼 clone_object({})）；
## - qty 下标选择器（B-06）；
## - edit_card_attributes.set_attributes 哨兵保护（4.3.4）。

const LogFilterField := preload("res://json_maker/fields/log_filter_field.gd")
const DictField := preload("res://json_maker/fields/dict_field.gd")

var ui
var parent_editors


func _init(owner_ui, owner_editors) -> void:
	ui = owner_ui
	parent_editors = owner_editors


func card_data_editor(holder, key, kind_key:String) -> Control:
	var slot:Dictionary = holder[key]
	var card = slot.get("v")
	var type_id := _sibling_value(holder, kind_key, "custom_card_type")
	var kind = ui.maker.custom_card_kind(type_id)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var button := Button.new()
	button.flat = true
	button.add_theme_color_override("font_color", ui.C_TEXT)
	if card is Dictionary:
		var use_kind:String = str(kind) if str(kind) != "" else _guess_card_kind(card)
		var spec = ui.maker.kind_spec(use_kind) if use_kind != "" else {}
		var shown = str(card.get(spec.get("shown_key", ""), ""))
		var ident = str(card.get(spec.get("identity", ""), ""))
		button.text = "✎ " + (shown if shown != "" else (ident if ident != "" else "还没起名的牌"))
	else:
		button.text = "＋ 写一张牌"
	button.tooltip_text = "打开这张牌：卡面、数值、卡图和效果都在那一页写。"
	button.pressed.connect(func():
		var chosen:String = str(kind) if str(kind) != "" else (_guess_card_kind(card) if card is Dictionary else "")
		if chosen != "":
			_open_card_data(holder, key, chosen)
		else:
			_pick_custom_card_kind(func(k): _open_card_data(holder, key, k)))
	row.add_child(button)
	row.add_child(parent_editors.slot_picker(holder, key, "Dictionary", "card_data", kind_key, "▾"))
	return row


func _open_card_data(holder, key, kind:String) -> void:
	if not holder[key].get("v") is Dictionary:
		holder[key] = {"s": "lit", "v": ui.card_wizard.blank_custom_card(kind)}
	var target:Dictionary = holder[key].v
	ui._commit()
	ui.call_deferred("focus_custom_card", target, kind)


func _pick_custom_card_kind(on_pick:Callable) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "选择要编辑的牌种模板"
	dialog.ok_button_text = "打开编辑"
	var menu := OptionButton.new()
	for it in ui.maker.types.get("custom_card_types", []):
		menu.add_item(str(it.shown) + " (" + str(it.kind) + ")")
		menu.set_item_metadata(menu.item_count - 1, str(it.kind))
	dialog.add_child(menu)
	dialog.confirmed.connect(func():
		if menu.selected >= 0:
			on_pick.call(str(menu.get_item_metadata(menu.selected)))
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered(Vector2i(360, 140))


func _guess_card_kind(card:Dictionary) -> String:
	for k in ["attack", "event", "situation", "skill", "upgrade_skill", "buff", "thing", "command_spell"]:
		var sp = ui.maker.item_spec(k)
		var id_key = str(sp.get("identity", ""))
		if id_key != "" and card.has(id_key):
			return k
	return "attack"


func effect_data_editor(holder, key) -> Control:
	var slot:Dictionary = holder[key]
	var eff = slot.get("v")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var button := Button.new()
	button.name = "EditEmbeddedEffect"
	button.flat = true
	button.add_theme_color_override("font_color", ui.C_GOLD2)
	if eff is Dictionary:
		var nm = str(eff.get("shown_effect_name", eff.get("effect_name", "")))
		button.text = "✎ " + (nm if nm != "" else "内嵌效果")
	else:
		button.text = "＋ 编辑内嵌效果"
	button.tooltip_text = "点此入栈完整编辑这条内嵌效果（含时点、效果数字、选项与积木画布）。"
	button.pressed.connect(func():
		if not holder[key].get("v") is Dictionary:
			var blank = ui.maker.blank_required("effect")
			blank["effect_name"] = "embedded_effect"
			blank["priority"] = 0
			holder[key] = {"s": "lit", "v": blank}
		var target:Dictionary = holder[key].v
		ui._commit()
		ui.subpage.call_deferred("enter_embedded_effect", target))
	row.add_child(button)
	row.add_child(parent_editors.slot_picker(holder, key, "Dictionary", "effect_data", "build_effect:effect_data", "▾"))
	return row


func log_filter_editor(holder, key, type_name:String, kind:String, kind_key:String) -> Control:
	var slot:Dictionary = holder[key]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var btn := Button.new()
	btn.name = "LogFilterButton"
	btn.flat = true
	btn.add_theme_color_override("font_color", ui.C_TEXT)
	btn.text = "✎ " + parent_editors.short_text(LogFilterField.summary_of(slot, ui), 34)
	btn.tooltip_text = "点击打开日志筛选构造器（可配日志类型、执行者、标签、data 子字段及变量引用）。"
	btn.pressed.connect(func():
		LogFilterField.open_dialog(ui, holder[key], func(new_slot:Dictionary):
			holder[key] = new_slot
			ui._refresh_scripts()))
	row.add_child(btn)
	row.add_child(parent_editors.slot_picker(holder, key, type_name, kind, kind_key, "▾"))
	return row


func dict_slot_editor(holder, key, type_name:String, kind:String, kind_key:String) -> Control:
	var slot:Dictionary = holder[key]
	var count = (slot.entries as Dictionary).size() if str(slot.s) == "dict" else ((slot.get("v") as Dictionary).size() if slot.get("v") is Dictionary else 0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var btn := Button.new()
	btn.name = "DictSlotButton"
	btn.flat = true
	btn.add_theme_color_override("font_color", ui.C_TEXT)
	btn.text = "✎ 字典 {}" if count == 0 else ("✎ 字典（%d 项）" % count)
	btn.tooltip_text = "点开按可视化键值行编辑字典（支持空字典 {}、标量、数字对象与变量引用）。"
	btn.pressed.connect(func(): _open_dict_slot_dialog(holder, key))
	row.add_child(btn)
	row.add_child(parent_editors.slot_picker(holder, key, type_name, kind, kind_key, "▾"))
	return row


func _open_dict_slot_dialog(holder, key) -> void:
	var slot:Dictionary = holder[key]
	var tmp := {"d": {}}
	if str(slot.s) == "dict":
		for k in slot.entries:
			var es:Dictionary = slot.entries[k]
			tmp.d[k] = {"self_var": int(es.n)} if str(es.get("s", "")) == "var" else es.get("v")
	elif slot.get("v") is Dictionary:
		tmp.d = (slot.v as Dictionary).duplicate(true)
	var dialog := ConfirmationDialog.new()
	dialog.title = "编辑字典参数"
	dialog.ok_button_text = "应用"
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(560, 320)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	dialog.add_child(scroll)
	var editor := DictField.new()
	editor.build(ui, box, tmp, "d", {"key": "dict"})
	dialog.confirmed.connect(func():
		var res:Dictionary = tmp.get("d", {})
		if JsonCodecEncoder.has_placeholder(res):
			var entries := {}
			for k in res:
				var rv = res[k]
				entries[str(k)] = {"s": "var", "n": int(rv.self_var)} if rv is Dictionary and rv.has("self_var") and rv.size() == 1 else {"s": "lit", "v": rv}
			holder[key] = {"s": "dict", "entries": entries}
		else:
			holder[key] = {"s": "lit", "v": res}
		ui._refresh_scripts()
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered(Vector2i(600, 400))


func qty_editor(slot:Dictionary, holder, key, type_name:String, kind:String, kind_key:String) -> Control:
	var cur = int(slot.get("i", 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var menu := MenuButton.new()
	menu.name = "QtyPicker"
	menu.flat = true
	menu.add_theme_color_override("font_color", ui.C_BLOOD2 if cur < 0 else ui.C_GOLD2)
	menu.text = ("⚠ 已删选项" if cur < 0 else "选项 %d 选的数量" % (cur + 1)) + " ▾"
	menu.tooltip_text = "点此切换引用哪一个选项的玩家选择数量。"
	var popup := menu.get_popup()
	var opts := _current_effect_options()
	for i in maxi(opts.size(), cur + 1):
		var lbl := "选项 %d" % (i + 1)
		if i < opts.size():
			var nm = str(opts[i].get("shown_option_name", ""))
			if nm != "":
				lbl += "：" + nm
		popup.add_item(lbl, i)
	popup.id_pressed.connect(func(id):
		slot["i"] = id
		ui._refresh_scripts())
	row.add_child(menu)
	row.add_child(parent_editors.slot_picker(holder, key, type_name, kind, kind_key, "▾"))
	return row


func _current_effect_options() -> Array:
	var eff = ui._render_effect
	if not eff is Dictionary:
		return []
	if eff.get("options") is Array and not (eff.options as Array).is_empty():
		return eff.options
	var found:Array = []
	for view in ui.effects_view:
		if is_same(view.effect, eff):
			_scan_inline_options(view.lists, found)
	return found


func _scan_inline_options(node, out:Array) -> void:
	if node is Dictionary:
		if str(node.get("s", "")) == "options":
			for it in node.get("items", []):
				if it is Dictionary and it.get("opt") is Dictionary:
					out.append(it.opt)
			return
		for k in node:
			if k != "extra" and k != "keys":
				_scan_inline_options(node[k], out)
	elif node is Array:
		for item in node:
			_scan_inline_options(item, out)


func set_attributes_editor(holder, key, value, omitted:bool, type_name:String, kind:String, kind_key:String) -> Control:
	var is_sentinel:bool = omitted or (value is Array and (value as Array).size() == 1 and str(value[0]) == "")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	if is_sentinel:
		var btn := Button.new()
		btn.text = "不替换原属性（默认）"
		btn.flat = true
		btn.add_theme_color_override("font_color", ui.HINT)
		btn.tooltip_text = "默认保持哨兵 [\"\"] 不改动原属性；点一下切换为「替换为指定属性列表」。"
		btn.pressed.connect(func():
			holder[key] = {"s": "lit", "v": []}
			ui._refresh_scripts())
		row.add_child(btn)
	else:
		row.add_child(ui.slot_menus.multi_menu("attributes", value, false, holder, key))
		var reset := Button.new()
		reset.text = "还原为不替换"
		reset.flat = true
		reset.pressed.connect(func():
			holder[key] = {"s": "omit", "d": [""]}
			ui._refresh_scripts())
		row.add_child(reset)
	row.add_child(parent_editors.slot_picker(holder, key, type_name, kind, kind_key, "▾"))
	return row


func _sibling_value(holder, kind_key:String, want:String) -> String:
	var op_name := kind_key.split(":")[0]
	var op = ui.maker.operation_of(op_name)
	if not holder is Array:
		return ""
	for i in op.get("params", []).size():
		if ui.maker.param_kind(op_name, str(op.params[i].name)) == want and i < holder.size():
			var v = holder[i]
			if v is Dictionary and v.has("s"):
				v = v.get("v", v.get("d"))
			return str(v) if v != null else ""
	return ""
