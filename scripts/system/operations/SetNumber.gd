class_name SetNumber
extends RefCounted

func exec(target:BaseNumber, value) -> BaseNumber:
	if target == null:
		return null
	if value is BaseNumber:
		value = value.number
	if not (value is int or value is float):
		return null
	return target.set_num(BaseNumber.new(value))
