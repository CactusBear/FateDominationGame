extends RefCounted

const MAX_LOOP_ITERATIONS := 4096
const DRAW := "draw_card_from_pl_deck_to_hand"
const OPERATIONS := ["edit_score", "edit_magic", DRAW]
const TARGETS := ["first_active", "all_active"]

static func prepare(value: Variant, phases: Array, path: String) -> Dictionary:
	if value == null: return {"ok":true, "value":{}}
	if not value is Dictionary or value.size() != 2 or not value.get("entry") is String or not value.get("nodes") is Dictionary:
		return _invalid(path, "需要入口与节点表")
	var nodes: Dictionary = value.nodes
	var phase_ids := phases.map(func(phase): return phase.name)
	var links := {}
	var phase_nodes := {}
	for id in nodes:
		var node = nodes[id]
		if not id is String or id.is_empty() or not node is Dictionary: return _invalid(path, "节点标识或节点无效")
		match node.get("type"):
			"stage":
				var phase = node.get("phase")
				if node.size() != 3 or not phase_ids.has(phase) or phase_nodes.has(phase):
					return _invalid(path, "%s 阶段未知或重复" % id, id)
				phase_nodes[phase] = id
				links[id] = [node.get("next")]
			"operation":
				var key = node.get("func_name")
				if key not in OPERATIONS or AllOperations.get_entry(key).is_empty():
					return _invalid(path, "%s.func_name 请使用已支持的流程操作" % id, id)
				if node.get("target") not in TARGETS:
					return _invalid(path, "%s.target 请指定首位或全体存活玩家" % id, id)
				if key == DRAW:
					if node.size() != 4: return _invalid(path, "%s 每次抽一张牌，无需数量" % id, id)
				else:
					var amount = node.get("amount")
					if node.size() != 5 or not (amount is int or amount is float) or not _threshold(absf(amount)):
						return _invalid(path, "%s.amount 请提供有符号整数变化量" % id, id)
				links[id] = [node.get("next")]
			"condition":
				var threshold = node.get("minimum")
				if node.size() != 5 or node.get("query") not in ["round", "active_players"] or not _threshold(threshold):
					return _invalid(path, "%s 只读条件无效" % id, id)
				links[id] = [node.get("if_true"), node.get("if_false")]
			"loop":
				if node.size() != 4 or not _threshold(node.get("count")) or node.count > MAX_LOOP_ITERATIONS:
					return _invalid(path, "%s 循环次数无效" % id, id)
				links[id] = [node.get("body"), node.get("next")]
			"choice":
				var choices = node.get("options")
				if node.size() != 3 or not _text(node.get("prompt")) or not choices is Array or choices.is_empty():
					return _invalid(path, "%s 玩家选择声明无效" % id, id)
				var targets := []
				var option_ids := {}
				for option in choices:
					if not option is Dictionary or option.size() != 3 or not _text(option.get("id")) \
							or not _text(option.get("label")) or option_ids.has(option.id):
						return _invalid(path, "%s 选项标识、标题或字段无效" % id, id)
					option_ids[option.id] = true
					targets.append(option.get("next"))
				links[id] = targets
			"end":
				if node.size() != 1: return _invalid(path, "%s 结束节点含未知字段" % id, id)
				links[id] = []
			_:
				return _invalid(path, "%s 节点行为未知" % id, id)
	if not nodes.has(value.entry): return _invalid(path, "入口节点不存在")
	for id in links:
		for target in links[id]:
			if not target is String or not nodes.has(target): return _invalid(path, "%s 的连线目标不存在" % id, id)
	var reachable := {}
	var pending := [value.entry]
	while not pending.is_empty():
		var id = pending.pop_back()
		if reachable.has(id): continue
		reachable[id] = true
		pending.append_array(links[id])
	if reachable.size() != nodes.size():
		for id in nodes:
			if not reachable.has(id): return _invalid(path, "存在不可达节点 %s" % id, id)
	var incoming := {}
	for id in links: incoming[id] = 0
	for id in links:
		for target in _unbounded_links(nodes[id], links[id]): incoming[target] += 1
	pending = []
	for id in incoming:
		if incoming[id] == 0: pending.append(id)
	var visited := 0
	var predecessors := {}
	while not pending.is_empty():
		var id = pending.pop_back()
		visited += 1
		for target in _unbounded_links(nodes[id], links[id]):
			if not predecessors.has(target): predecessors[target] = []
			predecessors[target].append(id)
			incoming[target] -= 1
			if incoming[target] == 0: pending.append(target)
	if visited != nodes.size():
		for id in incoming:
			if incoming[id] > 0: return _invalid(path, "存在未声明循环边界的回路 %s" % id, id)
	var flow := {"entry":value.entry,"nodes":nodes.duplicate(true),"phase_nodes":phase_nodes}
	var nested := {}
	for id in nodes:
		if nodes[id].type != "loop": continue
		var children := _nested_loops(id, nodes, links, predecessors)
		if not children.is_empty(): nested[id] = children
	if not nested.is_empty(): flow.nested = nested
	return {"ok":true, "value":flow}


# 只重置从循环体可达且沿普通连线能回到本循环的子循环，排除祖先和提前退出的分支。
static func _nested_loops(id: String, nodes: Dictionary, links: Dictionary, predecessors: Dictionary) -> Array:
	var returning := {}
	var pending := [id]
	while not pending.is_empty():
		var cursor = pending.pop_back()
		if returning.has(cursor): continue
		returning[cursor] = true
		pending.append_array(predecessors.get(cursor, []))
	returning.erase(id)
	var children := []
	pending.append(nodes[id].body)
	while not pending.is_empty():
		var cursor = pending.pop_back()
		if not returning.erase(cursor): continue
		if nodes[cursor].type == "loop": children.append(cursor)
		pending.append_array(_unbounded_links(nodes[cursor], links[cursor]))
	return children


static func _unbounded_links(node: Dictionary, links: Array) -> Array:
	return [links[1]] if node.type == "loop" else links


static func next_phase(flow: Dictionary, phases: Array, current: int, round_number: int, active_players: int) -> int:
	if flow.is_empty(): return current + 1
	return traverse(flow, phases, current, round_number, active_players, {}).get("stage", -1)


static func parameters(node: Dictionary, id: int) -> Array:
	if node.func_name == DRAW: return [0, id]
	return [null, BaseNumber.new(int(node.amount)), id]


static func traverse(flow: Dictionary, phases: Array, current: int, round_number: int, active_players: int, state: Dictionary, checkpoint: Callable = Callable()) -> Dictionary:
	var cursor: String = flow.entry
	var counts: Dictionary = state.get("counts", {}).duplicate()
	var last_loop: String = state.get("loop", "")
	if not state.has("cursor") and current >= 0 and current < phases.size():
		var id = flow.phase_nodes.get(phases[current].name)
		if id == null: return {"stage":phases.size(), "counts":counts}
		cursor = flow.nodes[id].next
	cursor = state.get("cursor", cursor)
	while true:
		var node: Dictionary = flow.nodes[cursor]
		if checkpoint.is_valid() and not checkpoint.call():
			return {"paused":true, "cursor":cursor, "counts":counts, "loop":last_loop,
				"iteration":counts.get(cursor if node.type == "loop" else last_loop, 0)}
		match node.type:
			"stage":
				for index in phases.size():
					if phases[index].name == node.phase: return {"stage":index, "counts":counts}
				return {"stage":phases.size(), "counts":counts}
			"condition":
				var value := round_number if node.query == "round" else active_players
				cursor = node.if_true if value >= node.minimum else node.if_false
			"loop":
				last_loop = cursor
				var iteration: int = counts.get(cursor, 0)
				if iteration >= node.count:
					cursor = node.next
				else:
					for child in flow.get("nested", {}).get(cursor, []): counts.erase(child)
					counts[cursor] = iteration + 1
					cursor = node.body
			"operation":
				return {"operation":true,"cursor":cursor,"counts":counts,"loop":last_loop,"iteration":counts.get(last_loop, 0)}
			"choice":
				return {"waiting":true,"cursor":cursor,"counts":counts,"loop":last_loop}
			"end": return {"stage":phases.size(), "counts":counts}
			_: return {"stage":phases.size(), "counts":counts}
	return {"stage":phases.size(), "counts":counts}


static func _threshold(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value) and floor(value) == value and value >= 0 and value <= 2147483647


static func _text(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty()


static func _invalid(path: String, reason: String, node_id: String = "") -> Dictionary:
	return {"ok":false, "error":"%s.phase_flow: %s" % [path, reason], "node_id":node_id}
