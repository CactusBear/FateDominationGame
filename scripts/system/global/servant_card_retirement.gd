class_name ServantCardRetirement
extends RefCounted

#换从者重发牌之前的旧卡退场：把玩家各牌区里“属于他曾持有、现已被替换的从者”的牌移出游戏并注销效果。
#从 GameProgress 按功能拆出；只读 GameLog / GameData，只经注册 operation 动牌，不读 GameProgress 的任何成员。

#把该玩家各牌区里属于“他曾持有、现已被替换的从者”的牌移入游戏外区并注销效果。
#归属判据用本局事实：servant_assigned 记下该玩家历任从者（开局的模板、换来的复制品），
#牌的 from 链命中其中一代、且不是任何玩家的当前从者，才移出。
#不能用“来源不是当前从者”判定——玩家自制卡可以让别的玩家的从者（现役或已被替换）
#把牌交给本玩家，那些牌必须留在原区。御主发的牌（from 是御主）不动。
#A4：可拒绝的条件（来源、玩家数据、目标区形状）全部在任何写入之前查完；之后逐张“注销 → 移出”
#连续提交，中途不再返回拒绝，避免出现“效果已注销、牌没移出”的半状态。
#已确认口径（用户 2026-10-18 定）：同一代从者先后被两名玩家持有时，牌仍按“本玩家用过、现已被换掉的
#从者”判定——来自该玩家历任从者的牌就移出，不区分这张牌中途经过谁手、该代从者后来谁还在用。
#这不是近似捷径：规则只认“本玩家的旧从者”，看牌的来源链与本玩家 servant_assigned 历史即可。
#若以后要按交付者/最后一次持有人区分，需在绑定运行时从者处另记带运行时身份的事实（未获批准，未做）。
static func retire(player_id:int, player_data:Dictionary, context:SessionContext) -> Dictionary:
	if not SessionGeneration.validate_context(context).ok: return {"ok":false, "context":context, "reason":&"stale_session"}
	#本局事实：这名玩家历任从者的实例身份（开局记的是模板，换从者记的是运行时复制品）。
	var history:Dictionary = {}
	for entry in GameLog.query({"type":"servant_assigned", "actor":player_id}, null):
		var held = entry.get("object")
		if held is BaseServant: history[held.get_instance_id()] = true
	#所有玩家当前从者的身份链（运行时实例 + 模板）：链上的牌一律保留。
	var current:Dictionary = servant_chain_ids(player_data.get("servant"))
	for other_id in GameData.player_data_library.keys():
		if int(other_id) == player_id: continue
		for held_id in servant_chain_ids((GameData.player_data_library[other_id] as Dictionary).get("servant")):
			current[held_id] = true
	var pending:Array = []
	var zones:Array = []
	_collect_card_zones(player_data, "", zones)
	for entry in zones:
		if str(entry.path).begins_with("out_of_game"): continue
		for card in entry.cards:
			if not card is BaseCard: continue
			var origin = card.get_from()
			if not origin is BaseServant: continue
			if not _is_replaced_own_servant(origin, history, current): continue
			pending.append({"card":card, "from":entry.cards})
	if pending.is_empty(): return {"ok":true, "context":context, "reason":&"current", "retired":0}
	#目标区一次验完再动牌：区缺失/形状不对时一行都不写。
	var out_of_game = player_data.get("out_of_game")
	if not out_of_game is Dictionary: return {"ok":false, "context":context, "reason":&"unknown_zone"}
	for zone_name in ["skills", "attacks", "others"]:
		if not out_of_game.get(zone_name) is Array: return {"ok":false, "context":context, "reason":&"unknown_zone"}
	for item in pending:
		var card = item.card
		var target:Array = out_of_game["others"]
		if card is BaseSkill: target = out_of_game["skills"]
		elif card is BaseAttack: target = out_of_game["attacks"]
		preload("res://scripts/system/operation_router.gd").exec_registered("unregister_object_effects", [card], context)
		preload("res://scripts/system/operation_router.gd").exec_registered("draw_card_by_card", [card, item.from, target], context)
	return {"ok":true, "context":context, "reason":&"current", "retired":pending.size()}


#递归收集玩家数据里的所有数组容器（区路径由容器键拼成，不写死区名）。
static func _collect_card_zones(value, path:String, out:Array) -> void:
	if value is Array:
		out.append({"path":path, "cards":value})
	elif value is Dictionary:
		for key in value.keys():
			_collect_card_zones(value[key], str(key) if path == "" else path + "/" + str(key), out)


#某个从者及其模板的实例 id 集合：复制品记住模板，牌可能挂在任一层。
static func servant_chain_ids(servant) -> Dictionary:
	var ids:Dictionary = {}
	while servant is BaseServant and not ids.has(servant.get_instance_id()):
		ids[servant.get_instance_id()] = true
		servant = servant.get_from()
	return ids


#这张牌的来源是不是“本玩家曾经持有、现在已被替换”的从者发的：
#从 origin 沿 from 链就近认，先遇到谁就以谁为准（深层的模板不再参与）。
#命中任何玩家的当前从者 → 不是（现任从者的牌、他人从者的牌都保留）；
#命中本玩家历任从者 → 是；链上没有可认的从者 → 不是（未知来源不猜）。
static func _is_replaced_own_servant(origin:BaseServant, history:Dictionary, current:Dictionary) -> bool:
	var seen:Array = []
	var node = origin
	while node is BaseServant and not seen.has(node):
		seen.append(node)
		var id:int = node.get_instance_id()
		if current.has(id): return false
		if history.has(id): return true
		node = node.get_from()
	return false
