class_name EditCardPower
extends RefCounted

const RoundValuesStore = preload("res://scripts/system/round_values.gd")

#修改指定卡牌的威力。卡已打出时，玩家当前的力量总和也跟着变。
#duration缺省为"permanent"，传入"round"时回合末由RoundValues.restore()还原。
func exec(card:BaseHandCard, vary_num:BaseNumber = BaseNumber.new(0), set_num:BaseNumber = null, player_id:int = -1, context:Variant = null, duration:Variant = "permanent"):

	var source_context:SessionContext = PowerSources.current_context(context)
	if source_context == null:
		return
	if card == null:
		return
	var id = EffectManager.resolve_player_id(player_id)
	var member_data:Dictionary = GameDataManager.find_player_data(id)
	if member_data.is_empty():
		return
	#改威力前先记下这张牌原本贡献了多少，改完按同一判定入口重新贡献一次，
	#这样set_num整体改写和暗置牌不计威力两种情况都能算对
	var counts_power = CardCountsPower.new()
	var counted:bool = counts_power.exec(card, id)
	var old_power = (card._power as BaseNumber).number
	card.edit_power(vary_num, set_num)
	var new_power = (card._power as BaseNumber).number
	RoundValuesStore.record(card, "_power", old_power, new_power, set_num != null, duration, RoundValuesStore.DURATION_PERMANENT, id)
	if card.has_method("record_modification"):
		card.record_modification("power", "威力 %s → %s" % [BaseNumber.display_text(old_power), BaseNumber.display_text(new_power)])
	#按来源记账：这张牌只要还计入合计威力，这笔改动就算在它的来源头上
	PowerSources.record(id, "card_power", new_power - old_power, card, source_context)
	if !counted:
		return
	var player_data:Dictionary = GameDataManager.get_player_data(id)
	var pl_power = player_data["power"] as BaseNumber
	pl_power.add(BaseNumber.new(new_power - old_power))
