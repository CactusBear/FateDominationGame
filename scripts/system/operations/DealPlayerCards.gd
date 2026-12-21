class_name DealPlayerCards
extends RefCounted

#按 GameProgress.card_deal_rules 给一名玩家(重新)发放从者的牌到牌库与技能区。
#换从者时用：从者换了，手里的牌也要跟着换成新从者的。
#发放规则(发哪些区、是否洗牌、是否暗置)全部在 card_deal_rules 数据里，这里只做触发
func exec(player_id:int = -1, context:SessionContext = null) -> Dictionary:
	# 显式传入的来源必须仍然有效；未传时只继承可信执行器已验的原帧，无帧直接交回拒绝。
	var captured:Dictionary = DrawCardFromPlDeckToHand.capture_source(context)
	if not captured.ok:
		return captured
	# 缺省玩家 = 当前效果的触发者，不是全体；没有触发者就拒绝，不静默落到本地玩家。
	var id:int = player_id
	if id == -1:
		if EffectManager.activating_eff == null:
			return {"ok":false, "context":captured.context, "reason":&"missing_player"}
		id = EffectManager.resolve_player_id(-1)
	if id < 0:
		return {"ok":false, "context":captured.context, "reason":&"missing_player"}
	# 发牌的成员/角色来源检查由原入口承担，Dictionary.ok 原样交回执行器。
	return GameProgress.deal_player_cards(id, captured.context)
