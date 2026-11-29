extends RefCounted

## 只校验本次待答描述。树节点可以是活对象或存档号，不读取全局局面。
## 边按 [子, 父] 表示，根没有入边；审计成员不必都仍有事务绑定。
static func valid(root, origin, choice, members:Array, audited:Array, edges:Array) -> bool:
	var nodes := {}
	for node in audited:
		if node == null or nodes.has(node): return false
		nodes[node] = true
	if not nodes.has(root) or not nodes.has(origin) or edges.size() != nodes.size() - 1: return false
	var bound := {}
	for node in members:
		if not nodes.has(node) or bound.has(node): return false
		bound[node] = true
	if not bound.has(root) or not bound.has(choice): return false
	var parents := {}
	for edge in edges:
		if not edge is Array or edge.size() != 2: return false
		var child = edge[0]
		var parent = edge[1]
		if not nodes.has(child) or not nodes.has(parent) or child == root or parents.has(child): return false
		parents[child] = parent
	# 每个节点只走一次，不递归，长链也不消耗调用栈。
	var connected := {}
	connected[root] = true
	for node in nodes:
		var path := {}
		var cursor = node
		while not connected.has(cursor):
			if path.has(cursor) or not parents.has(cursor): return false
			path[cursor] = true
			cursor = parents[cursor]
		connected.merge(path)
	return true
