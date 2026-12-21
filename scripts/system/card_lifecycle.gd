class_name CardLifecycle
extends RefCounted

const ROUTER = preload("res://scripts/system/operation_router.gd")

# 卡牌级 <每局游戏限一次> 词条名：复用已纳入回放/存档的 BaseCard._keywords，不新增存档字段。
const ONCE_PER_GAME_KEYWORD := "once_per_game"


static func is_residue(card) -> bool:
	if not card is BaseCard:
		return false
	for eff in (card as BaseCard)._effects:
		if eff is BaseEffect and eff._is_residue:
			return true
	return false


static func stays_as_residue(card) -> bool:
	return card is BaseHandCard and is_residue(card) and not card._is_closed and not card._is_concealed


static func is_once_per_game(card) -> bool:
	return card is BaseCard and (card as BaseCard).has_keyword(ONCE_PER_GAME_KEYWORD)


# 判断卡牌本回合是否已被“使用”（明置打出/加入攻击/被关闭/主动发动能力）。
# 仅暗置打出且整回合从未翻开、未关闭、未主动发动能力的攻击牌不算“被使用”，按常规暗置进弃牌堆。
static func was_used_this_round(card, player_id:int, in_played:bool = true) -> bool:
	if not card is BaseCard:
		return false
	if in_played and card is BaseHandCard:
		var hc := card as BaseHandCard
		if hc._is_activating or hc._is_closed or not hc._is_concealed:
			return true
	var entries:Array = GameLog.query({"actor": player_id}, 0)
	for entry in entries:
		var kind:String = str(entry.get("type", ""))
		var obj = entry.get("object")
		var data:Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
		if kind == "play" and obj == card and not bool(data.get("concealed", false)):
			return true
		if kind == "add_to_attack" and obj == card and not bool(data.get("concealed", false)):
			return true
		if kind == "time_point" and obj == card and (entry.get("tags", []) as Array).has(TimePoints.CARD_CLOSED):
			return true
		if kind == "effect" and obj is BaseEffect:
			var eff := obj as BaseEffect
			var owner = eff.from.get_ref() if eff.from is WeakRef else eff.from
			if owner == card and not eff._is_pure_passive:
				return true
	return false


static func out_of_game_zone_for(card:BaseCard, player_data:Dictionary) -> Dictionary:
	var out_of_game = player_data.get("out_of_game")
	if not out_of_game is Dictionary:
		return {"ok": false, "zone": null}
	var key:String = "others"
	if card is BaseSkill:
		key = "skills"
	elif card is BaseAttack:
		key = "attacks"
	var target = out_of_game.get(key)
	if not target is Array:
		return {"ok": false, "zone": null}
	return {"ok": true, "zone": target}


# 将卡牌级 <每局游戏限一次> 牌从 from_arr 移入对应的 out_of_game 子区。
# 不注销效果（允许“从游戏外找回”类效果回收后继续工作）；通过 draw_card_by_card 自动走 BEFORE_CARD_REMOVE/CARD_REMOVED 与回放记账。
static func retire_once_per_game_card(card:BaseCard, from_arr:Array, player_id:int, context:Variant = null) -> bool:
	if card == null or from_arr == null or not from_arr.has(card):
		return false
	var player_data:Dictionary = GameDataManager.find_player_data(player_id)
	if player_data.is_empty():
		return false
	var resolved_zone:Dictionary = out_of_game_zone_for(card, player_data)
	if not resolved_zone.get("ok", false):
		return false
	var target_zone:Array = resolved_zone.zone
	# 先执行搬运，确认真正进入游戏外区后再清状态；若被 BEFORE_CARD_REMOVE 取消，保留原暗置/关闭/激活状态。
	ROUTER.exec_registered("draw_card_by_card", [card, from_arr, target_zone], context)
	var moved:bool = not from_arr.has(card) and target_zone.has(card)
	if not moved:
		return false
	if card is BaseHandCard:
		(card as BaseHandCard).set_if_activating(false)
		(card as BaseHandCard).set_closed(false)
	card.set_concealed(false)
	return true


# 回合结束第4步补扫技能区：将在技能区主动发动过能力或本回合打出后中途被关闭送回技能区的
# 非残留 <每局游戏限一次> 技能牌移出游戏。
static func retire_used_skill_zone_once_per_game(player_data:Dictionary, player_id:int, context:Variant = null) -> int:
	var zones:Array = []
	for key in ["servant_skills", "master_skills"]:
		if player_data.get(key) is Array:
			zones.append(player_data[key])
	var side = player_data.get("side")
	if side is Dictionary and side.get("skills") is Array:
		zones.append(side["skills"])
	var retired:int = 0
	for zone:Array in zones:
		for card in zone.duplicate():
			if not card is BaseSkill:
				continue
			if not is_once_per_game(card) or is_residue(card):
				continue
			if not was_used_this_round(card, player_id, false):
				continue
			if retire_once_per_game_card(card, zone, player_id, context):
				retired += 1
	return retired
