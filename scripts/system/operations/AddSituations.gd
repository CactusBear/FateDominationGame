class_name AddSituations
extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

func exec(add_situation:BaseSituation):

	var situation_arr = MapData.situations as Array
	situation_arr.append(add_situation)
	#局势牌库原地追加：记一条牌库内容变化（C2 守卫探针修好后暴露的漏记）。
	ReplayChanges.track_container(situation_arr)
