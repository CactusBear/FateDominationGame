extends RefCounted

const MAX_INTEGER := 2147483647

static func prepare(definition: Dictionary, path: String) -> Dictionary:
	var rounds = definition.get("total_rounds")
	if not _integer(rounds, 1): return _invalid(path, "total_rounds")
	var values := {"total_rounds":BaseNumber.new(rounds)}
	var events = definition.get("event_placements")
	if not events is Array: return _invalid(path, "event_placements")
	for index in events.size():
		var event = events[index]
		if not event is Dictionary or event.size() != 2 or not event.get("area_id") is String \
				or event.area_id.is_empty() or not event.get("concealed") is bool:
			return _invalid(path, "event_placements[%d]" % index)
	values.event_placements = events
	for field in ["climax_schedule", "climax_keep_counts"]:
		var schedule = definition.get(field)
		if not schedule is Dictionary: return _invalid(path, field)
		var normalized := {}
		for key in schedule:
			if not key is String: return _invalid(path, field)
			var round_id: int = key.to_int()
			var value = schedule[key]
			if str(round_id) != key or round_id < 1 or round_id > rounds:
				return _invalid(path, "%s.%s" % [field, key])
			if field == "climax_schedule":
				if not value is String or value.is_empty(): return _invalid(path, "%s.%s" % [field, key])
				normalized[round_id] = value
			else:
				if not _integer(value, 0): return _invalid(path, "%s.%s" % [field, key])
				normalized[round_id] = BaseNumber.new(value)
		values[field] = normalized
	return {"ok":true, "values":values}


static func _integer(value: Variant, minimum: int) -> bool:
	return (value is int or value is float) and is_finite(value) and floor(value) == value and value >= minimum and value <= MAX_INTEGER


static func _invalid(path: String, field: String) -> Dictionary:
	return {"ok":false, "error":"%s.%s 日程配置无效" % [path, field]}
