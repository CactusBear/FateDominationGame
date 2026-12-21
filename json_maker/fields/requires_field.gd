extends RefCounted

# 联机内容依赖（requires: [{category, name|query}]）编辑器（D7）。
# 空数组时删键；每项支持选择目录类别（masters/servants/attacks/events/situations/command_spells）
# 与按精确 name 或查询条件 query 匹配。

const CATEGORIES := [
	["masters", "御主（masters）"],
	["servants", "从者（servants）"],
	["attacks", "攻击牌（attacks）"],
	["events", "事件牌（events）"],
	["situations", "局势牌（situations）"],
	["command_spells", "令咒（command_spells）"]
]


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "RequiresBox"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	_paint(ui, box, obj, key)


func _paint(ui, box:VBoxContainer, obj:Dictionary, key:String) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var list:Array = obj[key] if obj.get(key) is Array else []
	if list.is_empty():
		box.add_child(ui._hint("未声明外部卡包依赖（需要联机大厅校验特定其他卡牌存在时再添加）。"))
	for i in list.size():
		if not list[i] is Dictionary:
			continue
		var idx := i
		var entry:Dictionary = list[i]
		var line := HBoxContainer.new()
		var cat_menu := OptionButton.new()
		var cur_cat = str(entry.get("category", "attacks"))
		for pair in CATEGORIES:
			cat_menu.add_item(pair[1])
			cat_menu.set_item_metadata(cat_menu.item_count - 1, pair[0])
		if not CATEGORIES.any(func(p): return p[0] == cur_cat):
			cat_menu.add_item(cur_cat + "（自定义）")
			cat_menu.set_item_metadata(cat_menu.item_count - 1, cur_cat)
		for ci in cat_menu.item_count:
			if str(cat_menu.get_item_metadata(ci)) == cur_cat:
				cat_menu.selected = ci
		cat_menu.item_selected.connect(func(ci):
			entry["category"] = str(cat_menu.get_item_metadata(ci))
			ui._changed())
		line.add_child(cat_menu)

		var mode_menu := OptionButton.new()
		mode_menu.add_item("按内部名 (name)")
		mode_menu.add_item("按关键词 (query)")
		var is_query:bool = entry.has("query") and not entry.has("name")
		mode_menu.selected = 1 if is_query else 0
		var val_edit := LineEdit.new()
		val_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		val_edit.placeholder_text = "目标内部名或查询词"
		val_edit.text = str(entry.get("query", "")) if is_query else str(entry.get("name", ""))
		mode_menu.item_selected.connect(func(mi):
			var cur_text := val_edit.text.strip_edges()
			entry.erase("name")
			entry.erase("query")
			entry["query" if mi == 1 else "name"] = cur_text
			ui._changed())
		val_edit.text_changed.connect(func(t):
			var k := "query" if mode_menu.selected == 1 else "name"
			entry[k] = t.strip_edges()
			ui._changed())
		line.add_child(mode_menu)
		line.add_child(val_edit)

		var del := Button.new()
		del.text = "删除"
		del.pressed.connect(func():
			list.remove_at(idx)
			if list.is_empty():
				obj.erase(key)
			ui._changed()
			_paint(ui, box, obj, key))
		line.add_child(del)
		box.add_child(line)

	var add := Button.new()
	add.name = "RequiresAdd"
	add.text = "＋ 添加依赖项"
	add.pressed.connect(func():
		if not obj.get(key) is Array:
			obj[key] = []
		obj[key].append({"category": "attacks", "name": ""})
		ui._changed()
		_paint(ui, box, obj, key))
	box.add_child(add)
