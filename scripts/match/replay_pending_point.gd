extends RefCounted

## 单个完整根步的待答描述；不分配新号，不保存会话或可执行对象。
const KEY := "pending_transaction"
const ROLES := ["choice", "origin_root", "root"]
const ParentPoint = preload("res://scripts/match/replay_parent_point.gd")
const Relations = preload("res://scripts/match/pending_relation_tree.gd")
const AiPoint = preload("res://scripts/match/replay_ai_point.gd")
const RandomPoint = preload("res://scripts/match/replay_random_checkpoint.gd")
const MISMATCH := "存档停在需要选择的时刻，但记录对不上，已拒绝读取。原存档未改动。"
const UNSUPPORTED := "存档停在暂时无法恢复的时刻，无法继续。原存档未改动。"

static func encode(desc:Dictionary, number:Callable) -> Dictionary:
	if desc.get("kind") == "single_parent":
		var transaction := encode(desc.transaction, number)
		var parent := ParentPoint.encode(desc.state, desc.mode, number)
		if transaction.get("kind") != "single" or parent.is_empty():
			return {"kind":"unsupported", "reason":"待答父调用的现场或共享引用无法完整保存"}
		return {"kind":"single_parent", "transaction":transaction, "parent":parent}
	if desc.get("kind") != "single":
		return desc.duplicate() if valid(desc) else {}
	var out := {"kind":"single", "share_variables":desc.get("share_variables")}
	for role in ROLES:
		if not desc.get(role) is BaseEffect: return {}
		out[role] = number.call(desc[role])
	for field in ["members", "audit_members"]:
		if not desc.get(field) is Array: return {}
		out[field] = []
		for member in desc[field]:
			if not member is BaseEffect: return {}
			out[field].append(number.call(member))
	if not desc.get("edges") is Array: return {}
	out["edges"] = []
	for edge in desc.edges:
		if not edge is Array or edge.size() != 2 or not edge[0] is BaseEffect or not edge[1] is BaseEffect: return {}
		out.edges.append([number.call(edge[0]), number.call(edge[1])])
	return out if valid(out) else {}

static func valid(point) -> bool:
	if not point is Dictionary: return false
	match point.get("kind"):
		"none": return point.size() == 1
		"unsupported": return point.size() == 2 and point.get("reason") is String and not point.reason.is_empty()
		"single_parent":
			return point.size() == 3 and point.get("parent") is Dictionary and point.get("transaction") is Dictionary and point.transaction.get("kind") == "single" and valid(point.transaction)
		"single":
			if point.size() != 8 or not point.get("share_variables") is bool or not point.get("edges") is Array: return false
			for field in ["members", "audit_members"]:
				if not point.get(field) is Array: return false
				var seen := {}
				for id in point[field]:
					if not id is int or id <= 0 or seen.has(id): return false
					seen[id] = true
				if not seen.has(point.get("root")): return false
			for role in ROLES:
				if not point.get(role) is int or point[role] <= 0: return false
			for edge in point.edges:
				if not edge is Array or edge.size() != 2 or not edge[0] is int or not edge[1] is int: return false
			return Relations.valid(point.root, point.origin_root, point.choice, point.members, point.audit_members, point.edges)
	return false

static func decode(point, bindings:Dictionary) -> Dictionary:
	if not valid(point): return {}
	if point.kind == "single_parent":
		var transaction := decode(point.transaction, bindings)
		var state := ParentPoint.decode(point.parent, bindings)
		if transaction.is_empty() or state.is_empty(): return {}
		if not is_same(transaction.choice, state.choice) or not is_same(transaction.origin_root, state.run.effect): return {}
		if not transaction.edges.has([state.choice, state.run.effect]): return {}
		return {"kind":"single_parent", "transaction":transaction,"mode":point.parent.mode,"state":state}
	if point.kind != "single": return point.duplicate()
	var object_ids := {}
	for id in [point.choice, point.origin_root, point.root] + point.members + point.audit_members:
		var target = bindings.get(id)
		if not target is BaseEffect or object_ids.get(target, id) != id: return {}
		object_ids[target] = id
	var out := {"kind":"single", "share_variables":point.share_variables}
	for role in ROLES:
		var effect = bindings.get(point[role])
		if not effect is BaseEffect: return {}
		out[role] = effect
	for field in ["members", "audit_members"]:
		out[field] = []
		for id in point[field]:
			var member = bindings.get(id)
			if not member is BaseEffect or out[field].has(member): return {}
			out[field].append(member)
	out["edges"] = []
	for edge in point.edges: out.edges.append([bindings[edge[0]], bindings[edge[1]]])
	return out

## 随机检查点已由调用者先验证在完整根步末。编号 0 的初始表由初始图安装器处理。
static func collect(records:Array, root_marker:String) -> Dictionary:
	var points:Array = [null]
	for i in range(records.size()):
		var row:Dictionary = records[i]
		if i > 0 and row.has(root_marker):
			if not valid(row.get(KEY)):
				push_warning("完整根步缺少或含无效待答描述: %d" % points.size())
				return {"error":MISMATCH}
			points.append(row[KEY])
		elif row.has(KEY): return {"error":"待答描述不在完整根步末: %d" % i}
	return {"error":"", "points":points}

## 保存确认与恢复共用同一组根步位置；不安装局面，不重跑规则。
static func archive_points(records:Array) -> Dictionary:
	var random_points:Dictionary = RandomPoint.collect(records)
	if not random_points.error.is_empty(): return random_points
	var ai:Array = []
	for row in records:
		if row.has(RandomPoint.KEY):
			if not AiPoint.valid(row.get(AiPoint.KEY)): return {"error":"缺少或无效的 AI 尝试检查点"}
			ai.append(row[AiPoint.KEY])
		elif row.has(AiPoint.KEY): return {"error":"AI 尝试检查点不在完整根步边界"}
	var pending:Dictionary = collect(records, RandomPoint.KEY)
	if not pending.error.is_empty(): return pending
	return {"error":"", "random":random_points.points, "pending":pending.points, "ai":ai}

## 第零步的初始表没有待答描述，实际恢复由初始图安装器负责。
static func unsupported_reason(point) -> String:
	return str(point.reason) if point is Dictionary and point.get("kind") == "unsupported" else ""
