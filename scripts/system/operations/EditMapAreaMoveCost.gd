class_name EditMapAreaMoveCost
extends RefCounted

const RoundValuesStore = preload("res://scripts/system/round_values.gd")

func exec(map_area:BaseMapArea, set_num:BaseNumber = null, vary_num:BaseNumber = null, duration:Variant = "round"):
	if map_area == null:
		return null
	var printed = map_area._printed_move_cost
	if map_area._move_cost == printed and printed is BaseNumber:
		map_area._move_cost = BaseNumber.new(printed.number)
	var current = map_area._move_cost
	if not (current is BaseNumber):
		return null
	var old_val = current.number
	if set_num != null:
		current.set_num(BaseNumber.new(set_num.number))
	if vary_num != null:
		current.add(vary_num)
	RoundValuesStore.record(map_area, "_move_cost", old_val, current.number, set_num != null, duration, RoundValuesStore.DURATION_ROUND)
	return current
