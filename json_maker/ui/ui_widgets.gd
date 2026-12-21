class_name JsonMakerUiWidgets
extends RefCounted

## UI 通用小工具、搜索选择弹窗与右键菜单。

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func color_of(node:Dictionary) -> Color:
	var op = ui.maker.operation_of(str(node.get("func", "")))
	var cat = ui.maker.category_of(str(op.get("category", "")))
	return Color(str(cat.get("color", "#454A55")))


func shape_of(node:Dictionary, where:Dictionary) -> String:
	var nm = str(node.get("func", ""))
	var spec = ui.maker.block_spec(nm)
	var op = ui.maker.operation_of(nm)
	var inside_slot:bool = where.has("slot_parent")
	var cat = ui.maker.category_of(str(op.get("category", "")))
	var is_reporter:bool = bool(cat.get("reporter", false)) or str(spec.get("shape", "")) in ["reporter", "boolean"]
	if inside_slot or (where.get("palette", false) and is_reporter):
		if str(spec.get("shape", "")) == "boolean" or str(op.get("returns", "")) == "bool":
			return "boolean"
		return "reporter"
	return "stack"


func split_say(say:String) -> Array:
	var out:Array = []
	var cur := ""
	var i := 0
	while i < say.length():
		var ch := say[i]
		if ch == "{":
			if cur != "":
				out.append(cur)
			var end := say.find("}", i)
			if end == -1:
				cur = say.substr(i)
				break
			out.append(say.substr(i, end - i + 1))
			cur = ""
			i = end + 1
			continue
		cur += ch
		i += 1
	if cur != "":
		out.append(cur)
	return out


func param_index(op:Dictionary, pname:String) -> int:
	var params:Array = op.get("params", [])
	for i in params.size():
		if str(params[i].name) == pname:
			return i
	return -1


func block_help_text(node:Dictionary) -> String:
	match str(node.get("t", "")):
		"if":
			return "如果……那么：只有条件成立时，才执行嘴里的积木。"
		"raw":
			if bool(node.get("deprecated_sub_func", false)):
				return "已废弃的 sub_func 写法，游戏规则已不支持，请改用对应操作积木。\n原文：" + JSON.stringify(node.get("v", {}))
			return "编辑器暂时无法识别这一步，会原样保留。\n原文：" + JSON.stringify(node.get("v", {}))
		"slot_only":
			var slot:Dictionary = node.get("slot", {})
			match str(slot.get("s", "")):
				"var": return "结果：相当于变量，可引用前面步骤算出的值。"
				"qty": return "选项选的数量：读取玩家为当前选项填写的数量。"
				_: return "当前这一项：在循环积木里代表正在处理的对象。"
	var nm = str(node.get("func", ""))
	var say = ui.maker.say_of(nm)
	var help = ui.maker.help_of(nm)
	return help if say == "" else say + ("\n" + help if help != "" else "")


func add_block_help_icon(row:Container, node:Dictionary) -> void:
	var tip := block_help_text(node)
	var icon := Button.new()
	icon.name = "BlockHelp"
	icon.text = "ⓘ"
	icon.tooltip_text = tip if tip != "" else "点击查看这块积木的说明。"
	icon.flat = true
	icon.focus_mode = Control.FOCUS_NONE
	icon.mouse_default_cursor_shape = Control.CURSOR_HELP
	icon.custom_minimum_size = Vector2(22, 22)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.add_theme_color_override("font_color", ui.C_GOLD)
	icon.add_theme_color_override("font_hover_color", ui.C_GOLD2)
	icon.add_theme_color_override("font_pressed_color", ui.C_GOLD2)
	icon.add_theme_stylebox_override("hover", flat(Color(0, 0, 0, 0.2), 8, 1))
	icon.pressed.connect(ui._show_help_for.bind(node))
	row.add_child(icon)


func block_label(text:String) -> Label:
	var lab := Label.new()
	lab.text = text
	lab.add_theme_color_override("font_color", ui.C_TEXT)
	lab.add_theme_font_size_override("font_size", 14)
	lab.mouse_filter = Control.MOUSE_FILTER_PASS
	lab.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return lab


func label(text:String, sz := 14, color = null) -> Label:
	var lab := Label.new()
	lab.text = text
	lab.add_theme_font_size_override("font_size", sz)
	lab.add_theme_color_override("font_color", color if color != null else ui.C_TEXT)
	return lab


func hint(text:String) -> Label:
	var lab = label(text, 13, ui.HINT)
	lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return lab


func welcome_card() -> Control:
	return hint("还没打开卡。左边选一张，或者点上面的「新建一张」。")


func fold_box(parent:Node, title:String, open:bool) -> VBoxContainer:
	var button := Button.new()
	button.text = ("▾ " if open else "▸ ") + title
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.flat = true
	button.add_theme_color_override("font_color", ui.C_GOLD)
	parent.add_child(button)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 14)
	parent.add_child(pad)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_child(box)
	pad.visible = open
	button.pressed.connect(func():
		pad.visible = not pad.visible
		button.text = ("▾ " if pad.visible else "▸ ") + title)
	return box


func spin(value:float, allow_float:bool) -> SpinBox:
	var s := SpinBox.new()
	s.allow_greater = true
	s.allow_lesser = true
	s.min_value = -9999
	s.max_value = 9999
	s.step = 0.01 if allow_float else 1.0
	s.value = value
	return s


func spacer(width:int) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(width, 0)
	return c


func flat(color:Color, radius:int, margin:int, border := Color(0, 0, 0, 0)) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(margin)
	if border.a > 0:
		s.border_color = border
		s.set_border_width_all(1)
	return s


func titled_row(title:String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var nm = label(title, 14, ui.C_TEXT)
	nm.custom_minimum_size = Vector2(130, 0)
	row.add_child(nm)
	return row


func clear(node:Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		# 重绘可能由旧控件自己的信号触发，等信号返回后再释放。
		child.queue_free()


func confirm(title:String, text:String, ok_text:String, apply:Callable, dialog_name:String = "") -> void:
	var dialog := ConfirmationDialog.new()
	if dialog_name != "":
		dialog.name = dialog_name
	dialog.title = title
	dialog.dialog_text = text
	dialog.ok_button_text = ok_text
	dialog.confirmed.connect(func(): apply.call(); dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered()


func set_status(text:String) -> void:
	if ui.status == null:
		return
	if ui.dirty and not text.begins_with("⚠"):
		ui.status.text = "⚠ 未保存修改" + (" · " + text if text != "" else "")
		ui.status.add_theme_color_override("font_color", Color("#FFE08A"))
	elif text.begins_with("✓"):
		ui.status.text = text
		ui.status.add_theme_color_override("font_color", Color("#B8F5C8"))
	else:
		ui.status.text = text
		ui.status.add_theme_color_override("font_color", ui.C_TEXT)


# =============== 搜索选择弹窗（tp_popup） ===============

func time_point_groups() -> Array:
	var out:Array = []
	for group in ui.maker.time_point_groups():
		out.append({"shown": group.shown, "items": group.points})
	return out


func time_point_button(text:String, on_pick:Callable) -> Button:
	return search_button(text, time_point_groups, on_pick, true, "点开后可以搜索，时机按分组列出；找不到就直接打字回车。")


func search_button(text:String, groups_fn:Callable, on_pick:Callable, allow_text:bool, tip:String, more := Callable()) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tip
	button.pressed.connect(func(): open_search_popup(button, groups_fn.call(), on_pick, allow_text, Callable(), more))
	return button


func open_search_popup(anchor:Control, groups:Array, on_pick:Callable, allow_text:bool, on_typed := Callable(), more := Callable()) -> void:
	ui.tp_pick = on_pick
	ui.tp_typed = on_typed
	ui.tp_groups = groups.duplicate()
	ui.tp_allow_text = allow_text
	ui.tp_more = more
	ui.tp_extra = []
	ui.tp_more_open = false
	ui.tp_search.text = ""
	ui.tp_search.placeholder_text = "搜索，中文英文都行" + ("；找不到就直接打字回车" if allow_text else "")
	fill_time_point_tree()
	var r := anchor.get_global_rect()
	ui.tp_popup.popup(Rect2i(Vector2i(r.position + Vector2(0, r.size.y)), Vector2i(380, 460)))
	ui.tp_search.grab_focus()


func fill_time_point_tree() -> void:
	ui.tp_tree.clear()
	var root = ui.tp_tree.create_item()
	var raw = ui.tp_search.text.strip_edges()
	var needle = raw.to_lower()
	if ui.tp_allow_text and raw != "":
		var typed = ui.tp_tree.create_item(root)
		typed.set_text(0, "用输入的文字：" + raw)
		typed.set_metadata(0, raw)
		typed.set_meta("typed", true)
		typed.set_custom_color(0, ui.C_GOLD2)
	var fold_idle:bool = needle == "" and ui.tp_groups.size() > 1
	for group in ui.tp_groups:
		_add_candidate_group(root, group, needle, fold_idle and not bool(group.get("open", false)))
	if ui.tp_more.is_valid():
		var more = ui.tp_tree.create_item(root)
		more.set_meta("more", true)
		more.set_custom_color(0, ui.C_GOLD2)
		more.set_text(0, "▾ 收起其他所有字段" if ui.tp_more_open else ("▸ 在其他所有字段里搜索" if needle != "" else "▸ 显示其他所有字段"))
		if ui.tp_more_open:
			for group in ui.tp_extra:
				_add_candidate_group(more, group, needle, false)


func _add_candidate_group(parent_item:TreeItem, group:Dictionary, needle:String, folded:bool) -> void:
	var group_hit := needle != "" and str(group.shown).to_lower().find(needle) != -1
	var points:Array = group.items.filter(func(p): return needle == "" or group_hit or str(p.shown).to_lower().find(needle) != -1 or str(p.id).to_lower().find(needle) != -1)
	if points.is_empty():
		return
	var head = ui.tp_tree.create_item(parent_item)
	head.set_text(0, str(group.shown) + "（" + str(points.size()) + "）")
	head.set_selectable(0, false)
	head.set_custom_color(0, ui.C_GOLD)
	head.collapsed = folded
	for p in points:
		var item = ui.tp_tree.create_item(head)
		var shown := str(p.shown)
		item.set_text(0, (shown + "  " + str(p.id)) if shown != "" and shown != str(p.id) and str(p.id) != "" and ui.tp_allow_text else (shown if shown != "" else str(p.id)))
		item.set_tooltip_text(0, str(p.get("tip", p.id)))
		item.set_metadata(0, p.get("value", str(p.id)))


func on_tp_item_selected() -> void:
	var item = ui.tp_tree.get_selected()
	if item != null and item.has_meta("more"):
		ui.call_deferred("_toggle_more_groups")
	elif item != null and item.is_selectable(0):
		pick_entry(item.get_metadata(0), item.has_meta("typed"))


func toggle_more_groups() -> void:
	if not ui.tp_more.is_valid():
		return
	if not ui.tp_more_open and ui.tp_extra.is_empty():
		ui.tp_extra = _merge_more_groups(ui.tp_more.call())
		if ui.tp_extra.is_empty():
			set_status("没有其他字段了")
			return
	ui.tp_more_open = not ui.tp_more_open
	fill_time_point_tree()
	if ui.tp_more_open:
		var head = ui.tp_tree.get_root().get_first_child() if ui.tp_tree.get_root() else null
		while head != null:
			if head.has_meta("more"):
				var first = head.get_first_child()
				if first != null:
					ui.tp_tree.scroll_to_item(first, true)
				return
			head = head.get_next()


func _merge_more_groups(extra:Array) -> Array:
	var out:Array = []
	for group in extra:
		var items:Array = []
		for it in group.items:
			var value = it.get("value", str(it.id))
			if not ui._find_item(ui.tp_groups, value).is_empty() or not ui._find_item(out, value).is_empty():
				continue
			items.append(it)
		if not items.is_empty():
			out.append({"shown": "其他 · " + str(group.shown), "items": items})
	return out


func pick_first_time_point() -> void:
	var needle = ui.tp_search.text.strip_edges().to_lower()
	var fallback:TreeItem = null
	var head = ui.tp_tree.get_root().get_first_child() if ui.tp_tree.get_root() else null
	while head != null:
		var item = head.get_first_child()
		while item != null:
			if not item.is_selectable(0):
				item = item.get_next()
				continue
			if fallback == null:
				fallback = item
			if item.get_text(0).to_lower().find(needle) != -1 or str(item.get_tooltip_text(0)).to_lower().find(needle) != -1:
				pick_entry(item.get_metadata(0), false)
				return
			item = item.get_next()
		head = head.get_next()
	if ui.tp_allow_text and needle != "":
		pick_entry(ui.tp_search.text.strip_edges(), true)
	elif fallback != null:
		pick_entry(fallback.get_metadata(0), false)


func pick_entry(value, typed:bool) -> void:
	var target = ui.tp_typed if typed and ui.tp_typed.is_valid() else ui.tp_pick
	ui.tp_popup.hide()
	if target.is_valid():
		target.call(value)


# =============== 右键菜单 ===============

func open_context(node:Dictionary, where:Dictionary, at:Vector2) -> void:
	ui.context_target = {"node": node, "where": where}
	ui.context_menu.clear()
	ui.context_menu.add_item("复制", 1)
	ui.context_menu.add_item("删除", 3)
	if node.t == "op" and where.has("list"):
		ui.context_menu.add_separator()
		if int(node.get("var", -1)) >= 0:
			ui.context_menu.add_item("不再保存结果", 4)
		else:
			ui.context_menu.add_item("自动分配结果编号", 5)
		if ui.maker.has_result(node.func):
			ui.context_menu.add_item("写入指定结果…", 8)
		if node.get("cond") == null:
			ui.context_menu.add_item("加一个「仅当」条件", 6)
		else:
			ui.context_menu.add_item("去掉「仅当」条件", 7)
	ui.context_menu.position = Vector2i(at)
	ui.context_menu.popup()


func open_slot_menu(holder, key, effect, at:Vector2, kind_key := "") -> void:
	ui.context_menu.clear()
	ui.context_target = {"slot_holder": holder, "slot_key": key, "effect": effect}
	ui.context_menu.add_item("清空这一格", 11)
	ui.context_menu.add_item("改成效果数字", 12)
	ui.context_menu.add_item("改成引用结果", 13)
	ui.context_menu.add_item("改成「↻ 当前这一项」（循环里用）", 14)
	ui.context_menu.add_item("改成列表 [ ]", 15)
	ui.context_menu.add_item("改成空字典 { }", 16)
	var parts := kind_key.split(":")
	if parts.size() == 2 and key is int:
		var op:Dictionary = ui.maker.operation_of(parts[0])
		if key < op.get("params", []).size() and not op.params[key].required:
			ui.context_target["default_slot"] = ui._omit_for(op, key)
			ui.context_menu.add_item("恢复默认（省略可选参数）", 17)
	ui.context_menu.position = Vector2i(at)
	ui.context_menu.popup()


func context_pressed(id:int) -> void:
	if id >= 11:
		if not ui.context_target.has("slot_holder"):
			return
		var holder = ui.context_target.slot_holder
		var key = ui.context_target.slot_key
		match id:
			11: holder[key] = ui._empty_slot()
			12: holder[key] = ui._new_number_slot(0, ui.context_target.get("effect"))
			13: holder[key] = {"s": "var", "n": 0}
			14: holder[key] = {"s": "lit", "v": null, "loop": true}
			15: holder[key] = ui.slot_menus.as_list(holder[key])
			16: holder[key] = {"s": "lit", "v": {}}
			17: holder[key] = ui.context_target.default_slot
		ui._refresh_scripts()
		return
	if id == 2:
		var zone = ui.context_target.get("paste_zone")
		if ui.clipboard == null or not is_instance_valid(zone):
			return
		var drop:Dictionary = zone.get_meta("drop")
		if ui._accepts(drop, ui.clipboard, {}):
			drop.list.insert(mini(int(drop.index), drop.list.size()), ui._fresh_copy(ui.clipboard))
			ui._refresh_scripts()
		return
	if not ui.context_target.has("node"):
		return
	var node:Dictionary = ui.context_target.node
	var where:Dictionary = ui.context_target.where
	match id:
		1:
			ui.clipboard = ui._fresh_copy(node)
			set_status("已复制积木。右键「把积木拖到这里」可粘贴。")
			return
		3: ui._detach(node, where, {})
		4:
			node.var = -1
			node.erase("tag_var")
		5:
			node.var = int(node.tag_var) if int(node.get("tag_var", -1)) >= 0 else ui.codec.max_var(ui._all_nodes_of_current()) + 1
			set_status("已保存为结果 " + str(node.var) + "。从左边「结果」拖出对应积木，放到要用的地方。")
		6: node.cond = ui._empty_slot()
		7: node.cond = null
		8:
			preload("res://json_maker/ui/result_writer.gd").new().show_dialog(ui, node)
			return
	ui._refresh_scripts()


func init_menus() -> void:
	ui.kind_button.clear()
	for item in ui.maker.file_kinds():
		ui.kind_button.add_item(str(item.shown))
		ui.kind_button.set_item_metadata(ui.kind_button.item_count - 1, str(item.id))
	ui.card_wizard.fill_generate_menus()
	var zedit:LineEdit = ui.get_node("%ZipDirEdit")
	zedit.text = str(ui.maker.global_export("zip_dir", ""))
	zedit.placeholder_text = "exports"
	ui.export_kind_menu.clear()
	for item in ui.maker.export_kinds():
		ui.export_kind_menu.add_item(str(item.shown))
		ui.export_kind_menu.set_item_metadata(ui.export_kind_menu.item_count - 1, str(item.id))


func fill_file_list() -> void:
	ui.file_list.clear()
	for f in ui.files:
		ui.file_list.add_item(str(f.shown))
		ui.file_list.set_item_metadata(ui.file_list.item_count - 1, f.path)
		ui.file_list.set_item_tooltip(ui.file_list.item_count - 1, str(f.path))


func spec_without(spec:Dictionary, skip:Array) -> Dictionary:
	var c := spec.duplicate(true)
	c.fields = c.get("fields", []).filter(func(f): return not skip.has(str(f.key)))
	return c


func owner_name(node, fallback:String) -> String:
	if not node is Dictionary:
		return fallback
	for k in ["shown_master_name", "shown_servant_name", "shown_skill_name", "shown_attack_name", "shown_event_name", "shown_situation_name", "shown_buff_name", "shown_card_name", "shown_thing_name", "shown_effect_name", "area_name", "master_name", "servant_name", "skill_name", "attack_name", "event_name", "situation_name", "buff_name", "card_name", "thing_name", "effect_name"]:
		if node.has(k) and str(node[k]) != "":
			return str(node[k])
	return fallback


func all_effects(node, owner:String, out:Array) -> void:
	if node is Dictionary:
		if node.get("effects") is Array:
			for eff in node.effects:
				if eff is Dictionary:
					out.append({"owner": owner, "effect": eff})
		for key in node:
			if key == "effects":
				continue
			if node[key] is Dictionary or node[key] is Array:
				all_effects(node[key], owner if key in ["specials", "faces"] else (owner + "/" + str(key) if owner != "" else str(key)), out)
	elif node is Array:
		for item in node:
			if item is Dictionary:
				all_effects(item, owner_name(item, owner), out)
