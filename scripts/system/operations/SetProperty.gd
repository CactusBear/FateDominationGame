class_name SetProperty
extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const Schema = preload("res://scripts/match/replay_state_schema.gd")

#写入任意对象上的属性。与GetProperty成对，不限定卡牌/从者/buff。
#对象或属性不存在时不写，避免把规则写进这个operation。
func exec(object, property:String, value):

	if object == null or property == "":
		return null
	if !_has_property(object, property):
		return null
	if object is BaseHandCard and property == "_is_activating" and value is bool:
		object.set_if_activating(value)
		return object._is_activating
	var before = object.get(property)
	object.set(property, value)
	var after = object.get(property)
	_report(object, property, before, after)
	return object.get(property)


#通用属性写入也是规则写入：必须经变化记录器上报（D52.10）。
#字段不在保存声明时带卡/效果/字段上下文报错，但不中止对局。
func _report(object, property:String, before, after) -> void:
	var owner:String = Schema.declaring_owner(object, property)
	if owner.is_empty():
		ReplayChanges.report_unrecorded(object, property)
		return
	ReplayChanges.track(object, owner + "." + property, before, after)


func _has_property(object, property:String) -> bool:
	if object == null:
		return false
	for info in object.get_property_list():
		if info.get("name", "") == property:
			return true
	return false
