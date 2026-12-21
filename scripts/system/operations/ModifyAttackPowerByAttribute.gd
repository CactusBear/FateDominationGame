class_name ModifyAttackPowerByAttribute
extends RefCounted

# 先登记筛选条件，再按当前激活攻击求值。最低门槛读取基本威力修正后的值。
func exec(required_attributes:Array, power_delta:BaseNumber = BaseNumber.new(0), player_id:int = -1, attack = null, exclude_attack = null, required_category:String = "", min_power:int = -1, basic:bool = false):
	var id := EffectManager.resolve_player_id(player_id)
	if power_delta == null or power_delta.number == 0: return
	if attack != null and (not attack is BaseHandCard or not CardCountsPower.new().exec(attack, id)): return
	preload("res://scripts/system/power_modifiers.gd").register(id, {
		"step":1 if basic else 2, "attrs":required_attributes, "add":power_delta.number,
		"target":attack, "exclude":exclude_attack, "category":required_category, "minimum":min_power})
