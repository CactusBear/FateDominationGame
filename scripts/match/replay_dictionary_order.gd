extends RefCounted

## 字典键依赖排序：容器作为字典键时，hash 依赖其内容，必须先填完键可达的字典，再插入使用它的字典。
## 只做这一件事，不认识初始表行或出生条目的形状：调用方用 edges 回调说明"某节点引用了谁、走哪条字段路径"。
## 初始表重建（replay_initial_rebuild.gd）与出生条目工厂共用。


## nodes：{编号: 该节点是否是字典类（会按内容 hash 插入键）}。只有字典类节点参与排序与成环判定，
##        数组等其它节点只作为"键可达路径"上的中转，由 edges 回调给出它们的出边。
## edges：Callable(id:int, keys_only:bool) -> Array，每项 [目标编号, 字段路径]。
##        keys_only=true 只返回"作为字典键的引用"；false 返回全部引用（键和值、数组元素等）。
## 返回 {ok, error, order} 或失败时 {ok:false, error, cycle_ids, cycle_paths}（形状与原重建器一致）。
static func order(nodes: Dictionary, edges: Callable) -> Dictionary:
	var remaining: Dictionary = {}
	var dependents: Dictionary = {}
	var dependencies_by_id: Dictionary = {}
	var routes: Dictionary = {}
	var ready: Array = []
	for id in nodes:
		if not nodes[id]: continue
		var dependencies: Dictionary = {}
		var pending: Array = []
		var visited: Dictionary = {}
		for edge in edges.call(id, true):
			if visited.has(edge[0]): continue
			visited[edge[0]] = [id, edge[1]]
			pending.append(edge[0])
		while not pending.is_empty():
			var target: int = pending.pop_back()
			if nodes.get(target, false):
				dependencies[target] = true
			for edge in edges.call(target, false):
				if visited.has(edge[0]): continue
				visited[edge[0]] = [target, edge[1]]
				pending.append(edge[0])
		dependencies_by_id[id] = dependencies
		routes[id] = visited
		remaining[id] = dependencies.size()
		if dependencies.is_empty(): ready.append(id)
		for dependency in dependencies:
			if not dependents.has(dependency): dependents[dependency] = []
			dependents[dependency].append(id)
	var cursor: int = 0
	while cursor < ready.size():
		var id: int = ready[cursor]
		cursor += 1
		for parent in dependents.get(id, []):
			remaining[parent] -= 1
			if remaining[parent] == 0: ready.append(parent)
	if ready.size() != remaining.size():
		# 每个未排完节点仍依赖另一未排完节点；沿依赖找到真环，不把入边误报。
		var id: int = 0
		for candidate in remaining:
			if remaining[candidate] > 0:
				id = candidate
				break
		var active: Dictionary = {}
		var chain: Array = []
		while not active.has(id):
			active[id] = chain.size()
			chain.append(id)
			for dependency in dependencies_by_id[id]:
				if remaining[dependency] > 0:
					id = dependency
					break
		var ids: Dictionary = {}
		var paths: Array = []
		for i in range(active[id], chain.size()):
			var source: int = chain[i]
			var target: int = chain[i + 1] if i + 1 < chain.size() else id
			var segment: Array = []
			while true:
				ids[target] = true
				var step: Array = routes[source][target]
				segment.push_front(step[1])
				target = step[0]
				if target == source: break
			paths.append_array(segment)
		return {"ok": false, "error": "字典键依赖环无法按稳定键建立", "cycle_ids": ids.keys(), "cycle_paths": paths}
	return {"ok": true, "error": "", "order": ready}
