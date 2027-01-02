class_name GetPlayersInSameArea
extends RefCounted

#通用查询：与指定玩家处于同一地图区域(如深山町/新都/魔术工房/侦察)的在场参战实体或玩家 id。
#include_self 为 true 时结果包含自己；include_non_players 默认 true（对应卡面“对手”，包含默认 NPC / 他人分身，
#但排除与自身同一 represented_id 的己方分身），传 false 时仅统计独立玩家（对应卡面“其他玩家”）。
#return_board_ids 用于按战场上的参战单位结算威力，默认仍按代表者返回玩家。
func exec(player_id:int = -1, include_self:bool = false, include_non_players:bool = true, return_board_ids:bool = false) -> Array:
	var id:int = EffectManager.resolve_player_id(player_id)
	var player_data:Dictionary = GameDataManager.find_player_data(id)
	if player_data.is_empty():
		return []
	var location:BaseLocation = player_data.get("location") as BaseLocation
	if location == null:
		return []

	var area:BaseMapArea = null
	for a:BaseMapArea in MapData.areas:
		if a._locations.has(location):
			area = a
			break
	if area == null:
		return []

	var pool:Array = GameDataManager.get_board_player_ids() if include_non_players else GameDataManager.get_active_player_ids()
	var my_rep:int = GameDataManager.represented_id(id)
	var result:Array = []
	for other_id in pool:
		var oid:int = int(other_id)
		var other_rep:int = GameDataManager.represented_id(oid)
		if not include_self and (oid == id or other_rep == my_rep):
			continue
		var other_data:Dictionary = GameDataManager.find_player_data(oid)
		var other_location:BaseLocation = other_data.get("location") as BaseLocation
		if other_location != null and area._locations.has(other_location):
			var target_id:int = oid if return_board_ids else other_rep
			if not return_board_ids and include_self and other_rep == my_rep:
				target_id = id
			if not result.has(target_id):
				result.append(target_id)
	return result
