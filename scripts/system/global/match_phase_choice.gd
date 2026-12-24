extends RefCounted

static func request(gp, node: Dictionary, context: SessionContext) -> Dictionary:
	var active := GameDataManager.get_active_player_ids()
	var players: Array = gp.get_ordered_player_ids().filter(func(id): return active.has(id))
	if players.is_empty(): return {"ok":false}
	var options: Array = node.options.map(func(option): return {"shown_option_name":option.label,"funcs":[],"allow_cancel":false})
	var operation: Dictionary = gp.start_progress_operation("ask_player_option", [options, node.prompt, players[0], 1], context)
	var outcome: Dictionary = await gp.wait_progress_operation(operation)
	if not outcome.ok or not outcome.value is BaseEffect: return {"ok":false}
	return resolve(node, outcome.value)


static func resolve(node: Dictionary, choice: BaseEffect) -> Dictionary:
	var uses: Dictionary = choice._option_use_counts
	if uses.size() != 1: return {"ok":false}
	var index = uses.keys()[0]
	if not index is int or index < 0 or index >= node.options.size(): return {"ok":false}
	return {"ok":true,"next":node.options[index].next}
