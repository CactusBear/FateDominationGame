extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

const CARD_SELECTION_OWNER_TARGET := "target_player"

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func get_pending_card_selection() -> Dictionary:
	if not rt.mod_execution_origin._waiting_source_is_current(rt.pub["waiting_selection"]): return {}
	if rt.pub["waiting_selection"] == null:
		return {}
	var spec := card_selection_spec(rt.pub["waiting_selection"])
	return {
		"effect" : rt.pub["waiting_selection"],
		"shown_name" : rt.pub["waiting_selection"].get_shown_name(),
		"min" : int(spec.get("min", 1)),
		"max" : int(spec.get("max", 1)),
		"cards" : card_selection_source(rt.pub["waiting_selection"]),
		"required_cards" : card_selection_required(rt.pub["waiting_selection"]),
		"option_index" : rt.pub["_waiting_selection_option"],
		"allow_cancel" : rt.mod_choice_submissions.choice_allows_cancel(rt.pub["waiting_selection"], rt.pub["_waiting_selection_option"]),
	}

func get_pending_card_selection_option_index() -> int:
	return rt.pub["_waiting_selection_option"] if rt.mod_execution_origin._waiting_source_is_current(rt.pub["waiting_selection"]) else -1

func is_waiting_for_card_selection() -> bool:
	return rt.pub["waiting_selection"] != null

func card_selection_spec(effect:BaseEffect) -> Dictionary:
	if effect == null or rt.pub["_waiting_selection_option"] < 0 or rt.pub["_waiting_selection_option"] >= effect._options.size():
		return {}
	var spec = effect._options[rt.pub["_waiting_selection_option"]].get("select_cards", null)
	if !(spec is Dictionary):
		return {}
	return spec

func card_selection_source(effect:BaseEffect) -> Array:
	if effect == null:
		return []
	var spec := card_selection_spec(effect)
	return _card_selection_cards(effect, spec)

func card_selection_required(effect:BaseEffect) -> Array:
	var spec := card_selection_spec(effect)
	if spec.has("mandatory_candidates"):
		return _evaluate_candidate_cards(spec.get("mandatory_candidates"), effect)
	return _card_selection_cards(effect, {"source": spec.get("mandatory_source", []), "owner": spec.get("owner", "")})

func _card_selection_cards(effect:BaseEffect, spec:Dictionary) -> Array:
	if effect == null:
		return []
	#候选牌由数据声明的 operation 串求值（与 select_players.candidates 同一写法、同一求值入口）：
	#每条描述返回一个数组，并集（去重）即候选；引擎不认识任何具体牌区或筛选条件
	if spec.has("candidates"):
		return _evaluate_candidate_cards(spec.get("candidates"), effect)
	var declared = spec.get("source", "")
	var keys:Array = declared if declared is Array else [declared]
	if keys.is_empty():
		return []
	var owner_id:int = effect._trigger_player_id
	if str(spec.get("owner", "")) == CARD_SELECTION_OWNER_TARGET:
		owner_id = effect._selected_player
	elif str(spec.get("owner", "")) == "event_player":
		owner_id = effect._event_player_id
	if owner_id == -1:
		return []
	var pl_data = GameDataManager.find_player_data(owner_id) as Dictionary
	if pl_data == null:
		return []
	# 多来源只合并真实对象引用，不复制卡，也不改动来源数组。
	# 同一对象通过重复来源或跨区引用出现时，只提供一次。
	var arr:Array = []
	for key in keys:
		if !(key is String) or key == "":
			continue
		var zone = pl_data.get(key, null)
		if zone == null:
			zone = pl_data
			for part in str(key).split("."):
				zone = zone.get(part) if zone is Dictionary or zone is Object else null
		_append_selection_cards(zone, arr)
	if str(spec.get("card_type", "")) == "hand_card":
		arr = arr.filter(func(card): return card is BaseHandCard)
	if bool(spec.get("exclude_source_card", false)):
		arr.erase(GetEffSourceCard.new().exec(effect))
	if spec.has("excluded_source"):
		var excluded := _card_selection_cards(effect, {"source": spec.excluded_source, "owner": spec.get("owner", "")})
		arr = arr.filter(func(card): return not excluded.has(card))
	if str(spec.get("card_type", "")) == "servant_skill":
		arr = arr.filter(func(card): return card is BaseSkill and card.get_from() is BaseServant)
	#可选的属性筛选：卡面「从手牌打出一张力量基础攻击」这类限定由数据声明，
	#候选里就不会出现选不了的目标（与 select_players 的候选集同一口径：
	#范围由数据算，引擎不认识任何具体牌型）
	var wanted = spec.get("attributes", null)
	if wanted is Array and !wanted.is_empty():
		arr = GetCardsByAttributesFrArr.new().exec(wanted, arr)
	#可选的属性等值筛选：卡面「基础攻击」这类限定由数据声明 {属性名: 值}，
	#逐项交给通用 FilterByProperty，引擎不认识具体字段或牌型
	var property_filters = spec.get("property_filters", null)
	if property_filters is Dictionary:
		var filter := FilterByProperty.new()
		for property in property_filters:
			arr = filter.exec(arr, str(property), property_filters[property])
	#可选的印刷威力上限：卡面「打出至多3张基本威力为3或更低的手牌」这类限定，
	#与 attributes 同属"候选范围由数据算"（引擎不认识具体牌型，也不写死数字）
	var max_power = spec.get("max_power", null)
	if max_power != null:
		var kept:Array = []
		for card in arr:
			if card is BaseAttack and (card._power as BaseNumber).number <= int(max_power):
				kept.append(card)
		arr = kept
	return arr

func _evaluate_candidate_cards(descs, effect:BaseEffect) -> Array:
	var cards:Array = []
	if descs is Dictionary:
		descs = [descs]
	if !(descs is Array):
		return cards
	var prev_eff = rt.pub["activating_eff"]
	var prev_vars:Array = effect._self_vars.duplicate()
	rt.pub["activating_eff"] = effect
	effect.set_self_vars([])
	var last = null
	for desc in descs:
		if !(desc is Dictionary) and !(desc is BaseFunc):
			continue
		var res:Array = rt.mod_func_executor.run_func_descriptor(desc, effect, effect.runtime_context())
		if res[0]:
			last = res[1]
	#一串描述按效果链规则执行（可用 self_var 串联），最后一步的返回数组即候选
	if last is Array:
		for card in last:
			if card != null and not cards.has(card):
				cards.append(card)
	effect.set_self_vars(prev_vars)
	rt.pub["activating_eff"] = prev_eff
	return cards

func _append_selection_cards(zone, cards:Array) -> void:
	if zone is Array:
		for card in zone:
			if card != null and not cards.has(card):
				cards.append(card)
	elif zone is Dictionary:
		for value in zone.values():
			_append_selection_cards(value, cards)

func _option_requiring_card_selection(effect:BaseEffect, selection:Dictionary) -> int:
	for idx in selection.keys():
		if !(idx is int) or idx < 0 or idx >= effect._options.size():
			continue
		var spec = effect._options[idx].get("select_cards", null)
		if spec is Dictionary and int(spec.get("max", 1)) != 0:
			return idx
	return -1

func _option_requiring_location_selection(effect:BaseEffect, selection:Dictionary) -> int:
	for idx in selection.keys():
		if !(idx is int) or idx < 0 or idx >= effect._options.size():
			continue
		if effect._options[idx].get("select_location", null) is Dictionary:
			return idx
	return -1

func _option_requiring_player_selection(effect:BaseEffect, selection:Dictionary) -> int:
	for idx in selection.keys():
		if !(idx is int) or idx < 0 or idx >= effect._options.size():
			continue
		if effect._options[idx].get("select_players", null) is Dictionary:
			return idx
	return -1

func is_card_selection_valid(spec:Dictionary, source:Array, cards:Array, required:Array = []) -> bool:
	return _is_card_selection_valid(spec, source, cards, required)

func _is_card_selection_valid(spec:Dictionary, source:Array, cards:Array, required:Array = []) -> bool:
	var low:int = int(spec.get("min", 1))
	var high:int = int(spec.get("max", low))
	if cards.size() < low:
		return false
	if high != -1 and cards.size() > high:
		return false
	for card in required:
		if not source.has(card) or not cards.has(card):
			return false
	var picked:Array = []
	for card in cards:
		#必须来自声明的来源区，且同一张牌不能重复提交
		if card == null or !source.has(card) or picked.has(card):
			return false
		picked.append(card)
	return true

func get_player_selection_candidates(spec:Dictionary, effect:BaseEffect) -> Array:
	var ids:Array = []
	var descs = spec.get("candidates", [])
	if descs is Dictionary or descs is String:
		descs = [descs]
	if !(descs is Array):
		return ids
	#求值要在"本效果为当前效果"的上下文里进行：候选声明里的 -1 表示"效果的触发者"，
	#而查询可能发生在还没激活时（如选项可选性判断）。临时置上下文并在结束后还原，
	#这样候选声明与效果链用同一套 player_id 约定，数据不必为"查询时点"换写法
	var prev_eff = rt.pub["activating_eff"]
	rt.pub["activating_eff"] = effect
	for desc in descs:
		if !(desc is Dictionary) and !(desc is BaseFunc):
			continue
		var res:Array = rt.mod_func_executor.run_func_descriptor(desc, effect, effect.runtime_context())
		if !res[0] or !(res[1] is Array):
			continue
		for raw_id in res[1]:
			var id:int = int(raw_id)
			if GameData.player_data_library.has(id) and !ids.has(id):
				ids.append(id)
	rt.pub["activating_eff"] = prev_eff
	return ids

func get_pending_player_selection() -> Dictionary:
	if not rt.mod_execution_origin._waiting_source_is_current(rt.pub["waiting_players"]): return {}
	if rt.pub["waiting_players"] == null:
		return {}
	var pending:Dictionary = rt.pub["_pending_player_choice"].get(rt.pub["waiting_players"], {})
	var option_index:int = int(pending.get("option", -1))
	if option_index < 0 or option_index >= rt.pub["waiting_players"]._options.size():
		return {}
	var spec:Dictionary = rt.pub["waiting_players"]._options[option_index].get("select_players", {})
	return {"effect": rt.pub["waiting_players"], "spec": spec,
		"candidates": (pending.get("candidates", []) as Array).duplicate(),
		"option_index": option_index,
		"allow_cancel": rt.mod_choice_submissions.choice_allows_cancel(rt.pub["waiting_players"], option_index)}

func get_pending_location_selection() -> Dictionary:
	if not rt.mod_execution_origin._waiting_source_is_current(rt.pub["waiting_location"]): return {}
	if rt.pub["waiting_location"] == null:
		return {}
	var pending:Dictionary = rt.pub["_pending_location_choice"].get(rt.pub["waiting_location"], {})
	var option_index:int = int(pending.get("option", -1))
	if option_index < 0 or option_index >= rt.pub["waiting_location"]._options.size():
		return {}
	return {"effect": rt.pub["waiting_location"], "spec": rt.pub["waiting_location"]._options[option_index].get("select_location", {}), "option_index": option_index, "allow_cancel": rt.mod_choice_submissions.choice_allows_cancel(rt.pub["waiting_location"], option_index)}

func _location_selection_is_eligible(effect:BaseEffect, spec:Dictionary, location:BaseLocation) -> bool:
	if not rt.mod_effect_registry._effect_entry_is_current(effect) or effect._trigger_player_id == -1 or location == null:
		return false
	var player_data:Dictionary = GameDataManager.find_player_data(effect._trigger_player_id)
	if player_data.is_empty(): return false
	var origin:BaseLocation = player_data.get("location") as BaseLocation
	var origin_area:BaseMapArea = origin.get_from() as BaseMapArea if origin != null else null
	var target_area:BaseMapArea = location.get_from() as BaseMapArea
	if origin_area == null or target_area == null or not SetLocation.current_map_location(location): return false
	var allowed:Array = spec.get("allowed_origin_areas", []) as Array
	if not allowed.is_empty() and not allowed.has(str(origin_area._area_name)): return false
	var forbidden:Array = spec.get("forbidden_target_areas", []) as Array
	if forbidden.has(str(target_area._area_name)): return false
	if SetLocation.locked_area_for_move(effect._trigger_player_id, target_area) != null: return false
	# 席位口径与候选同源，避免“能点到却提交被拒”。
	return AreaActionRules.effect_slot_accepts(location, spec)
