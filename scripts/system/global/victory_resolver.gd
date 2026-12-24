class_name VictoryResolver
extends RefCounted


# 终局取最高战果，并列时使用当局规则绑定的战区决胜。
func exec(battle_result:Dictionary = {}) -> Array:
	var active_ids:Array = GameDataManager.get_active_player_ids()
	if active_ids.is_empty():
		return []

	#效果可以直接判定某玩家获胜(victory_override)，此时跳过战果比较，
	#直接以所有被覆盖为胜利的玩家作为结果(可能同时存在多个)
	var overridden_winners:Array = []
	for id in active_ids:
		var player_data = GameDataManager.get_player_data(id) as Dictionary
		if player_data.get("victory_override", false):
			overridden_winners.append(id)
	#只判定胜者；is_victory 由 GameProgress.end_game 统一写入（与 EndGame 同一条路径）。
	if !overridden_winners.is_empty():
		return overridden_winners

	var highest_score = null
	var winners:Array = []
	for id in active_ids:
		var player_data = GameDataManager.get_player_data(id) as Dictionary
		var score = (player_data["score"] as BaseNumber).number
		if highest_score == null or score > highest_score:
			highest_score = score
			winners = [id]
		elif score == highest_score:
			winners.append(id)

	if winners.size() > 1:
		winners = _resolve_tie(winners, battle_result)

	return winners


# 交集只有一人时其获胜，否则全员判负。
func _resolve_tie(tied_ids:Array, battle_result:Dictionary) -> Array:
	var winners_by_area:Dictionary = battle_result.get("winners_by_area", {})
	for area in MapData.areas:
		if area._area_id != GameProgress.victory_tiebreak_area_id: continue
		var area_winners: Array = winners_by_area.get(area._area_name, [])
		var decisive := tied_ids.filter(func(id): return area_winners.has(id))
		return decisive if decisive.size() == 1 else []
	return []
