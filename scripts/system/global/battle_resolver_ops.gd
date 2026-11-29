extends RefCounted


#处理需要战斗胜利才能拿战果的战场
static func resolve_battle_area(resolver, area:BaseMapArea, player_ids:Array, result:Dictionary) -> bool:
	if not resolver._battle_is_current(result):
		return false
	var effective_ids:Array = []
	var excluded_ids:Array = []
	var buffs_checker = PlayerBuffsHaveEffect.new()
	for id in player_ids:
		if not resolver._battle_is_current(result):
			return false
		var excluded:bool = buffs_checker.exec(ExcludedFromBattleWinEffect.EFFECT_NAME, id)
		if not resolver._battle_is_current(result):
			return false
		if excluded:
			excluded_ids.append(id)
			continue
		effective_ids.append(id)
	var override:Dictionary = area._battle_override
	var override_winners:Array = []
	for id in override.get("winners", []):
		if not resolver._battle_is_current(result):
			return false
		if player_ids.has(id):
			override_winners.append(id)
	if str(override.get("mode", "")) == "losers_only":
		effective_ids = excluded_ids

	if effective_ids.is_empty() and override_winners.is_empty():
		result["draw_areas"].append(area._area_name)
		if not resolver._record_battle(area, player_ids, [], result):
			return false
		var event_score:int = 0
		for event:BaseEvent in area._events:
			if not resolver._battle_is_current(result):
				return false
			event_score += (event._score as BaseNumber).number
		var competition_score:int = (area._score as BaseNumber).number if player_ids.size() >= 2 else 0
		result["details_by_area"][area._area_name] = {
			"players": player_ids.duplicate(), "effective_players": [],
			"powers": {}, "winners": [], "is_draw": true, "highest_power": 0,
			"event_score": event_score, "competition_score": competition_score,
			"total_score": event_score + competition_score, "score_gained": {}
		}
		return true

	var highest_power = null
	var winners:Array = []
	var powers:Dictionary = {}
	for id in effective_ids:
		if not resolver._battle_is_current(result):
			return false
		var pw:Dictionary = GetPlayerTotalPower.breakdown(id)
		if not resolver._battle_is_current(result):
			return false
		var power:int = int(pw["total"])
		powers[id] = pw
		if highest_power == null or power > highest_power:
			highest_power = power
			winners = [id]
		elif power == highest_power:
			winners.append(id)
	match str(override.get("mode", "")):
		"replace":
			winners = override_winners.duplicate()
		"add":
			for id in override_winners:
				if not resolver._battle_is_current(result):
					return false
				if !winners.has(id):
					winners.append(id)
	if winners.is_empty():
		result["draw_areas"].append(area._area_name)

	if not resolver._record_battle(area, player_ids, winners, result, powers):
		return false

	var total_score:int = 0
	for event:BaseEvent in area._events:
		if not resolver._battle_is_current(result):
			return false
		total_score += (event._score as BaseNumber).number
	var has_opponent:bool = player_ids.size() >= 2
	if has_opponent:
		total_score += (area._score as BaseNumber).number

	if winners.size() == 1:
		var winner_id:int = winners[0]
		var rep_id:int = GameDataManager.represented_id(winner_id)
		if not resolver._award_score(total_score, rep_id, result):
			return false
		TimePointChecker.dynamic_time_point([TimePoints.BATTLE_WIN], rep_id, null, resolver._context)
		if not resolver._battle_is_current(result):
			return false
		result["winners_by_area"][area._area_name] = [winner_id]
	elif winners.size() > 1:
		var split_score:int = ceili(float(total_score) / winners.size())
		for winner_id in winners:
			if not resolver._battle_is_current(result):
				return false
			var rep_id:int = GameDataManager.represented_id(winner_id)
			if not resolver._award_score(split_score, rep_id, result):
				return false
			TimePointChecker.dynamic_time_point([TimePoints.BATTLE_WIN], rep_id, null, resolver._context)
			if not resolver._battle_is_current(result):
				return false
		result["winners_by_area"][area._area_name] = winners
	result["details_by_area"][area._area_name] = {
		"players": player_ids.duplicate(),
		"effective_players": effective_ids.duplicate(),
		"powers": powers.duplicate(),
		"winners": winners.duplicate(),
		"is_draw": winners.size() > 1,
		"highest_power": highest_power if highest_power != null else 0,
		"event_score": total_score - ((area._score as BaseNumber).number if has_opponent else 0),
		"competition_score": (area._score as BaseNumber).number if has_opponent else 0,
		"total_score": total_score,
		"score_gained": {}
	}

	for id in player_ids:
		if not resolver._battle_is_current(result):
			return false
		if winners.has(id):
			continue
		var already_excluded:bool = buffs_checker.exec(ExcludedFromBattleWinEffect.EFFECT_NAME, id)
		if not resolver._battle_is_current(result):
			return false
		if !already_excluded:
			TimePointChecker.dynamic_time_point([TimePoints.BATTLE_LOSE], GameDataManager.represented_id(id), null, resolver._context)
			if not resolver._battle_is_current(result):
				return false
	return true
