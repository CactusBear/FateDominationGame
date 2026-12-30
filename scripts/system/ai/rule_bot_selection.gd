extends RefCounted

const Planner = preload("res://scripts/system/ai/effect_planner.gd")
const SeatsQuery = preload("res://scripts/match/match_seat_query.gd")
const Builder = preload("res://scripts/match/view_builder.gd")
const CardViews = preload("res://scripts/match/view_builder_cards.gd")


static func _choice_card_scores(cards: Array, observer: int, direction: float) -> Dictionary:
	var scores := {}
	for card in cards:
		if not card is BaseHandCard or not CardViews.choice_face_visible(card, observer):
			return {}
		var value: float = card._power.number * direction
		# 关闭、移除对手的明牌会削弱对手。复制等收益仍由选择者获得。
		if direction < 0.0:
			var owner := CardZones.owner_of(card)
			if owner != -1 and GameDataManager.represented_id(owner) != GameDataManager.represented_id(observer):
				value = -value
		scores[card] = value
	return scores


static func _collect_func_names(funcs: Variant, out: Array) -> void:
	if funcs is Array:
		for item in funcs:
			_collect_func_names(item, out)
	elif funcs is Dictionary:
		if funcs.has("func_name"):
			out.append(funcs)
		for v in funcs.values():
			if v is Array or v is Dictionary:
				_collect_func_names(v, out)
	elif funcs is BaseFunc:
		_collect_func_names({"func_name": funcs._name, "parameters": funcs._parameters}, out)


static func _option_funcs(effect: BaseEffect, option_index: int) -> Array:
	if effect == null:
		return []
	var out: Array = []
	if option_index >= 0 and option_index < effect._options.size():
		var opt = effect._options[option_index]
		if opt is Dictionary:
			_collect_func_names(opt.get("funcs", []), out)
	if out.is_empty():
		_collect_func_names(effect._funcs, out)
	return out


## 根据当前选项声明的动作方向返回选牌价值系数：+1 获得/抽牌/复制/保留，-1 弃置/移除/关闭/削弱。
static func card_selection_direction(effect: BaseEffect, option_index: int) -> float:
	var funcs := _option_funcs(effect, option_index)
	var gain_score := 0
	var loss_score := 0
	for fn in funcs:
		var fname := str(fn.get("func_name", ""))
		if fname in ["draw_card_by_card", "add_to_hand", "copy_card", "create_and_activate", "add_to_attack"]:
			gain_score += 2
		elif fname in ["discard_card", "discard_cards", "remove_card", "remove_from_game", "close_card", "set_card_closed", "delete_card", "move_to_discard"]:
			loss_score += 2
		elif fname == "set_card_concealed":
			var params: Array = fn.get("parameters", [])
			if params.size() >= 2 and params[1] is bool and bool(params[1]):
				loss_score += 1
			else:
				gain_score += 1
		elif fname.contains("discard") or fname.contains("remove_from") or fname.contains("close_card"):
			loss_score += 1
		elif fname.contains("give") or fname.contains("transfer_card"):
			loss_score += 1
	if loss_score > gain_score:
		return -1.0
	return 1.0


## 根据当前选项声明的动作方向返回选玩家策略：+1 增益（优先自己/代理），-1 减益（优先强敌），0 兼容旧公开总威力排序。
static func player_selection_direction(effect: BaseEffect, option_index: int) -> float:
	var funcs := _option_funcs(effect, option_index)
	var harm := 0
	var help := 0
	for fn in funcs:
		var fname := str(fn.get("func_name", ""))
		var params: Array = fn.get("parameters", [])
		if fname in ["defeat_player", "eliminate_player", "remove_card", "discard_card", "discard_cards", "close_card", "pay_magic", "decrease_score", "decrease_magic"]:
			harm += 2
		elif fname in ["add_score", "add_magic", "draw_card", "draw_cards", "refill_hand", "heal"]:
			help += 2
		elif fname in ["edit_power", "edit_magic", "edit_data_number"]:
			var slot: int = 2 if fname == "edit_data_number" else 1
			if params.size() > slot and (params[slot] is int or params[slot] is float):
				if float(params[slot]) < 0.0:
					harm += 1
				elif float(params[slot]) > 0.0:
					help += 1
		elif fname.contains("defeat") or fname.contains("discard") or fname.contains("decrease"):
			harm += 1
	if harm > help:
		return -1.0
	if help > harm:
		return 1.0
	return 0.0


static func _player_choice_value(target_id: int, observer: int, direction: float) -> float:
	var pwr: float = float(GetPlayerTotalPower.breakdown(target_id).get("total", 0))
	if direction == 0.0:
		return pwr
	var self_rep: int = GameDataManager.represented_id(observer)
	var is_ally: bool = (target_id == observer or GameDataManager.represented_id(target_id) == self_rep)
	if direction > 0.0:
		return (1000.0 + pwr) if is_ally else pwr
	# 有害效果：优先打高威力对手，避免选自己/己方代理
	return (-1000.0 - pwr) if is_ally else (100.0 + pwr)


static func _card_picker(cards: Array, required: Array, low: int, high: int, observer: int, direction: float) -> Dictionary:
	var valid_low: int = maxi(0, low)
	var valid_high: int = cards.size() if high == -1 else mini(high, cards.size())
	if valid_low == 0 and valid_high == 0:
		return {"ok": true, "picks": []}
	if valid_low > valid_high or required.size() > valid_high:
		return {"ok": false, "picks": []}
	var scores := _choice_card_scores(cards, observer, direction)
	var picks: Array = Planner.choose(cards, valid_low, valid_high, required, func(card): return scores.get(card, 0.0))
	if picks.size() < valid_low or picks.size() > valid_high:
		return {"ok": false, "picks": []}
	for req in required:
		if not picks.has(req):
			return {"ok": false, "picks": []}
	return {"ok": true, "picks": picks}


## 等玩家挑牌：枚举声明范围内的组合，以印刷威力作 B 档启发价值。
static func resolve_card_selection(pending: Dictionary) -> void:
	var eff: BaseEffect = pending.get("effect")
	if eff == null or not eff.runtime_source_status().ok:
		return
	var live: Dictionary = EffectManager.get_pending_card_selection()
	if live.get("effect") != eff:
		return
	pending = live
	var cards: Array = pending.get("cards", [])
	var low: int = int(pending.get("min", 1))
	var high: int = int(pending.get("max", 1))
	var required: Array = pending.get("required_cards", [])
	var option_index: int = int(pending.get("option_index", -1))
	var direction: float = card_selection_direction(eff, option_index)
	var chosen := _card_picker(cards, required, low, high, eff._trigger_player_id, direction)
	if not bool(chosen.ok):
		if bool(pending.get("allow_cancel", false)):
			EffectManager.cancel_pending_choice(eff)
		return
	EffectManager.submit_card_selection(eff, chosen.picks)


## 等玩家选位置：候选计算复用宿主的地图落点规则；没有合法位置时显式取消。
## 每战区仅比较权威查询返回的落点。特殊移动不计常规部署地利。
static func _location_value(effect: BaseEffect, location: BaseLocation) -> float:
	if preload("res://scripts/system/ai/bot_action_gate.gd").effect_spends_command_spell(effect):
		return preload("res://scripts/system/ai/bot_move_planner.gd").relocation_value(effect._trigger_player_id, location)
	return location._benefit.number


static func resolve_location_selection(pending: Dictionary, source_context: SessionContext) -> void:
	var eff: BaseEffect = pending.get("effect")
	if eff == null or not eff.runtime_source_status().ok:
		return
	var live: Dictionary = EffectManager.get_pending_location_selection()
	if live.get("effect") != eff:
		return
	pending = live
	var query = SeatsQuery.new(Builder.new(), source_context)
	var targets: Array = query.location_candidates(pending).values()
	if targets.is_empty():
		if bool(pending.get("allow_cancel", false)):
			EffectManager.cancel_pending_choice(eff)
		else:
			EffectManager.submit_location_selection(eff, null)
		return
	var picks: Array = Planner.choose(targets, 1, 1, [], func(location): return _location_value(eff, location))
	print("AI_EFFECT_ESTIMATE tier=B location_candidates=", targets.size())
	EffectManager.submit_location_selection(eff, picks[0] if not picks.is_empty() else null)


## 等玩家选目标：枚举声明人数范围，以当前总威力作 B 档启发价值。
static func resolve_player_selection(pending: Dictionary) -> void:
	var eff: BaseEffect = pending.get("effect")
	if eff == null or not eff.runtime_source_status().ok:
		return
	var live: Dictionary = EffectManager.get_pending_player_selection()
	if live.get("effect") != eff:
		return
	pending = live
	var spec: Dictionary = pending.get("spec", {})
	var candidates: Array = pending.get("candidates", [])
	var low: int = maxi(0, int(spec.get("min", 1)))
	var high: int = int(spec.get("max", low))
	var cap: int = candidates.size() if high == -1 else mini(high, candidates.size())
	if low == 0 and cap == 0:
		EffectManager.submit_player_selection(eff, [])
		return
	if low > cap:
		if bool(pending.get("allow_cancel", false)):
			EffectManager.cancel_pending_choice(eff)
		return
	var option_index: int = int(pending.get("option_index", -1))
	var direction: float = player_selection_direction(eff, option_index)
	var picks: Array = Planner.choose(candidates, low, cap, [], func(id): return _player_choice_value(int(id), eff._trigger_player_id, direction))
	EffectManager.submit_player_selection(eff, picks)


static func resolve_selection_async(kind: String, pending: Dictionary, source_context: SessionContext, tree: SceneTree) -> void:
	var effect: BaseEffect = pending.get("effect")
	if effect == null or not effect.runtime_source_status().ok:
		return
	var candidates: Array = []
	var required: Array = []
	var low: int = 1
	var high: int = 1
	var option_index: int = -1
	var allow_cancel: bool = false
	var value: Callable
	match kind:
		"cards":
			pending = EffectManager.get_pending_card_selection()
			candidates = pending.get("cards", [])
			required = pending.get("required_cards", [])
			low = maxi(0, int(pending.get("min", 1)))
			high = int(pending.get("max", 1))
			option_index = int(pending.get("option_index", -1))
			allow_cancel = bool(pending.get("allow_cancel", false))
			if low == 0 and high == 0:
				EffectManager.submit_card_selection(effect, [])
				return
			var direction := card_selection_direction(effect, option_index)
			var scores := _choice_card_scores(candidates, effect._trigger_player_id, direction)
			value = func(card): return scores.get(card, 0.0)
		"players":
			pending = EffectManager.get_pending_player_selection()
			candidates = pending.get("candidates", [])
			low = maxi(0, int(pending.get("spec", {}).get("min", 1)))
			high = int(pending.get("spec", {}).get("max", low))
			option_index = int(pending.get("option_index", -1))
			allow_cancel = bool(pending.get("allow_cancel", false))
			if low == 0 and high == 0:
				EffectManager.submit_player_selection(effect, [])
				return
			var pdir := player_selection_direction(effect, option_index)
			value = func(id): return _player_choice_value(int(id), effect._trigger_player_id, pdir)
		"location":
			pending = EffectManager.get_pending_location_selection()
			option_index = int(pending.get("option_index", -1))
			allow_cancel = bool(pending.get("allow_cancel", false))
			candidates = SeatsQuery.new(Builder.new(), source_context).location_candidates(pending).values()
			if candidates.is_empty():
				if allow_cancel:
					EffectManager.cancel_pending_choice(effect)
				else:
					EffectManager.submit_location_selection(effect, null)
				return
			value = func(location): return _location_value(effect, location)
		_:
			return
	if pending.get("effect") != effect:
		return
	var result: Dictionary = await Planner.choose_async(candidates, low, high, required, value, tree)
	if result.cancelled or not effect.runtime_source_status().ok:
		return
	# 分帧后重读当前等待，防止嵌套/替换选择导致提交给旧请求
	var live: Dictionary
	match kind:
		"cards": live = EffectManager.get_pending_card_selection()
		"players": live = EffectManager.get_pending_player_selection()
		"location": live = EffectManager.get_pending_location_selection()
	if live.get("effect") != effect or int(live.get("option_index", -1)) != option_index:
		return
	var picks: Array = result.group.get("cards", [])
	var cap: int = candidates.size() if high == -1 else mini(high, candidates.size())
	if kind != "location" and (picks.size() < low or picks.size() > cap):
		if allow_cancel:
			EffectManager.cancel_pending_choice(effect)
		return
	print("AI_EFFECT_ESTIMATE tier=B selection=", kind, " nodes=", result.nodes)
	match kind:
		"cards": EffectManager.submit_card_selection(effect, picks)
		"players": EffectManager.submit_player_selection(effect, picks)
		"location": EffectManager.submit_location_selection(effect, picks[0] if not picks.is_empty() else null)
