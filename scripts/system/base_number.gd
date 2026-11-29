extends RefCounted
class_name BaseNumber

## 仅格式化显示，不改变数值和类型，也不截断真实小数。
static func display_text(value) -> String:
	if value is BaseNumber:
		value = value.number
	var text := str(value)
	return text.trim_suffix(".0") if value is float else text

func clone_data(_context):
	var cloned = BaseNumber.new(number, can_change, is_pure_number)
	cloned.is_float = is_float
	return cloned


func clone_value(context):
	return clone_data(context)


const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
var number
var is_float:bool
var can_change:bool
var is_pure_number:bool

func _track_number(before, after) -> void:
	ReplayChanges.track(self, "BaseNumber.number", before, after, "number")


func _init(_number, _can_change:bool = true, _is_pure_number:bool = true):
	if _number is int:
		number = _number
		is_float = false
	elif _number is float:
		number = _number
		is_float = true
	can_change = _can_change
	is_pure_number = _is_pure_number


func add(num:BaseNumber) -> BaseNumber:
	if !can_change:
		#show("此数字不可被更改")
		return
	var before = number
	number += num.number
	_track_number(before, number)
	return self
	
func minus(num:BaseNumber) -> BaseNumber:
	if !can_change:
		#show("此数字不可被更改")
		return
	var before = number
	number -= num.number
	_track_number(before, number)
	return self

func multiply(num:BaseNumber) -> BaseNumber:
	if !can_change:
		#show("此数字不可被更改")
		return
	var before = number
	number *= num.number
	_track_number(before, number)
	return self

func divide(num:BaseNumber) -> BaseNumber:
	if !can_change:
		#show("此数字不可被更改")
		return
	var before = number
	number /= num.number
	_track_number(before, number)
	return self

func set_num(num:BaseNumber) -> BaseNumber:
	if !can_change:
		#show("此数字不可被更改")
		return
	var before = number
	number = num.number
	_track_number(before, number)
	return self
