class_name DiscardPlayedCards
extends RefCounted

const ROUTER = preload("res://scripts/system/operation_router.gd")
const CardLifecycle = preload("res://scripts/system/card_lifecycle.gd")


const RETIRE := "retire"
const CLOSE := "close"


func exec(player_id:int = -1, step:String = "all"):
	var id = EffectManager.resolve_player_id(player_id)
	var player_data:Dictionary = GameDataManager.get_player_data(id)
	var cards_arr = player_data["played_cards"] as Array
	var discard = player_data["discard"] as Array
	var frame:Dictionary = EffectManager.execution_context()
	var context:Variant = frame.get("context") if frame.get("ok", false) else null

	# 第4步：保持激活残留牌留场；将已使用的非残留（或已被关闭/已出局的）卡牌级 <每局游戏限一次> 牌移出游戏。
	if step == RETIRE or step == "all":
		for card:BaseHandCard in cards_arr.duplicate():
			if not player_data.is_out and CardLifecycle.stays_as_residue(card):
				continue
			if CardLifecycle.is_once_per_game(card) and CardLifecycle.was_used_this_round(card, id, true):
				CardLifecycle.retire_once_per_game_card(card, cards_arr, id, context)
				if GameProgress.is_game_over:
					return
		CardLifecycle.retire_used_skill_zone_once_per_game(player_data, id, context)
	if step != CLOSE and step != "all":
		return

	# 第5步：关闭其余非残留攻击牌——技能明置回技能区，普通攻击牌暗置进弃牌堆顶。
	# 连锁可能改写牌区或关闭残留牌。按当前场面重新判定，不重试被取消的移出。
	for card:BaseHandCard in cards_arr.duplicate():
		if GameProgress.is_game_over:
			return
		if not cards_arr.has(card) or (not player_data.is_out and CardLifecycle.stays_as_residue(card)):
			continue
		card.set_if_activating(false)
		card.set_closed(false)
		if card is BaseSkill:
			ROUTER.exec_registered("set_card_concealed", [card, false, id])
			cards_arr.erase(card)
			SetLocation.ReplayChanges.track_container(cards_arr)
			ROUTER.exec_registered("add_skill_to_skill_zone", [card, id])
			continue
		if card is BaseAttack:
			ROUTER.exec_registered("set_card_concealed", [card, true, id])
		ROUTER.exec_registered("draw_card_by_card", [card, cards_arr, discard, BaseNumber.new(0)])


#禁止系效果
