extends RefCounted

const RuleRandom = preload("res://scripts/match/rule_random.gd")
const Journal = preload("res://scripts/match/match_journal.gd")

# 把已校验的物理变化流映射成撤回窗口校验所需的两个游标；不会重放规则。
static func validate(window, root_id:int, table:Dictionary, records:Array) -> String:
	if not window is Dictionary or window.size() != 5 or not Journal._plain(window): return "撤回窗口字段无效"
	var changes = window.get("changes")
	var facts = window.get("facts")
	if not _valid_range(changes) or not _valid_range(facts) or not window.get("entries") is Array or not window.get("empty_credentials") is Dictionary:
		return "撤回窗口边界无效"
	for value in window.empty_credentials.values():
		if not (value is Array or value is Dictionary) or not value.is_empty(): return "撤回凭据前态非空"
	if not window.get("rule_random") is Dictionary or not RuleRandom._valid_record(window.rule_random): return "撤回随机前态无效"
	var initial := _initial_fact_count(table)
	if initial < 0: return "撤回窗口找不到事实初始根"
	var types: Array = records[0].dictionaries.types.duplicate()
	var suffix: Array = []
	var fact_entries: Array = []
	var cursor := 0
	var cut:bool = changes[0] == 0
	var effect_found := false
	for index in range(1, records.size()):
		var row: Dictionary = records[index]
		types.append_array(row.get("dicts", {}).get("types", []))
		if row.kind == "step_begin" and row.get("step_kind") == "effect" and row.get("effect") == root_id and cursor >= changes[0] and cursor < changes[1]: effect_found = true
		if row.kind != "change": continue
		for entry in row.entries:
			if not entry is Array or entry.size() < 2: return "撤回窗口变化条目形状无效"
			if entry[1] in [0, 2]:
				if entry.size() < 3 or not entry[2] is int or entry[2] < 1 or entry[2] > types.size(): return "撤回窗口变化类型无效"
				if types[entry[2] - 1] == "GameLog.fact":
					if entry[1] == 2: fact_entries.append([cursor, entry[0]])
					elif fact_entries.is_empty() or fact_entries.back()[1] != entry[0]: return "撤回窗口事实未按尾部撤销"
					else: fact_entries.pop_back()
			if cursor >= changes[0]: suffix.append(entry)
			cursor += 1
		if cursor == changes[0]: cut = true
	if not cut or not effect_found or changes[1] != cursor or suffix != window.entries: return "撤回窗口与物理变化流不一致"
	var first := initial
	for item in fact_entries:
		if item[0] >= changes[0]: break
		first += 1
	if facts[0] != first or facts[1] != initial + fact_entries.size(): return "撤回窗口与物理事实边界不一致"
	return ""

static func _valid_range(value) -> bool:
	return value is Array and value.size() == 2 and value[0] is int and value[1] is int and value[0] >= 0 and value[1] >= value[0]

static func _initial_fact_count(table:Dictionary) -> int:
	for row in table.objects:
		if row[0] != table.roots.facts[1]: continue
		for field in row[2]:
			if table.dictionaries.fields[field[0] - 1] == ["Array", "items", "list"]:
				return field[1].size()
		break
	return -1
