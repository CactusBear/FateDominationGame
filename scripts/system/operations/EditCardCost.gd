class_name EditCardCost
extends RefCounted

const RoundValuesStore = preload("res://scripts/system/round_values.gd")

#改手牌的魔力消耗。与EditCardPower分开：改费用不碰合计威力。
#card留空时取当前激活效果所属的卡；duration缺省为"permanent"，传入"round"时回合末自动还原。
func exec(vary_num:BaseNumber = BaseNumber.new(0), set_num:BaseNumber = null, card:BaseHandCard = null, duration:Variant = "permanent"):

	var target = card
	if target == null:
		var source = GetEffSourceCard.new().exec()
		if source is BaseHandCard:
			target = source
	if target == null:
		return
	var old_cost = (target._cost as BaseNumber).number
	target.edit_cost(vary_num, set_num)
	var new_cost = (target._cost as BaseNumber).number
	RoundValuesStore.record(target, "_cost", old_cost, new_cost, set_num != null, duration, RoundValuesStore.DURATION_PERMANENT)
	if target.has_method("record_modification"):
		target.record_modification("cost", "魔力消耗 %s → %s" % [BaseNumber.display_text(old_cost), BaseNumber.display_text(new_cost)])
	return target._cost
