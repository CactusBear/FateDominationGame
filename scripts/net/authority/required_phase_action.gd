extends RefCounted

## 只提出一个当前合法的命令。每次答复后等权威发布新视图，再决定是否还有必做项。
static func next(host, seat: int, forced_id: int) -> Dictionary:
	var pending: Dictionary = host.seat_query.pending(seat)
	if not pending.is_empty(): return answer(pending, forced_id)
	if seat != GameProgress.current_player_id or EffectManager.is_waiting_for_choice(): return {}
	var actions: Dictionary = host.seat_query.actions(seat)
	if actions.get("can_end", false): return {"kind":"end_action", "args":{}}
	if not actions.get("deploy_areas", []).is_empty():
		return {"kind":"deploy", "args":{"area":actions.deploy_areas[0]}}
	# 只有当前完成条件明确指名的合法能力才属于必选操作。
	for effect in actions.get("effects", []):
		if effect.required: return {"kind":"activate", "args":{"effect":effect.id}}
	if actions.get("cards", []).is_empty(): return {}
	var payment: Dictionary = host.seat_query.payment_quote(seat)
	var group := RegularPlay.Queries.minimum_group(seat, payment)
	if group.is_empty(): return {}
	var ids: Array = group.cards.map(func(card): return host.builder.ids.id_for(card))
	return {"kind":"play_group", "args":{"cards":ids, "hidden":group.hidden}}

static func answer(pending: Dictionary, forced_id: int = -1) -> Dictionary:
	var args := {"effect":pending.effect}
	if pending.allow_cancel and pending.effect != forced_id:
		return {"kind":"cancel_choice", "args":args}
	var kind: String = pending.kind
	match kind:
		"active_choice":
			if pending.options.is_empty():
				args.activate = true
			else:
				for option in pending.options:
					if not option.available: continue
					var choice := {"index":option.index, "count":1}
					if option.has("quantity_range"): choice.quantity = option.quantity_range[0]
					return {"kind":"option_choice", "args":{"effect":pending.effect, "choices":[choice]}}
				return {}
		"location_choice":
			if pending.areas.is_empty(): return {}
			args.area = pending.areas[0]
		"player_choice":
			if pending.players.size() < pending.min: return {}
			args.players = pending.players.slice(0, pending.min)
		"card_choice":
			args.cards = pending.required.duplicate()
			for id in pending.cards:
				if args.cards.size() >= pending.min: break
				if not args.cards.has(id): args.cards.append(id)
			if args.cards.size() < pending.min: return {}
		_:
			return {}
	return {"kind":kind, "args":args}
