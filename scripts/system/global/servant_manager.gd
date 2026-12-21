extends Node

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

#只负责从者归属和从者效果绑定，不负责游戏开始、御主或技能管理。
func bind_servant_effects(player_id:int, source_context:SessionContext = null) -> bool:
	if not SessionGeneration.validate_context(source_context).ok:
		return false
	var player_data:Dictionary = GameDataManager.find_player_data(player_id)
	if player_data.is_empty():
		return false
	var servant = player_data.get("servant")
	if servant == null:
		return EffectManager.register_effects([], player_id)
	if not servant is BaseServant:
		return false
	var prepared:Dictionary = MasterManager.prepare_role_runtime(servant, source_context)
	if not prepared.ok:
		return false
	var runtime:BaseServant = prepared.object
	#复制品记住自己的模板：本局 servant_assigned 记的是模板，牌却挂在复制品上，
	#补这条边才能按事实判定“这张牌是不是这位玩家旧从者发的”。
	#runtime 入参时 prepare_role_runtime 原样返回同一对象，不能自指。
	if not is_same(runtime, servant):
		runtime.set_from(servant)
	var registered:bool = EffectManager.register_effects(runtime._effects, player_id)
	if registered:
		player_data["servant"] = runtime
		ReplayChanges.track_container(player_data)
	return registered
