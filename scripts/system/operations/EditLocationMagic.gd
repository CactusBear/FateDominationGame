class_name EditLocationMagic
extends RefCounted

const RoundValuesStore = preload("res://scripts/system/round_values.gd")

func exec(location:BaseLocation, set_num:BaseNumber = null, vary_num:BaseNumber = BaseNumber.new(0), duration:Variant = "round"):
	if location == null or not (location._magic is BaseNumber):
		return null
	var printed = location._printed_magic
	if location._magic == printed and printed is BaseNumber:
		location._magic = BaseNumber.new(printed.number)
	var current:BaseNumber = location._magic
	var old_val = current.number
	if set_num != null:
		current.set_num(BaseNumber.new(set_num.number))
	if vary_num != null:
		current.add(vary_num)
	RoundValuesStore.record(location, "_magic", old_val, current.number, set_num != null, duration, RoundValuesStore.DURATION_ROUND)
	return current
