extends RefCounted

static func build(can_restart: bool) -> Dictionary:
	var status := EffectManager.runtime_guard_status()
	if status.reason == "phase_flow_budget":
		var detail := "循环迭代 %d" % status.iteration
		var pending: Dictionary = GameProgress.phase_flow_pending
		if pending.has("error"): detail += "，操作失败：" + str(pending.error)
		return {"player":-1, "player_name":"对局流程", "card":str(status.node),
			"effect":detail, "can_restart":can_restart, "can_skip":false}
	var effect = EffectManager.runtime_guard_effect()
	if effect == null: return {}
	var source = GetEffSourceCard.new().exec(effect)
	var origin = EffectManager.runtime_guard_root_effect()
	if source == null and origin != null and origin != effect:
		source = GetEffSourceCard.new().exec(origin)
	var pid: int = EffectManager.effect_fact_actor_id(effect)
	var data: Dictionary = GameData.player_data_library.get(pid, {})
	var source_name: String = source.get_shown_name() if source != null else EffectManager.effect_source_name(effect)
	return {"player":pid, "player_name":str(data.get("player_name", "未归属玩家")),
		"card":source_name if not source_name.is_empty() else "无来源卡牌",
		"effect":effect.get_shown_name(), "can_restart":can_restart,
		"can_skip":EffectManager.can_rollback_runtime_guard()}
