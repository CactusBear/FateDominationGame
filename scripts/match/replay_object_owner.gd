extends RefCounted

## 初始表对象归属翻译：给定出错对象的编号，沿「谁引用了它」向上找所属的操作/效果/卡牌，把编号翻成可读名字。
## 只读表数据（对象行、字段字典、值字典、操作字典），不碰活对象与单例，不创建任何东西。
## 哪些类型算卡牌/效果/操作由调用方用 roles 传入（由外到内：第一项是最外层，到达它就不再向上找）；
## 条数上限也由调用方传入。找不到持有者时如实标「未定位」，不按名字猜。

const Schema = preload("res://scripts/match/replay_state_schema.gd")

## roles 每项 [声明类型名, 角色键]；角色键同时是输出字典的键，与 EffectDescriptorCheck.problem_text 的 card/effect/operation 一致。
const DEFAULT_ROLES := [["BaseCard", "card"], ["BaseEffect", "effect"], ["BaseFunc", "operation"]]
const DEFAULT_LIMIT := 8


## ids：出错对象编号；base：每条结果都带上的公共字段（如 reason/path）。
## 返回 {"problems":[{<base>, <各角色键>:名字或"", "object_id":出错编号, "located":是否到达最外层角色}], "truncated":bool}
## 同一出错对象只要有一条路径到达最外层角色，就只列这些路径；全都到不了才列「未定位」的（同名合并）。
static func locate(table, ids:Array, roles:Array, limit:int, base:Dictionary = {}) -> Dictionary:
	var result:Dictionary = {"problems": [], "truncated": false}
	var index:Dictionary = _index(table)
	var top:String = str(roles[0][1]) if not roles.is_empty() else ""
	var emitted:Dictionary = {}
	for start in ids:
		var located:Array = []
		var floating:Array = []
		var seen:Dictionary = {}
		var queue:Array = [{"node": int(start), "state": {}}]
		while not queue.is_empty():
			var item:Dictionary = queue.pop_front()
			var node:int = item.node
			var state:Dictionary = item.state.duplicate()
			if index.rows.has(node):
				var role:String = _role(str(index.rows[node].type), roles)
				if role != "" and not state.has(role):
					state[role] = {"id": node, "label": _label(index, node, role)}
			var parents:Array = index.parents.get(node, [])
			var reached:bool = top != "" and state.has(top)
			if reached or parents.is_empty():
				(located if reached else floating).append(_problem(base, roles, state, int(start), reached))
				continue
			for parent in parents:
				var route:String = str(parent) + "|" + JSON.stringify(_state_ids(state, roles))
				if seen.has(route):
					continue
				seen[route] = true
				queue.append({"node": int(parent), "state": state})
		if located.is_empty() and floating.is_empty():
			floating.append(_problem(base, roles, {}, int(start), false))
		for problem in (located if not located.is_empty() else floating):
			var key:String = JSON.stringify([problem.object_id, _labels(problem, roles)])
			if emitted.has(key):
				continue
			if result.problems.size() >= limit:
				result.truncated = true
				return result
			emitted[key] = true
			result.problems.append(problem)
	return result


static func extract_object_ids(text_or_path:String) -> Array:
	var ids:Array = []
	var from:int = 0
	while true:
		var hit:int = text_or_path.find("objects[", from)
		if hit < 0:
			break
		var start:int = hit + 8
		var close:int = text_or_path.find("]", start)
		if close < 0:
			break
		var digits:String = text_or_path.substr(start, close - start)
		if digits.is_valid_int():
			var id:int = digits.to_int()
			if id > 0 and not ids.has(id):
				ids.append(id)
		from = close + 1
	return ids


## 玩家可读文案：有归属时复用 EffectDescriptorCheck.problem_text；无归属时给出对象编号与路径，不猜。
static func text(result:Dictionary) -> String:
	var lines:PackedStringArray = []
	for problem in result.get("problems", []):
		var reason:String = str(problem.get("reason", ""))
		var where:String = "对象 " + str(problem.get("object_id", 0))
		if str(problem.get("path", "")) != "":
			where += "，路径 " + str(problem.path)
		if str(problem.get("card", "")) == "" and str(problem.get("effect", "")) == "" and str(problem.get("operation", "")) == "":
			lines.append("无法定位所属卡牌/效果（%s）：%s" % [where, reason])
		else:
			lines.append(EffectDescriptorCheck.problem_text(problem) + "（" + where + ("" if bool(problem.get("located", false)) else "，未找到所属卡牌") + "）")
	if bool(result.get("truncated", false)):
		lines.append("…还有更多涉及项未列出")
	return "\n".join(lines)


static func _problem(base:Dictionary, roles:Array, state:Dictionary, start:int, reached:bool) -> Dictionary:
	var problem:Dictionary = base.duplicate()
	for pair in roles:
		var role:String = str(pair[1])
		problem[role] = str(state[role].label) if state.has(role) else ""
	problem["object_id"] = start
	problem["located"] = reached
	return problem


static func _labels(problem:Dictionary, roles:Array) -> Array:
	var labels:Array = []
	for pair in roles:
		labels.append(problem.get(str(pair[1]), ""))
	return labels


static func _state_ids(state:Dictionary, roles:Array) -> Array:
	var ids:Array = []
	for pair in roles:
		ids.append(state[str(pair[1])].id if state.has(str(pair[1])) else 0)
	return ids


static func _role(type_name:String, roles:Array) -> String:
	for pair in roles:
		if Schema.inherits_type(type_name, str(pair[0])):
			return str(pair[1])
	return ""


## 操作角色取操作字典里的名字；其余取显示名，显示名为空再取内部名（与 BaseObject.get_shown_name 同口径）。
static func _label(index:Dictionary, id:int, role:String) -> String:
	var named:Dictionary = index.rows[id].named
	if role == "operation" and named.get("operation") is int:
		var at:int = int(named.operation) - 1
		if at >= 0 and at < index.operations.size():
			return str(index.operations[at])
	for key in ["_shown_name", "_name"]:
		var name:String = _string(index, named.get(key))
		if name != "":
			return name
	return ""


static func _string(index:Dictionary, code) -> String:
	if not (code is Array and code.size() >= 2 and str(code[0]) == "v"):
		return ""
	var at:int = int(code[1]) - 1
	var values:Array = index.values
	if at < 0 or at >= values.size() or not values[at] is Array or values[at].size() < 2:
		return ""
	return str(values[at][1]) if str(values[at][0]) in ["String", "StringName"] else ""


## 一次扫描：对象行（类型名＋按字段名取内容）与「被谁引用」反查表。表形状不对就返回空索引，调用方得到「未定位」。
static func _index(table) -> Dictionary:
	var index:Dictionary = {"rows": {}, "parents": {}, "values": [], "operations": []}
	if not table is Dictionary or not table.get("dictionaries") is Dictionary or not table.get("objects") is Array:
		return index
	var dictionaries:Dictionary = table.dictionaries
	var types:Array = dictionaries.get("types", [])
	var definitions:Array = dictionaries.get("fields", [])
	index.values = dictionaries.get("values", [])
	index.operations = dictionaries.get("operations", [])
	for row in table.objects:
		if not row is Array or row.size() < 3 or not row[2] is Array:
			continue
		var type_at:int = int(row[1]) - 1
		if type_at < 0 or type_at >= types.size():
			continue
		var id:int = int(row[0])
		var named:Dictionary = {}
		for field in row[2]:
			if not field is Array or field.size() < 2:
				continue
			var definition_at:int = int(field[0]) - 1
			if definition_at < 0 or definition_at >= definitions.size() or not definitions[definition_at] is Array or definitions[definition_at].size() < 3:
				continue
			var definition:Array = definitions[definition_at]
			named[str(definition[1])] = field[1]
			for target in _targets(str(definition[2]), field[1]):
				if not index.parents.has(target):
					index.parents[target] = []
				index.parents[target].append(id)
		index.rows[id] = {"type": str(types[type_at]), "named": named}
	return index


static func _targets(kind:String, content) -> Array:
	var targets:Array = []
	match kind:
		"value":
			_add_ref(targets, content)
		"list":
			if content is Array:
				for code in content:
					_add_ref(targets, code)
		"pairs":
			if content is Array:
				for pair in content:
					if pair is Array:
						for code in pair:
							_add_ref(targets, code)
	return targets


static func _add_ref(targets:Array, code) -> void:
	if code is Array and code.size() >= 2 and str(code[0]) == "r":
		targets.append(int(code[1]))
