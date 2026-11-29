extends RefCounted


static func same_fact(stored: Dictionary, fact: Dictionary) -> bool:
	if stored.size() != fact.size():
		return false
	for key in stored:
		if not fact.has(key):
			return false
		if key == "object":
			if not is_same(stored[key], fact[key]):
				return false
		elif typeof(stored[key]) != typeof(fact[key]) or stored[key] != fact[key]:
			return false
	return true


# 按条件查。filter 每个键都要求命中：type/actor/target/place 直接比，
# tags 有交集即中，data 给定键值全等。
static func query(entries: Array, filter: Dictionary, current_round: int, round_offset, limit: int = -1) -> Array:
	var got: Array = []
	if round_offset == null:
		for entry in entries:
			if matches(entry, filter):
				got.append(entry)
	else:
		var want_round: int = current_round + int(round_offset)
		for i in range(entries.size() - 1, -1, -1):
			var entry: Dictionary = entries[i]
			if int(entry.get("round", 0)) != want_round:
				continue
			if matches(entry, filter):
				got.append(entry)
		got.reverse()
	if limit > 0 and got.size() > limit:
		got = got.slice(got.size() - limit)
	var isolated: Array = []
	for entry in got:
		isolated.append(isolate(entry))
	return isolated


static func matches(entry: Dictionary, filter: Dictionary) -> bool:
	for key in filter.keys():
		var want = filter[key]
		match str(key):
			"tags":
				if not _shares_tag(entry.get("tags", []), want):
					return false
			"data":
				if not _data_matches(entry.get("data", {}), want):
					return false
			_:
				if not entry.has(key) or entry[key] != want:
					return false
	return true


static func _shares_tag(has, want) -> bool:
	var has_arr: Array = has if has is Array else []
	var want_arr: Array = want if want is Array else [want]
	for t in want_arr:
		if has_arr.has(t):
			return true
	return false


static func _data_matches(data, want) -> bool:
	if not (want is Dictionary):
		push_warning("GameLog: data 条件必须是字典，收到 " + str(typeof(want)))
		return false
	if not (data is Dictionary):
		return false
	for k in want.keys():
		if not (data as Dictionary).has(k) or data[k] != want[k]:
			return false
	return true


static func isolate(entry: Dictionary) -> Dictionary:
	var copied: Dictionary = entry.duplicate()
	copied["tags"] = deep_copy(entry.get("tags", []))
	copied["data"] = deep_copy(entry.get("data", {}))
	return copied


static func deep_copy(value, memo: Array = []):
	if value is Array or value is Dictionary:
		for pair in memo:
			if is_same(pair[0], value):
				return pair[1]
		var copied = [] if value is Array else {}
		memo.append([value, copied])
		if value is Array:
			for item in value:
				copied.append(deep_copy(item, memo))
		else:
			for key in value:
				copied[key] = deep_copy(value[key], memo)
		return copied
	return value
