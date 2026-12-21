class_name RestrictAbilities
extends RefCounted

# 只登记禁令；选择目标、获取来源和发动窗口均由调用方组合。
# aura_same_battlefield=true 时登记为“与 aura_player_id 处于同一战场的对手”的动态光环禁令。
func exec(players:Array, phase_mids:Array, source:BaseHandCard = null, expire_round:bool = true, expire_source:bool = true, aura_same_battlefield:bool = false, aura_player_id:int = -1) -> bool:
	if source == null: source = GetEffSourceCard.new().exec()
	var aura_owner:int = EffectManager.resolve_player_id(aura_player_id) if aura_same_battlefield else -1
	return AbilityRestrictions.register(players, phase_mids, source, expire_round, expire_source, aura_owner)
