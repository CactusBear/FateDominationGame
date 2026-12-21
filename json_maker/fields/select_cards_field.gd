extends RefCounted

# 选项的「挑牌」字段：option.select_cards = {candidates:[积木串], mandatory_candidates:[积木串，可选], min, max(-1=不限)}。
# 规则（D5）：统一走动态 candidates 积木；当删除全部候选积木时删除 candidates 键而非留空数组 []，避免短路旧静态分支。


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	if not obj.get(key) is Dictionary:
		var add := Button.new()
		add.name = "SelectCardsAdd"
		add.text = "＋ 让玩家挑牌"
		add.pressed.connect(func():
			obj[key] = {"candidates": [], "min": 1, "max": 1}
			ui._refresh_scripts())
		box.add_child(add)
		return
	var spec:Dictionary = obj[key]
	var off := Button.new()
	off.name = "SelectCardsRemove"
	off.text = "不挑牌了"
	off.pressed.connect(func():
		obj.erase(key)
		forget(ui, spec, "")
		ui._refresh_scripts())
	box.add_child(off)

	var counts := HBoxContainer.new()
	box.add_child(counts)
	counts.add_child(ui._label("最少张", 13, ui.HINT))
	var lo:SpinBox = ui._spin(maxf(0.0, float(spec.get("min", 1))), false)
	lo.name = "SelectCardsMin"
	lo.min_value = 0
	lo.allow_lesser = false
	var hi:SpinBox = ui._spin(float(spec.get("max", 1)), false)
	hi.name = "SelectCardsMax"
	hi.min_value = -1
	hi.allow_lesser = false
	lo.value_changed.connect(func(v):
		spec["min"] = int(v)
		if hi.value >= 0 and v > hi.value:
			hi.value = v
			spec["max"] = int(v)
		ui._changed())
	hi.value_changed.connect(func(v):
		spec["max"] = int(v)
		if v >= 0 and lo.value > v:
			lo.value = v
			spec["min"] = int(v)
		ui._changed())
	counts.add_child(lo)
	counts.add_child(ui._label("最多张（-1 不限）", 13, ui.HINT))
	counts.add_child(hi)

	box.add_child(ui._hint("候选牌：一串积木，最后一块给出的列表就是能挑的牌（删空则省略 candidates 键）。"))
	box.add_child(ui._stack_view(ui.field_stack(spec, "candidates", true), "requirement"))

	var has_mandatory:bool = spec.has("mandatory_candidates")
	var toggle := CheckBox.new()
	toggle.name = "SelectCardsMandatory"
	toggle.text = "必须选中的牌（可选）"
	toggle.button_pressed = has_mandatory
	toggle.toggled.connect(func(on):
		if on:
			spec["mandatory_candidates"] = []
		else:
			spec.erase("mandatory_candidates")
			forget(ui, spec, "mandatory_candidates")
		ui._refresh_scripts())
	box.add_child(toggle)
	if has_mandatory:
		box.add_child(ui._stack_view(ui.field_stack(spec, "mandatory_candidates", true), "requirement"))


static func forget(ui, holder:Dictionary, key:String) -> void:
	for i in range(ui.field_stacks.size() - 1, -1, -1):
		var entry:Dictionary = ui.field_stacks[i]
		if is_same(entry.holder, holder) and (key == "" or entry.key == key):
			ui.field_stacks.remove_at(i)
