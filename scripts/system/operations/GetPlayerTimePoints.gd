class_name GetPlayerTimePoints
extends RefCounted

func exec(player_id:int = -1):

	player_id = EffectManager.resolve_player_id(player_id)
	# 保留原有取玩家数据的调用（未知 id 仍按既有行为建立玩家数据），只是不再交出旧表字段
	GameDataManager.get_player_data(player_id)
	# 时点查询改走全局时点库：返回已算好前缀的新数组，调用方原地改不会写进库或旧表
	return TimePointChecker.shadow_visible_time_points(player_id)
