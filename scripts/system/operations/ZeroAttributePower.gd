class_name ZeroAttributePower
extends RefCounted

# 在攻击修正阶段归零，返回本次实际抵消的威力。相同属性重复归零不会多扣。
func exec(player_id:int = -1, attributes:Array = []):
	var id := EffectManager.resolve_player_id(player_id)
	if attributes.is_empty() or not GameData.player_data_library.has(id): return 0
	var before := GetPlayerTotalPower.new().exec(id)
	preload("res://scripts/system/power_modifiers.gd").register(id, {"step":2, "attrs":attributes, "set":0})
	return before - GetPlayerTotalPower.new().exec(id)
