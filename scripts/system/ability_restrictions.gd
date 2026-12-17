class_name AbilityRestrictions
extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

# 阶段能力禁用记录：类别和目标来自数据；默认期限遵循规则156的两个终点取先到。
# same_battlefield_owner >= 0 时表示同战场对手持续光环（如【二之太刀】），后移入者立即受限、移出者立即解除。
static var entries:Array = []

static func register(players:Array, phase_mids:Array, source:BaseHandCard, expire_round:bool, expire_source:bool, same_battlefield_owner:int = -1) -> bool:
	if (players.is_empty() and same_battlefield_owner < 0) or phase_mids.is_empty() or source == null:
		return false
	entries.append({
		"players": players.duplicate(),
		"phases": phase_mids.duplicate(),
		"source": weakref(source),
		"round": GameProgress.current_round,
		"expire_round": expire_round,
		"expire_source": expire_source,
		"same_battlefield_owner": same_battlefield_owner
	})
	ReplayChanges.track_container(entries)
	return true

static func source_deactivated(source:BaseHandCard) -> void:
	for entry in entries.duplicate():
		if entry.expire_source and entry.source.get_ref() == source:
			entries.erase(entry)
	ReplayChanges.track_container(entries)

static func round_ended() -> void:
	for entry in entries.duplicate():
		if entry.expire_round: entries.erase(entry)
	ReplayChanges.track_container(entries)

static func _matches_target(entry:Dictionary, target_id:int) -> bool:
	if target_id < 0:
		return false
	var aura_owner:int = int(entry.get("same_battlefield_owner", -1))
	if aura_owner >= 0:
		if target_id == aura_owner or GameDataManager.represented_id(target_id) == GameDataManager.represented_id(aura_owner):
			return false
		var owner_data:Dictionary = GameDataManager.find_player_data(aura_owner)
		var target_data:Dictionary = GameDataManager.find_player_data(target_id)
		if owner_data.is_empty() or target_data.is_empty():
			return false
		var owner_area:BaseMapArea = AreaActionRules.current_area(owner_data)
		var target_area:BaseMapArea = AreaActionRules.current_area(target_data)
		return owner_area != null and owner_area._score_need_win and owner_area == target_area
	return entry.players.has(target_id)

static func is_disabled(effect:BaseEffect) -> bool:
	if effect == null: return false
	for entry in entries.duplicate():
		var source = entry.source.get_ref()
		if source == null or (entry.expire_round and entry.round != GameProgress.current_round) \
			or (entry.expire_source and not source._is_activating):
			entries.erase(entry)
			ReplayChanges.track_container(entries)
			continue
		if not _matches_target(entry, effect._trigger_player_id): continue
		for mid in entry.phases:
			for prefix in [TimePoints.SELF_PREFIX, TimePoints.OTHERS_PREFIX, ""]:
				if effect._time_points.has(prefix + str(mid)): return true
	return false
