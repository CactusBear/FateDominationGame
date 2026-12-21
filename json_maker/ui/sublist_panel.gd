class_name JsonMakerSublistPanel
extends RefCounted

## 子列表渲染（含 map_area.locations 放行、复制/删除确认、COMMAND_SPELLS 数组兼容、
## servant.specials.ATTACKS 内联攻击牌混合编辑）与攻击牌选牌面板（DeckPicker）。

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func paint_sub_list(parent:Node, owner:Dictionary, item:Dictionary, base:Array = []) -> void:
	var key := str(item.key)
	var item_id = str(item.get("item", ""))
	var inline_item = str(item.get("inline_item", ""))
	var raw_val = owner.get(key)
	# D5：COMMAND_SPELLS 兼容旧单字符串读取，修改后统一写数组
	var list:Array = [str(raw_val)] if item_id == "text" and raw_val is String and str(raw_val) != "" else (raw_val if raw_val is Array else [])
	if item_id == "deck_ref":
		_paint_attack_refs(parent, owner, key, item, list, base, inline_item)
		return
	if item_id == "text":
		var fold:VBoxContainer = ui._fold_box(parent, str(item.shown) + "（" + str(list.size()) + "）", false)
		var edit := TextEdit.new()
		edit.custom_minimum_size = Vector2(0, 72)
		edit.text = "\n".join(PackedStringArray(list.map(func(x): return str(x))))
		edit.text_changed.connect(func():
			var lines := Array(edit.text.split("\n", false))
			if lines.is_empty():
				owner.erase(key)
			else:
				owner[key] = lines
			ui._changed())
		fold.add_child(edit)
		fold.add_child(ui._hint("一行一条内部名（写回标准字符串数组）。"))
		return
	var own_page:bool = ui.subpage.has_own_page(item_id)
	var fold:VBoxContainer = ui._fold_box(parent, str(item.shown) + "（" + str(list.size()) + "）", own_page and not list.is_empty())
	var spec = ui.maker.item_spec(item_id)
	for i in list.size():
		if not list[i] is Dictionary:
			continue
		var idx := i
		if own_page:
			var row := HBoxContainer.new()
			fold.add_child(row)
			var nm:Label = ui._label(ui._owner_name(list[i], "第 " + str(i + 1) + " 个"), 14, ui.C_TEXT)
			nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			nm.clip_text = true
			row.add_child(nm)
			var edit_btn := Button.new()
			edit_btn.text = "编辑"
			var target := base.duplicate()
			target.append(key)
			target.append(idx)
			edit_btn.pressed.connect(func(): ui.call_deferred("focus_to", target, item_id))
			row.add_child(edit_btn)
			var dup_btn := Button.new()
			dup_btn.text = "复制"
			dup_btn.pressed.connect(func():
				ui._commit()
				list.insert(idx + 1, (list[idx] as Dictionary).duplicate(true))
				owner[key] = list
				ui._changed()
				ui.call_deferred("_refresh_all"))
			row.add_child(dup_btn)
			var remove := Button.new()
			remove.text = "删掉"
			remove.pressed.connect(func():
				ui._confirm("删除子项", "确定要删除「%s」吗？" % ui._owner_name(list[idx], "这一项"), "删除", func():
					ui._commit()
					list.remove_at(idx)
					ui.call_deferred("focus_to", ui.focus_path, ui.focus_item)))
			row.add_child(remove)
			continue
		var sub:VBoxContainer = ui._fold_box(fold, ui._owner_name(list[i], "第 " + str(i + 1) + " 个"), false)
		ui.card_form.paint_fields(sub, list[i], spec)
		# B-08：放行 location，map_area.locations 可直接增删改席位
		if spec.has("lists"):
			for inner in spec.lists:
				if str(inner.key) == "effects":
					continue
				paint_sub_list(sub, list[i], inner, base + [key, idx])
		var act := HBoxContainer.new()
		var dup2 := Button.new()
		dup2.text = "复制"
		dup2.pressed.connect(func():
			list.insert(idx + 1, (list[idx] as Dictionary).duplicate(true))
			owner[key] = list
			ui._changed()
			ui.call_deferred("_refresh_all"))
		act.add_child(dup2)
		var del := Button.new()
		del.text = "删掉这一个"
		del.pressed.connect(func():
			list.remove_at(idx)
			ui._load_effects()
			ui._changed()
			ui.call_deferred("_refresh_all"))
		act.add_child(del)
		sub.add_child(act)
	var add := Button.new()
	add.text = "＋ 加一个" + str(spec.get("shown", ""))
	add.pressed.connect(func():
		ui._commit()
		list.append(ui.maker.blank_required(item_id))
		owner[key] = list
		ui._changed()
		if own_page:
			var target := base.duplicate()
			target.append(key)
			target.append(list.size() - 1)
			ui.call_deferred("focus_to", target, item_id)
		else:
			ui.call_deferred("_refresh_all"))
	fold.add_child(add)


func _paint_attack_refs(parent:Node, owner:Dictionary, key:String, item:Dictionary, list:Array, base:Array, inline_item:String) -> void:
	var fold:VBoxContainer = ui._fold_box(parent, str(item.shown) + "（" + str(list.size()) + "）", false)
	var counts := {}
	for ref in list:
		if ref is String:
			counts[ref] = int(counts.get(ref, 0)) + 1
	for ref in counts:
		fold.add_child(ui._label(_deck_name(str(ref)) + " × " + str(counts[ref]) + "  [" + str(ref) + "]", 13, ui.C_TEXT))
	if inline_item != "":
		for i in list.size():
			if not list[i] is Dictionary:
				continue
			var idx := i
			var row := HBoxContainer.new()
			var nm:Label = ui._label("内联攻击牌 · " + ui._owner_name(list[i], "第 %d 张" % (i + 1)), 13, ui.C_GOLD2)
			nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(nm)
			var ed := Button.new()
			ed.text = "编辑"
			var target := base + [key, idx]
			ed.pressed.connect(func(): ui.call_deferred("focus_to", target, inline_item))
			row.add_child(ed)
			var del := Button.new()
			del.text = "删掉"
			del.pressed.connect(func():
				ui._commit()
				list.remove_at(idx)
				owner[key] = list
				ui._changed()
				ui.call_deferred("_refresh_all"))
			row.add_child(del)
			fold.add_child(row)
	var bar := HBoxContainer.new()
	var pick := Button.new()
	pick.text = "打开攻击牌选牌面板"
	pick.pressed.connect(_open_deck_picker.bind(owner, key))
	bar.add_child(pick)
	if inline_item != "":
		var add_inline := Button.new()
		add_inline.text = "＋ 加一张内联攻击牌"
		add_inline.pressed.connect(func():
			ui._commit()
			var card = ui.maker.blank_required(inline_item)
			list.append(card)
			owner[key] = list
			ui._changed()
			ui.call_deferred("focus_to", base + [key, list.size() - 1], inline_item))
		bar.add_child(add_inline)
	fold.add_child(bar)


func _deck_entries() -> Array:
	var entries:Array = []
	for file in ui.maker.list_files("attack"):
		var card = ui.maker.read_json(str(file.path))
		if not card is Dictionary:
			continue
		var ref = "special:" + str(card.get("attack_name", ""))
		if ref == "special:":
			continue
		entries.append({"ref": ref, "card": card, "folder": str(file.path).get_base_dir()})
	return entries


func _deck_name(ref:String) -> String:
	for entry in ui.deck_catalog:
		if str(entry.ref) == ref:
			return str(entry.card.get("shown_attack_name", entry.card.get("attack_name", ref)))
	var parts := ref.split(":")
	if parts.size() == 2 and parts[0] != "special" and parts[1].is_valid_int():
		for category in ["basic", "other"]:
			for entry in ui.deck_catalog:
				var card:Dictionary = entry.card
				if (str(card.get("category", "")) == "basic") != (category == "basic"):
					continue
				if parts[0] in card.get("attributes", []) and int(card.get("power", {}).get("number", -1)) == int(parts[1]):
					return str(card.get("shown_attack_name", card.get("attack_name", ref)))
	return "未识别的旧引用"


func _open_deck_picker(owner:Dictionary, key:String) -> void:
	ui.deck_catalog = _deck_entries()
	var dialog := AcceptDialog.new()
	dialog.title = "从现有 data 攻击牌选择牌库"
	dialog.ok_button_text = "关闭"
	dialog.size = Vector2i(720, 650)
	ui.add_child(dialog)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.close_requested.connect(dialog.queue_free)
	var body := VBoxContainer.new()
	body.name = "DeckPickerBody"
	dialog.add_child(body)
	var search_box := LineEdit.new()
	search_box.placeholder_text = "搜索牌名、属性或内部名"
	body.add_child(search_box)
	var summary:Label = ui._label("", 13, ui.C_TEXT)
	body.add_child(summary)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(680, 490)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	var redraw := _redraw_deck_picker.bind(owner, key, rows, summary, search_box)
	search_box.text_changed.connect(func(_text): redraw.call())
	dialog.confirmed.connect(func(): ui._paint_card())
	redraw.call()
	dialog.popup_centered(Vector2i(720, 650))


func _redraw_deck_picker(owner:Dictionary, key:String, rows:VBoxContainer, summary:Label, search_box:LineEdit) -> void:
	var redraw := _redraw_deck_picker.bind(owner, key, rows, summary, search_box)
	if not is_instance_valid(rows):
		return
	ui._clear(rows)
	var list:Array = owner.get(key, []) if owner.get(key) is Array else []
	var counts := {}
	for ref in list:
		if ref is String:
			counts[ref] = int(counts.get(ref, 0)) + 1
	summary.text = "已选 " + str(list.size()) + " 张（可重复）。旧引用保持原样；新选牌按内部名精确引用。"
	for ref in counts:
		var selected := HBoxContainer.new()
		rows.add_child(selected)
		var title:Label = ui._label("已选 · " + _deck_name(str(ref)) + " [" + str(ref) + "] × " + str(counts[ref]), 13, ui.C_TEXT)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		selected.add_child(title)
		var remove := Button.new()
		remove.text = "－ 移除一张"
		remove.pressed.connect(func(): list.erase(ref); owner[key] = list; ui._changed(); redraw.call_deferred())
		selected.add_child(remove)
	rows.add_child(HSeparator.new())
	for entry in ui.deck_catalog:
		var card:Dictionary = entry.card
		var attrs = ", ".join(PackedStringArray(card.get("attributes", [])))
		var nm = str(card.get("shown_attack_name", card.get("attack_name", "")))
		if search_box.text != "" and not (nm + " " + attrs + " " + str(card.get("attack_name", ""))).to_lower().contains(search_box.text.to_lower()):
			continue
		var row := HBoxContainer.new()
		rows.add_child(row)
		row.add_child(ui.card_form.card_thumbnail(str(card.get("attack_card_img", "")), str(entry.folder)))
		var cost = card.get("cost", {})
		var power = card.get("power", {})
		var details:Label = ui._label(nm + "  · " + attrs + "  威力 " + str(power.get("number", "?")) + "  魔力 " + str(cost.get("number", "?")), 13, ui.C_TEXT)
		details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(details)
		var add := Button.new()
		add.text = "＋ 添加（" + str(counts.get(entry.ref, 0)) + "）"
		add.pressed.connect(func(): list.append(entry.ref); owner[key] = list; ui._changed(); redraw.call_deferred())
		row.add_child(add)
