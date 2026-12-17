class_name RoundEndCleanup
extends RefCounted

const ROUTER = preload("res://scripts/system/operation_router.gd")


# 收集需要执行版图清理的玩家：所有在局玩家，以及仍留在版图席位上或交战标志未清的已淘汰玩家。
static func board_cleanup_player_ids() -> Array:
	var ids:Array = []
	for id in GameDataManager.get_active_player_ids():
		ids.append(int(id))
	var extras:Array = []
	for raw_id in GameData.player_data_library.keys():
		var id:int = int(raw_id)
		if ids.has(id):
			continue
		var data:Dictionary = GameDataManager.find_player_data(id)
		if data.get("location") != null or bool(data.get("is_battle", false)):
			extras.append(id)
	for area:BaseMapArea in MapData.areas:
		for loc:BaseLocation in area._locations:
			for raw_id in loc._players:
				var id:int = int(raw_id)
				if not ids.has(id) and not extras.has(id):
					extras.append(id)
	extras.sort()
	ids.append_array(extras)
	return ids


# 收集需要执行场上牌与战力收尾的玩家：所有在局玩家 + 仍有场上牌或非零战力的已淘汰玩家。
static func played_cleanup_player_ids() -> Array:
	var ids:Array = []
	for id in GameDataManager.get_active_player_ids():
		ids.append(int(id))
	ids.append_array(eliminated_residual_player_ids(ids))
	return ids


# 高潮或回合中途被淘汰后，若仍挂有场上残留牌或非零战力，需补做收尾清场。
static func eliminated_residual_player_ids(exclude:Array = []) -> Array:
	var extras:Array = []
	for raw_id in GameData.player_data_library.keys():
		var id:int = int(raw_id)
		if exclude.has(id):
			continue
		var data:Dictionary = GameDataManager.find_player_data(id)
		if not bool(data.get("is_out", false)):
			continue
		var played:Array = data.get("played_cards", [])
		var power:BaseNumber = data.get("power") as BaseNumber
		var bonus:BaseNumber = data.get("total_power_bonus") as BaseNumber
		if not played.is_empty() or (power != null and power.number != 0) or (bonus != null and bonus.number != 0):
			extras.append(id)
	extras.sort()
	return extras


# 步骤2：记录上回合位置、清除交战状态、将每名御主移出版图。
static func remove_players_from_board(context:SessionContext, valid:Callable) -> bool:
	for id in board_cleanup_player_ids():
		if not valid.call():
			return false
		var player_data:Dictionary = GameDataManager.find_player_data(id)
		if player_data.is_empty():
			return false
		var original_location = player_data.get("location")
		if not bool(player_data.get("is_out", false)):
			SetPlayerData.new().exec("last_turn_location", original_location, id, context)
		SetPlayerData.new().exec("is_battle", false, id, context)
		var removed:Variant = ROUTER.exec_registered("remove_from_board", [id, context], context)
		if not valid.call() or not is_same(player_data, GameDataManager.find_player_data(id)):
			return false
		if original_location != null and (typeof(removed) != TYPE_BOOL or not removed):
			return false
	return valid.call()


# 步骤3：弃置所有激活的局势牌与事件牌，清除回合级【败北】并执行既有地利基线还原。
static func clear_board_cards_and_round_states(context:SessionContext, valid:Callable) -> bool:
	if not valid.call():
		return false
	var cleared_situation:Dictionary = SituationResolver.new().clear_all(context)
	if not cleared_situation.ok or not valid.call():
		return false
	var cleared_events:Dictionary = EventResolver.new().clear_all(context)
	if not cleared_events.ok or not valid.call():
		return false
	if not DefeatBuff.clear_all(context) or not valid.call():
		return false
	ROUTER.exec_registered("restore_location_benefits", [], context)
	return valid.call()


# 步骤4-5：先全员执行场上牌退场/关闭（残留保持、限一次移出、非残留关闭回区/进弃牌堆），
# 数值恢复后再同步残留牌威力，避免临时增幅带到下一回合。
static func cleanup_played_cards(gp, ids:Array, context:SessionContext, valid:Callable, run_round_values_hook:bool = true) -> bool:
	# 所有人的移出及其待答完成后，才开始关闭。每段均在独立的正式执行帧内运行。
	for step in [DiscardPlayedCards.RETIRE, DiscardPlayedCards.CLOSE]:
		for id in ids:
			if not valid.call() or GameDataManager.find_player_data(id).is_empty():
				return false
			var op:Dictionary = gp.start_progress_operation("discard_played_cards", [id, step], context)
			var discarded:Dictionary = await gp.wait_progress_operation(op, false)
			if not discarded.get("ok", false) or not valid.call():
				return false
	if run_round_values_hook:
		preload("res://scripts/system/round_values.gd").restore()
		preload("res://scripts/system/power_modifiers.gd").expire()
	for id in ids:
		if not valid.call():
			return false
		var player_data:Dictionary = GameDataManager.find_player_data(id)
		if player_data.is_empty():
			return false
		ROUTER.exec_registered("sync_power", [id], context)
		if not valid.call():
			return false
		(player_data["total_power_bonus"] as BaseNumber).set_num(BaseNumber.new(0))
	return valid.call()
