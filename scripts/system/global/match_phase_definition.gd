extends RefCounted

const FIELDS := ["name", "label", "start", "mid", "end", "reveal_events", "resolve_battle", "player_window"]

static func prepare(value: Variant, path: String) -> Dictionary:
	if not value is Array or value.is_empty(): return _invalid(path, "需要至少一个阶段")
	var ids := {}
	for index in value.size():
		var phase = value[index]
		var field := "%s.phases[%d]" % [path, index]
		if not phase is Dictionary: return _invalid(field, "阶段必须为对象")
		for key in phase:
			if key not in FIELDS: return _invalid(field, "未知字段 %s" % key)
		for key in ["name", "label", "start", "mid", "end"]:
			if not phase.get(key) is String or phase[key].strip_edges().is_empty():
				return _invalid(field, "%s 必须为非空文字" % key)
		for key in ["start", "mid", "end"]:
			if not TimePoints.shown_time_points.has(phase[key]): return _invalid(field, "未知时点 %s" % phase[key])
		for key in ["reveal_events", "resolve_battle", "player_window"]:
			if phase.has(key) and not phase[key] is bool: return _invalid(field, "%s 必须为布尔值" % key)
		if ids.has(phase.name): return _invalid(field, "重复阶段标识 %s" % phase.name)
		ids[phase.name] = true
	return {"ok":true, "values":value.duplicate(true)}


static func _invalid(path: String, reason: String) -> Dictionary:
	return {"ok":false, "error":"%s: %s" % [path, reason]}
