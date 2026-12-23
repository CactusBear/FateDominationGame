extends RefCounted

# 视图保留原三组弃牌。使用区域身份，新增区域和无来源事件进入其他。
const GROUPS := ["shinto", "miyama", "other"]

static func discard_group(source: Variant, areas: Array) -> String:
	if source is BaseMapArea and areas.has(source) and source._area_id in GROUPS:
		return source._area_id
	return "other"


static func focus(view: Dictionary) -> int:
	var areas: Array = view.get("areas", [])
	var fallback := -1 if areas.is_empty() else 0
	for i in areas.size():
		if areas[i].area_key == "magic_workshop": fallback = i
		for location in areas[i].locations:
			if location.players.has(view.observer): return i
	return fallback


# 战报、日志与卷轴共用展示名称。同名时附身份，保持旧战报按标题索引的协议。
static func labels(areas: Array) -> Dictionary:
	var counts := {}
	var names := {}
	for area in areas:
		var label: String = area._display_name if not area._display_name.is_empty() else area._area_name
		counts[label] = counts.get(label, 0) + 1
		names[area._area_name] = label
	for area in areas:
		var label: String = names[area._area_name]
		if counts[label] < 2: continue
		label += " · " + area._area_id
		while counts.has(label): label += "·"
		counts[label] = 1
		names[area._area_name] = label
	return names
