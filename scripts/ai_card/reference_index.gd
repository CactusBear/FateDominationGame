extends RefCounted

## 与运行中的静态攻击池隔离。只把独立文件作为库定义，按加载顺序解析。
var attacks := []
var entries := []
var names := {}
var cards_by_id := {}
var _catalog := MatchDataCatalog.new()

func _init(maker: JsonMaker, cards: Array) -> void:
	for row in cards:
		var spec := maker.kind_spec(row.kind)
		var data: Dictionary = row.card
		var name = data.get(spec.identity)
		var category: String = spec.root.get_file()
		var query := {}
		if row.kind == "attack":
			attacks.append(data)
			var power = data.get("power")
			query = {"attributes":data.attributes if data.get("attributes") is Array else [],
				"category":data.get("category"), "power":power.get("number") if power is Dictionary else null}
		# 重名时不能用最后一个文件的 ID 代替加载器实际选中的定义。
		var key := [row.kind, name]
		names[key] = "" if names.has(key) else row.id
		cards_by_id[row.id] = data
		entries.append({"category":category,"name":name,"key":row.id,"query":query,"requires":[]})

func dependency_ok(requirement) -> bool:
	if not requirement is Dictionary or requirement.get("category") not in MatchDataCatalog.NAMES: return false
	if requirement.has("name") and (not requirement.name is String or requirement.name.strip_edges() == ""): return false
	var subject := {"key":"", "category":null, "name":null, "requires":[requirement]}
	return _catalog.dependencies(entries + [subject]).is_empty()

func resolve_attack(value) -> String:
	if not value is String: return ""
	var parts: PackedStringArray = value.split(":")
	if parts.size() != 2 or (parts[0] != "special" and not parts[1].is_valid_int()): return ""
	var hit := LoadAttack.resolve_definition(value, attacks)
	return names.get(["attack", hit.get("attack_name")], "") if not hit.is_empty() else ""

func resolve_card(value: String, kind: String, sources: Array) -> String:
	for source in sources:
		if kind != "" and source.type != kind: continue
		if source.get("deck_refs", false) and value.contains(":"): return resolve_attack(value)
		if names.has([source.kind, value]): return names[[source.kind, value]]
	return ""
