extends RefCounted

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
					return _invalid(path, "%s 阶段未知或重复" % id)
				phase_nodes[phase] = id
				links[id] = [node.get("next")]
			"condition":
				var threshold = node.get("minimum")
				if node.size() != 5 or node.get("query") not in ["round", "active_players"] or not _threshold(threshold):
					return _invalid(path, "%s 只读条件无效" % id)
				links[id] = [node.get("if_true"), node.get("if_false")]
			"end":
				if node.size() != 1: return _invalid(path, "%s 结束节点含未知字段" % id)
				links[id] = []
			_:
				return _invalid(path, "%s 节点行为未知" % id)
	if not nodes.has(value.entry): return _invalid(path, "入口节点不存在")
	for id in links:
		for target in links[id]:
			if not target is String or not nodes.has(target): return _invalid(path, "%s 的连线目标不存在" % id)
	var reachable := {}
	var pending := [value.entry]
	while not pending.is_empty():
		var id = pending.pop_back()
		if reachable.has(id): continue
		reachable[id] = true
		pending.append_array(links[id])
	if reachable.size() != nodes.size(): return _invalid(path, "存在不可达节点")
	var incoming := {}
	for id in links: incoming[id] = 0
	for id in links:
		for target in links[id]: incoming[target] += 1
	pending = [value.entry] if incoming[value.entry] == 0 else []
	var visited := 0
	while not pending.is_empty():
		var id = pending.pop_back()
		visited += 1
		for target in links[id]:
			incoming[target] -= 1
			if incoming[target] == 0: pending.append(target)
	if visited != nodes.size(): return _invalid(path, "存在未声明循环边界的回路")
	return {"ok":true, "value":{"entry":value.entry,"nodes":nodes.duplicate(true),"phase_nodes":phase_nodes}}


static func next_phase(flow: Dictionary, phases: Array, current: int, round_number: int, active_players: int) -> int:
	if flow.is_empty(): return current + 1
	var cursor: String = flow.entry
	if current >= 0 and current < phases.size():
		var id = flow.phase_nodes.get(phases[current].name)
		if id == null: return phases.size()
		cursor = flow.nodes[id].next
	for step in flow.nodes.size():
		var node: Dictionary = flow.nodes[cursor]
		match node.type:
			"stage":
				for index in phases.size():
					if phases[index].name == node.phase: return index
				return phases.size()
			"condition":
				var value := round_number if node.query == "round" else active_players
				cursor = node.if_true if value >= node.minimum else node.if_false
			"end": return phases.size()
	return phases.size()


static func _threshold(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value) and floor(value) == value and value >= 0 and value <= 2147483647


static func _invalid(path: String, reason: String) -> Dictionary:
	return {"ok":false, "error":"%s.phase_flow: %s" % [path, reason]}
