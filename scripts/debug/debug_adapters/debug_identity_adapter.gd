class_name DebugIdentityAdapter
extends RefCounted

const Helpers = preload("res://scripts/debug/debug_adapters/debug_identity_helpers.gd")

## 身份替换只组合现有原语。所有玩家牌区都按对象 from 引用清退，不按牌名猜来源。

var _recycled_cards:Array = []


func inspect_identity(player_id:int) -> Dictionary:
	if !GameData.player_data_library.has(player_id):
		return _fail("玩家不存在")
	var d:Dictionary = GameData.player_data_library[player_id]
	return {"ok":true, "changed":false, "player_id":player_id, "value":{
		"master":_summary(d.get("master")),
		"servant":_summary(d.get("servant")),
		"master_owners":_owners_of(d.get("master"), "master"),
		"servant_owners":_owners_of(d.get("servant"), "servant"),
		"command_spell_clones":d.get("out_of_game", {}).get("command_spell", []).size()
	}}


func set_master(player_id:int, master_name:String, occupancy:String = "exclusive", rebind_command_spell:bool = true, master_zone:String = "clear", replay_game_start:bool = false, context:SessionContext = null) -> Dictionary:
	if replay_game_start:
		return _fail("首版禁止重放 GAME_START")
	if !_valid_occupancy(occupancy):
		return _fail("occupancy 只支持 exclusive 或 steal；拒绝 allow_duplicate")
	var new_master = _find_template(GameData.loaded_masters, master_name)
	if new_master == null:
		return _fail("御主模板不存在")
	if !GameData.player_data_library.has(player_id):
		return _fail("玩家不存在")
	if !["keep", "clear"].has(master_zone):
		return _fail("master_zone 只支持 keep 或 clear")
	if _same_identity(GameData.player_data_library[player_id].get("master"), new_master):
		return {"ok":true, "changed":false, "player_id":player_id, "value":_summary(new_master)}
	var conflict := _conflicting_owner(new_master, "master", player_id)
	if conflict != -1 and occupancy == "swap":
		#交换：双方互换御主与各自的随附状态，不退役任何牌
		return _swap_master(player_id, conflict, rebind_command_spell, context)
	if conflict != -1:
		if occupancy == "exclusive":
			return _fail("御主已被其他玩家占用")
		var stolen := unequip_master(conflict, master_zone, context)
		if !stolen.ok:
			return stolen
	# 先克隆再动手：克隆失败时玩家原御主原样保留，不出现「卸了旧的、装不上新的」。
	var cloned_master:Dictionary = _clone_template(new_master, context)
	if !cloned_master.ok:
		return _fail(cloned_master.error)
	new_master = cloned_master.object
	var removed := unequip_master(player_id, master_zone, context)
	if !removed.ok:
		return removed
	SetPlayerData.new().exec("master", new_master, player_id, context)
	if GameData.player_data_library[player_id].get("master") != new_master:
		return _fail("御主装配被规则层拒绝")
	RegisterObjectEffects.new().exec(new_master, player_id, context)
	#御主自带的随附状态（如远坂凛的【宝石】）必须一并交给新持有者：
	#它挂在 specials.BUFFS 上，不跟着 _effects 走。漏掉这一步会出现
	#“换了御主、卡面也对了，但宝石能力永远点不出来”
	_attach_owner_buffs(new_master, player_id, context)
	if rebind_command_spell:
		_rebind_command_spell(player_id)
	return {"ok":true, "changed":true, "player_id":player_id, "object_id":new_master.get_instance_id(), "value":_summary(new_master)}


func set_servant(player_id:int, servant_name:String, occupancy:String = "exclusive", dealt_zones:String = "replace", true_name:String = "keep_log", rebind_command_spell:bool = true, context:SessionContext = null) -> Dictionary:
	if !_valid_occupancy(occupancy):
		return _fail("occupancy 只支持 exclusive / steal / swap；拒绝 allow_duplicate")
	if !_valid_dealt_zones(dealt_zones):
		return _fail("dealt_zones 只支持 replace / keep / swap")
	var new_servant = _find_template(GameData.loaded_servants, servant_name)
	if new_servant == null:
		return _fail("从者模板不存在")
	if !GameData.player_data_library.has(player_id):
		return _fail("玩家不存在")
	if !["keep_log", "hide_if_released"].has(true_name):
		return _fail("true_name 参数无效")
	if _same_identity(GameData.player_data_library[player_id].get("servant"), new_servant):
		return {"ok":true, "changed":false, "player_id":player_id, "value":_summary(new_servant)}
	var hand_count:int = GameData.player_data_library[player_id].hand_cards.size()
	var conflict := _conflicting_owner(new_servant, "servant", player_id)
	if conflict != -1 and occupancy == "swap":
		#交换：双方互换从者与各自已发到玩家区的牌，不退役、不重发
		return _swap_servant(player_id, conflict, dealt_zones, true_name, rebind_command_spell, context)
	# 没有双向交换时，swap 采用重新发放；不能把交换策略传入单方卸下。
	if dealt_zones == "swap":
		dealt_zones = "replace"
	if conflict != -1:
		if occupancy == "exclusive":
			return _fail("从者已被其他玩家占用")
		var stolen := unequip_servant(conflict, dealt_zones, true_name, context)
		if !stolen.ok:
			return stolen
	# 先克隆再动手：克隆失败时玩家原从者原样保留。
	var cloned_servant:Dictionary = _clone_template(new_servant, context)
	if !cloned_servant.ok:
		return _fail(cloned_servant.error)
	new_servant = cloned_servant.object
	var removed := unequip_servant(player_id, dealt_zones, true_name, context)
	if !removed.ok:
		return removed
	SetPlayerData.new().exec("servant", new_servant, player_id, context)
	if GameData.player_data_library[player_id].get("servant") != new_servant:
		return _fail("从者装配被规则层拒绝")
	RegisterObjectEffects.new().exec(new_servant, player_id, context)
	#从者自带的随附状态与御主同理，换人时一并交给新持有者
	_attach_owner_buffs(new_servant, player_id, context)
	if dealt_zones == "replace":
		# 只向目标玩家发牌，绝不使用 -1 触发全员重发。
		DealPlayerCards.new().exec(player_id, context)
		# 重发只建牌库与技能区；恢复替换前的实际手牌量，不按固定规则上限赠牌。
	var result := {"ok":true, "changed":true, "player_id":player_id, "object_id":new_servant.get_instance_id(), "pending":true}
	_resume_servant_finish({"players":[player_id], "counts":[hand_count] if dealt_zones == "replace" else [],
		"index":0, "rebind":rebind_command_spell, "result":result, "servant":new_servant, "context":context})
	return result


##交换双方的御主。不走 unequip_master：交换不是"卸下"，
##旧御主随旧持有者一起去对方手里，牌区不该被搬进游戏外
func _swap_master(player_id:int, other_id:int, rebind_command_spell:bool, context:SessionContext = null) -> Dictionary:
	var data:Dictionary = GameData.player_data_library
	var mine = data[player_id].get("master")
	var theirs = data[other_id].get("master")
	if mine == null or theirs == null:
		return _fail("交换御主需要双方都持有御主")
	UnregisterObjectEffects.new().exec(mine)
	UnregisterObjectEffects.new().exec(theirs)
	#随附状态随御主一起对调：交接的是同一批实例，已消耗的层数（宝石等）原样保留，
	#既不销毁重建，也不按名字猜归属
	_hand_over_buffs(_buffs_from_owner(player_id, mine), player_id, other_id, context)
	_hand_over_buffs(_buffs_from_owner(other_id, theirs), other_id, player_id, context)
	SetPlayerData.new().exec("master", theirs, player_id, context)
	SetPlayerData.new().exec("master", mine, other_id, context)
	RegisterObjectEffects.new().exec(theirs, player_id, context)
	RegisterObjectEffects.new().exec(mine, other_id, context)
	if rebind_command_spell:
		#令咒按(御主,从者)解析：御主换了就要重绑，先清后绑保证每人只留一份
		_rebind_command_spell(player_id)
		_rebind_command_spell(other_id)
	return {"ok":true, "changed":true, "player_id":player_id, "other_player":other_id,
		"object_id":theirs.get_instance_id(), "value":_summary(theirs)}


##交换双方的从者与已发到玩家区的牌。
##牌按同名区整批对搬：卡实例、被效果改过的数值与排列顺序都保留；
##不搬进游戏外、也不重新发牌——重发会丢掉这些状态，那正是"换完旧牌全进游戏外"的成因
func _swap_servant(player_id:int, other_id:int, dealt_zones:String, true_name:String, rebind_command_spell:bool, context:SessionContext = null) -> Dictionary:
	if !_valid_dealt_zones(dealt_zones):
		return _fail("dealt_zones 只支持 replace / keep / swap")
	var data:Dictionary = GameData.player_data_library
	var mine = data[player_id].get("servant")
	var theirs = data[other_id].get("servant")
	if mine == null or theirs == null:
		return _fail("交换从者需要双方都持有从者")
	var hand_count:int = data[player_id].hand_cards.size()
	var other_hand_count:int = data[other_id].hand_cards.size()
	UnregisterObjectEffects.new().exec(mine)
	UnregisterObjectEffects.new().exec(theirs)
	if dealt_zones == "swap":
		_transfer_cards_from_source(player_id, other_id, mine, context)
		_transfer_cards_from_source(other_id, player_id, theirs, context)
	elif dealt_zones == "replace":
		_retire_cards_from_source(player_id, mine, true)
		_retire_cards_from_source(other_id, theirs, true)
	if true_name == "hide_if_released":
		for id in [player_id, other_id]:
			if ReleaseTrueName.is_released(id):
				HideTrueName.new().exec(id, HideTrueName.DEFAULT_HIDDEN_AREAS, context)
	_hand_over_buffs(_buffs_from_owner(player_id, mine), player_id, other_id, context)
	_hand_over_buffs(_buffs_from_owner(other_id, theirs), other_id, player_id, context)
	SetPlayerData.new().exec("servant", theirs, player_id, context)
	SetPlayerData.new().exec("servant", mine, other_id, context)
	RegisterObjectEffects.new().exec(theirs, player_id, context)
	RegisterObjectEffects.new().exec(mine, other_id, context)
	if dealt_zones == "replace":
		DealPlayerCards.new().exec(player_id, context)
		DealPlayerCards.new().exec(other_id, context)
	var result := {"ok":true, "changed":true, "player_id":player_id, "other_player":other_id,
		"object_id":theirs.get_instance_id(), "pending":true}
	_resume_servant_finish({"players":[player_id, other_id], "counts":[hand_count, other_hand_count] if dealt_zones == "replace" else [],
		"index":0, "rebind":rebind_command_spell, "result":result, "servant":theirs, "context":context})
	return result


static func _resume_servant_finish(state:Dictionary) -> void:
	while state.index < state.counts.size():
		var index:int = state.index
		state.index += 1
		# 补牌经 GameProgress 现成的进函数帧入口执行；被拒时回执如实标失败，不再「手牌被清空仍报成功」。
		var operation:Dictionary = GameProgress.start_progress_operation("refill_hand", [state.players[index], state.counts[index]], state.get("context"))
		if !bool(operation.get("ok", false)):
			state.result["ok"] = false
			state.result["error"] = "补牌被规则层拒绝（玩家 %s）：%s" % [str(state.players[index]), str(operation.get("reason", ""))]
		if EffectManager.defer_until_runtime_guard_complete(Callable(DebugIdentityAdapter, "_resume_servant_finish").bind(state)):
			return
	# 保持原收尾顺序：先补齐所有玩家，再同步所有威力，最后重绑令咒。
	for id in state.players:
		SyncPower.new().exec(id)
	var adapter := DebugIdentityAdapter.new()
	if state.rebind:
		for id in state.players:
			adapter._rebind_command_spell(id)
	state.result["value"] = adapter._summary(state.servant)
	state.result.pending = false


##把 from_id 名下、来源是 source 的已发牌整批转给 to_id 的同名牌区。
##按牌区路径名对搬（deck→deck、side.skills→side.skills），因此不写死卡牌类型与目标区；
func _transfer_cards_from_source(from_id:int, to_id:int, source, context:SessionContext = null) -> void:
	Helpers.transfer_cards_from_source(from_id, to_id, source, context)

func _zone_by_path(player_id:int, path:String):
	return Helpers.zone_by_path(player_id, path)

func _buffs_from_owner(player_id:int, owner) -> Array:
	return Helpers.buffs_from_owner(player_id, owner)

func _hand_over_buffs(buffs:Array, from_id:int, to_id:int, context:SessionContext = null) -> void:
	Helpers.hand_over_buffs(buffs, from_id, to_id, context)

func _attach_owner_buffs(owner, player_id:int, context:SessionContext = null) -> void:
	Helpers.attach_owner_buffs(owner, player_id, context)

func _detach_owner_buffs(owner, player_id:int, context:SessionContext = null) -> void:
	Helpers.detach_owner_buffs(owner, player_id, context)

func _held_by_other(buff, player_id:int) -> bool:
	return Helpers.held_by_other(buff, player_id)


func set_pair(player_id:int, master_name:String, servant_name:String, occupancy:String = "exclusive", order:String = "master_first", context:SessionContext = null) -> Dictionary:
	# 在任一写入之前验证双方模板与占用条件，避免第二步拒绝留下半套身份。
	if !GameData.player_data_library.has(player_id):
		return _fail("玩家不存在")
	if !_valid_occupancy(occupancy) or !["master_first", "servant_first"].has(order):
		return _fail("占用政策或执行顺序无效")
	var candidates:Dictionary = {
		"master":_find_template(GameData.loaded_masters, master_name),
		"servant":_find_template(GameData.loaded_servants, servant_name)}
	for key in candidates:
		if candidates[key] == null:
			return _fail("身份模板不存在：%s" % key)
		var conflict:int = _conflicting_owner(candidates[key], key, player_id)
		if conflict != -1 and occupancy == "exclusive":
			return _fail("身份已被其他玩家占用：%s" % key)
		if conflict != -1 and occupancy == "swap" and GameData.player_data_library[player_id].get(key) == null:
			return _fail("交换需要双方都持有身份：%s" % key)
	var first:Dictionary
	var second:Dictionary
	if order == "servant_first":
		first = set_servant(player_id, servant_name, occupancy, "replace", "keep_log", true, context)
		if !first.ok:
			return first
		second = set_master(player_id, master_name, occupancy, true, "clear", false, context)
	else:
		first = set_master(player_id, master_name, occupancy, true, "clear", false, context)
		if !first.ok:
			return first
		second = set_servant(player_id, servant_name, occupancy, "replace", "keep_log", true, context)
	second["changed"] = bool(first.get("changed", false)) or bool(second.get("changed", false))
	second["partial_steps"] = [first]
	return second


func unequip_master(player_id:int, master_zone:String = "clear", context:SessionContext = null) -> Dictionary:
	if !GameData.player_data_library.has(player_id):
		return _fail("玩家不存在")
	if !["keep", "clear"].has(master_zone):
		return _fail("master_zone 只支持 keep 或 clear")
	var d:Dictionary = GameData.player_data_library[player_id]
	var old = d.get("master")
	if old == null:
		_clear_command_spells(player_id)
		return {"ok":true, "changed":false, "player_id":player_id}
	UnregisterObjectEffects.new().exec(old)
	_detach_owner_buffs(old, player_id, context)
	_clear_command_spells(player_id)
	# 即使 master_zone=keep，也不能把来自旧御主的可发动牌留在活动区；
	# keep 仅保留与旧御主无关的现有御主技能牌。
	_retire_cards_from_source(player_id, old, master_zone == "clear")
	SetPlayerData.new().exec("master", null, player_id, context)
	return {"ok":true, "changed":true, "player_id":player_id, "object_id":old.get_instance_id(), "value":null}


func unequip_servant(player_id:int, dealt_zones:String = "replace", true_name:String = "keep_log", context:SessionContext = null) -> Dictionary:
	if !GameData.player_data_library.has(player_id):
		return _fail("玩家不存在")
	if !_valid_removal_dealt_zones(dealt_zones):
		return _fail("dealt_zones 只支持 replace 或 keep")
	if !["keep_log", "hide_if_released"].has(true_name):
		return _fail("true_name 参数无效")
	var d:Dictionary = GameData.player_data_library[player_id]
	var old = d.get("servant")
	if old == null:
		return {"ok":true, "changed":false, "player_id":player_id}
	UnregisterObjectEffects.new().exec(old)
	if dealt_zones == "replace":
		_retire_cards_from_source(player_id, old, true)
	_detach_owner_buffs(old, player_id, context)
	if true_name == "hide_if_released" and ReleaseTrueName.is_released(player_id):
		HideTrueName.new().exec(player_id, HideTrueName.DEFAULT_HIDDEN_AREAS, context)
	_clear_command_spells(player_id)
	SetPlayerData.new().exec("servant", null, player_id, context)
	return {"ok":true, "changed":true, "player_id":player_id, "object_id":old.get_instance_id(), "value":null}


func equip_master(player_id:int, master_name:String, occupancy:String = "exclusive", rebind_command_spell:bool = true, master_zone:String = "clear", replay_game_start:bool = false, context:SessionContext = null) -> Dictionary:
	return set_master(player_id, master_name, occupancy, rebind_command_spell, master_zone, replay_game_start, context)


func equip_servant(player_id:int, servant_name:String, occupancy:String = "exclusive", dealt_zones:String = "replace", true_name:String = "keep_log", rebind_command_spell:bool = true, context:SessionContext = null) -> Dictionary:
	return set_servant(player_id, servant_name, occupancy, dealt_zones, true_name, rebind_command_spell, context)


func _retire_cards_from_source(player_id:int, source, include_all_dealt_zones:bool) -> void:
	Helpers.retire_cards_from_source(player_id, source, include_all_dealt_zones)

func _retirement_zone(player_id:int, card) -> Array:
	return Helpers.retirement_zone(player_id, card)

func _clear_command_spells(player_id:int) -> void:
	Helpers.clear_command_spells(player_id, _recycled_cards)

func _rebind_command_spell(player_id:int) -> void:
	Helpers.rebind_command_spell(player_id, _recycled_cards)

func _is_command_spell_clone(card) -> bool:
	return Helpers.is_command_spell_clone(card)

func _source_is(object, source) -> bool:
	return Helpers.source_is(object, source)

func _same_identity(a, b) -> bool:
	return Helpers.same_identity(a, b)

func _clone_template(template, context:SessionContext) -> Dictionary:
	return Helpers.clone_template(template, context)

func _find_template(pool:Array, object_name:String):
	return Helpers.find_template(pool, object_name)

func _conflicting_owner(object, key:String, target_id:int) -> int:
	return Helpers.conflicting_owner(object, key, target_id)

func _owners_of(object, key:String) -> Array:
	return Helpers.owners_of(object, key)

const DEALT_ZONE_POLICIES:Array = Helpers.DEALT_ZONE_POLICIES
const REMOVAL_DEALT_ZONE_POLICIES:Array = Helpers.REMOVAL_DEALT_ZONE_POLICIES

func _valid_occupancy(value:String) -> bool:
	return Helpers.valid_occupancy(value)

func _valid_dealt_zones(value:String) -> bool:
	return Helpers.valid_dealt_zones(value)

func _valid_removal_dealt_zones(value:String) -> bool:
	return Helpers.valid_removal_dealt_zones(value)

func _summary(object):
	return Helpers.summary(object)

func _fail(reason:String) -> Dictionary:
	return {"ok":false, "changed":false, "error":reason}
