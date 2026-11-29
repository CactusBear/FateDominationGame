class_name AskPlayerNumber
extends RefCounted

#效果执行到这一步时，让一名玩家在 [min_value, max_value] 里选一个数（上下限可以是前面算出的变量）。
#复用"选项 + 数量"那套已有的输入：建一个只有一项、声明了 quantity_range 的选择，
#界面与 AI 都按已有的数量选择器处理，不另开一种输入类型。
#选中的数写进 result（一个 BaseNumber），返回的也就是它：后面的步骤用 var_index 存下这个返回值，
#等玩家选完（效果恢复执行）时读到的就是玩家选的数；放弃选择时保持 min_value。
#player_id 为 -1 时是发动这条效果的玩家
func exec(min_value, max_value, player_id:int = -1, shown_name:String = "") -> BaseNumber:
	var low:int = int(min_value.number if min_value is BaseNumber else min_value)
	var high:int = int(max_value.number if max_value is BaseNumber else max_value)
	if high < low:
		high = low
	var result := BaseNumber.new(low)
	#上下限相同就没有可选的，直接给出
	if high == low:
		return result
	preload("res://scripts/system/operation_router.gd").exec_registered("ask_player_option", [[{
		"shown_option_name": shown_name,
		"quantity_range": [low, high],
		"funcs": [{"func_name":"set_number", "parameters":[result, {"option_quantity_index":0}]}]
	}], shown_name, player_id])
	return result
