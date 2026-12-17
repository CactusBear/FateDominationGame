extends RefCounted

const Changes = preload("res://scripts/match/change_recorder.gd")

# 仅登记持续修正。原始出牌、翻面和离场仍由原写点维护 power。
static func register(id:int, spec:Dictionary) -> void:
	var data:Dictionary = GameDataManager.find_player_data(id)
	if data.is_empty(): return
	var eff = EffectManager.activating_eff
	var source = eff.get_from() if eff != null else null
	var info := EffectManager.activating_source_info()
	var by := int(info.by_player)
	if eff != null and eff._trigger_player_id >= 0: by = eff._trigger_player_id
	var item := spec.duplicate(true)
	item.merge({"source":source, "effect":eff, "by":by, "kind":info.source_kind,
		"bound":source is BaseHandCard and source._is_activating})
	var entries:Array = data.power_modifiers
	entries.append(item)
	Changes.track_container(entries)

# 失活时销掉本次在场期间的修正，避免同一实例重打时旧效果复活。
static func expire(card = null) -> void:
	for data in GameData.player_data_library.values():
		var entries:Array = data.get("power_modifiers", [])
		var size := entries.size()
		for i in range(size - 1, -1, -1):
			var item:Dictionary = entries[i]
			if card == null or (item.bound and item.source == card) or item.get("target") == card:
				entries.remove_at(i)
		if size != entries.size(): Changes.track_container(entries)

static func active(item:Dictionary) -> bool:
	var source = item.source
	if source is BaseSituation: return MapData.active_situation == source and not source._is_concealed
	if source is BaseEvent:
		if source._is_concealed: return false
		for area in MapData.areas:
			if area._events.has(source): return true
		return false
	if source is BaseCard and source._text_disabled: return false
	if item.get("effect") is BaseEffect and item.effect._disabled: return false
	if source is BaseBuff: return source._is_active
	if not item.get("bound", false):
		if source is BaseHandCard and item.get("effect") is BaseEffect:
			return preload("res://scripts/system/effect_manager/card_zone_gate.gd").hand_card_allows(item.effect, source)
		return true
	if not source._is_activating or source._is_closed or source._is_concealed: return false
	for data in GameData.player_data_library.values():
		if data.played_cards.has(source): return true
	return false

static func matches(card, item:Dictionary, base:int) -> bool:
	if item.get("target") != null and item.target != card: return false
	if item.get("exclude") == card: return false
	if item.get("category", "") != "" and card.get("_category") != item.category: return false
	if item.get("minimum", -1) >= 0 and base < item.minimum: return false
	var allowed:Array = item.get("allowed", [])
	if not allowed.is_empty() and not allowed.any(func(n): return n == base): return false
	var attrs:Array = item.get("attrs", [])
	for attr in attrs:
		if card._attributes.has(attr): return true
	return attrs.is_empty()

static func priority(item:Dictionary, id:int, order:Array) -> int:
	if item.kind == "situation": return 0
	if item.kind == "event": return 1
	if item.by == id or item.by < 0: return 2
	var index := order.find(item.by)
	return 3 + (index if index >= 0 else order.size())

# 同一子步保留登记顺序，sort_custom 本身不保证稳定。
static func ordered(id:int, extra:Array) -> Array:
	var order := EffectManager.get_player_order_ids()
	var buckets := {}
	for item in extra + GameData.player_data_library[id].get("power_modifiers", []):
		if not active(item): continue
		var key:int = item.step * (order.size() + 4) + priority(item, id, order)
		if not buckets.has(key): buckets[key] = []
		buckets[key].append(item)
	var keys := buckets.keys()
	keys.sort()
	var result := []
	for key in keys: result.append_array(buckets[key])
	return result

static func apply_value(old:int, item:Dictionary) -> int:
	if item.get("set") != null: old = int(item["set"])
	return old * int(item.get("factor", 1)) + int(item.get("add", 0))

static func resolve(id:int, cards:Array, extra:Array, benefit:int, subtotal:int) -> Dictionary:
	var values := {}
	var basic := {}
	for card in cards:
		values[card] = int(card._power.number)
		basic[card] = values[card]
	var entries := []
	var board := 0
	var bonus := 0
	var change := 0
	for item in ordered(id, extra):
		var delta := 0
		if item.step <= 2:
			for card in cards:
				if not matches(card, item, basic[card]): continue
				if item.step == 1 and not card._power.can_change: continue
				var old:int = values[card]
				values[card] = apply_value(old, item)
				if item.step == 1: basic[card] = values[card]
				delta += values[card] - old
		elif item.step == 3:
			continue # 地利在独立查询中按加、乘、设值计算。
		else:
			var total := subtotal + benefit + change
			delta = apply_value(total, item) - total
		change += delta
		var tags:Array = [item.kind]
		if item.kind in ["event", "situation"]:
			tags.append("board")
			board += delta
		else:
			if item.by >= 0: tags.append("self" if item.by == id else "others")
			bonus += delta
		entries.append({"source":item.source, "effect":item.effect, "value":delta, "tags":tags})
	return {"total":board, "bonus":bonus, "entries":entries, "values":values}

static func terrain(id:int, value:int) -> int:
	var extra := []
	var loc = GameData.player_data_library[id].get("location")
	var area = loc.get_from() if loc != null else null
	if area is BaseMapArea:
		for event in area._events:
			if event == null or event._is_concealed: continue
			for eff in event._effects:
				for desc in eff._power_query:
					if desc.get("func_name") != "area_benefit_factor" or desc.get("parameters", []).is_empty(): continue
					var query := BoardPowerQuery.new()
					query.effect = eff
					var factor := query.resolve(desc.parameters[0])
					if factor[0] and factor[1] is BaseNumber:
						extra.append({"step":3, "kind":"event", "source":event, "by":-1, "factor":factor[1].number})
	if extra.is_empty() and GameData.player_data_library[id].get("power_modifiers", []).is_empty(): return value
	var entries := ordered(id, extra)
	for op in ["add", "factor", "set"]:
		for item in entries:
			if item.step == 3 and item.has(op): value = apply_value(value, {op:item[op]})
	return value
