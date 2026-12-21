extends RefCounted

# 「挑玩家」字段编辑器：obj[key] = {"candidates":[积木描述...], "min":N, "max":N}；
# 修复（B-15 + B-23）：
# - 关闭时同步清理 ui.field_stacks 中缓存的积木串；
# - 收紧 min >= 0，max >= -1（-1=不限），且 max >= 0 时保证 min <= max。

const SelectCardsField := preload("res://json_maker/fields/select_cards_field.gd")


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	var toggle := Button.new()
	toggle.name = "SelectPlayersToggle"
	box.add_child(toggle)
	if not obj.get(key) is Dictionary:
		toggle.text = "＋ 让玩家挑目标"
		toggle.pressed.connect(func():
			obj[key] = {"candidates": [], "min": 1, "max": 1}
			ui._refresh_scripts())
		box.add_child(ui._hint("不挑目标时这一项直接生效。"))
		return
	var sp:Dictionary = obj[key]
	toggle.text = "不挑目标了"
	toggle.pressed.connect(func():
		obj.erase(key)
		SelectCardsField.forget(ui, sp, "")
		ui._refresh_scripts())
	var nums := HBoxContainer.new()
	box.add_child(nums)
	nums.add_child(ui._label("最少", 13))
	var lo:SpinBox = ui._spin(maxf(0.0, float(sp.get("min", 1))), false)
	lo.name = "SelectPlayersMin"
	lo.allow_lesser = false
	lo.allow_greater = false
	lo.min_value = 0
	lo.max_value = 99
	var hi:SpinBox = ui._spin(float(sp.get("max", 1)), false)
	hi.name = "SelectPlayersMax"
	hi.allow_lesser = false
	hi.allow_greater = false
	hi.min_value = -1
	hi.max_value = 99
	lo.value_changed.connect(func(v):
		sp["min"] = int(v)
		if hi.value >= 0 and v > hi.value:
			hi.value = v
			sp["max"] = int(v)
		ui._changed())
	hi.value_changed.connect(func(v):
		sp["max"] = int(v)
		if v >= 0 and lo.value > v:
			lo.value = v
			sp["min"] = int(v)
		ui._changed())
	nums.add_child(lo)
	nums.add_child(ui._label("最多", 13))
	nums.add_child(hi)
	nums.add_child(ui._hint("-1 = 不限"))
	box.add_child(ui._label("候选玩家（积木算出玩家编号；最少 > 0 且候选为空时这一项不可选）", 13))
	box.add_child(ui._stack_view(ui.field_stack(sp, "candidates"), "candidates"))
