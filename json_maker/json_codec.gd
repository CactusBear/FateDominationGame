class_name JsonCodec
extends RefCounted

## 积木模型 ⇄ 游戏 JSON 的无损编解码器（保留原版 node.t / slot.s 契约）。
## - D1 + B-01：容器位单对象 desc 解码时自动提升为单步 script（回编为规范单元素数组）；
## - D5 + B-22：废弃 method（sub_func），历史非法 JSON 解码为 raw 并标 deprecated_sub_func；
## - B-10：支持含占位符的普通字典 dict 槽与递归占位符检测；
## - 回编与变量统计委托给 JsonCodecEncoder。

var container_params:Dictionary = {}
var option_params:Dictionary = {}


func _init(containers:Dictionary = {}, options:Dictionary = {}) -> void:
	container_params = containers
	option_params = options


func decode_list(raw:Array, scope = null) -> Array:
	var stats := var_stats(raw if scope == null else scope)
	return _decode_list(raw, stats)


func _decode_list(raw:Array, stats:Dictionary) -> Array:
	var plain:Array = []
	for item in raw:
		plain.append(_decode_block(item, stats))
	var folded := _fold(plain, stats)
	var normalized = _normalize_promoted_containers(raw)
	if same(encode_list(folded, {"next": 1 << 30, "reads": read_vars(folded)}), normalized):
		return folded
	return plain


func _decode_block(raw, stats:Dictionary) -> Dictionary:
	if not raw is Dictionary:
		return {"t": "raw", "v": raw}
	if raw.has("sub_func"):
		return {"t": "raw", "v": raw.duplicate(true), "deprecated_sub_func": true}
	if not raw.has("func_name"):
		return {"t": "raw", "v": raw}
	var node := {
		"t": "op",
		"func": str(raw.func_name),
		"keys": raw.keys(),
		"extra": {},
		"var": int(raw.get("var_index", -1)),
		"cond": null
	}
	var params:Array = []
	var raw_params = raw.get("parameters", [])
	if raw_params is Array:
		for i in raw_params.size():
			params.append(_decode_slot(raw_params[i], stats, node.func, i))
	node.params = params
	if raw.has("condition"):
		node.cond = _decode_slot(raw.condition, stats, "", -1)
	for key in raw:
		if not key in ["func_name", "parameters", "var_index", "condition"]:
			node.extra[key] = raw[key]
	return node


func _decode_slot(value, stats:Dictionary, func_name:String, index:int) -> Dictionary:
	var declared:bool = container_params.get(func_name, []).has(index)
	if value is Array and option_params.get(func_name, []).has(index) and value.all(func(o): return o is Dictionary):
		var items:Array = []
		for option in value:
			var opt:Dictionary = option.duplicate()
			opt.erase("funcs")
			var funcs = option.get("funcs", [])
			var reqs:Array = []
			for req in option.get("activation_requirements", []):
				reqs.append(decode_list(req.get("funcs", [])) if req is Dictionary and req.get("funcs", []) is Array else [])
			items.append({"opt": opt, "keys": option.keys(), "body": _decode_list(funcs, stats) if funcs is Array else [], "reqs": reqs})
		return {"s": "options", "items": items}
	if value is Array:
		if (declared and value.is_empty()) or is_block_list(value):
			return {"s": "script", "body": _decode_list(value, stats)}
		if JsonCodecEncoder.has_placeholder(value):
			var items:Array = []
			for item in value:
				items.append(_decode_slot(item, stats, "", -1))
			return {"s": "list", "items": items}
		return {"s": "lit", "v": value}
	if value is Dictionary:
		if value.has("number_index") and value.size() == 1:
			return {"s": "num", "i": int(value.number_index)}
		if value.has("option_quantity_index") and value.size() == 1:
			return {"s": "qty", "i": int(value.option_quantity_index)}
		if value.has("self_var") and value.size() == 1:
			return {"s": "var", "n": int(value.self_var)}
		# D1 + B-01：声明在容器位的单操作字典直接提升为单步 script
		if declared and value.has("func_name") and not value.has("sub_func"):
			return {"s": "script", "body": _decode_list([value], stats)}
		if value.has("func_name") and not value.has("sub_func"):
			var inner := _decode_block(value, stats)
			inner.nested = true
			return {"s": "desc", "b": inner}
		if JsonCodecEncoder.has_placeholder(value) and not JsonCodecEncoder.is_effect_data(value):
			var entries := {}
			for k in value:
				entries[str(k)] = _decode_slot(value[k], stats, "", -1)
			return {"s": "dict", "entries": entries}
	return {"s": "lit", "v": value}


func _fold(plain:Array, stats:Dictionary) -> Array:
	var out:Array = []
	for node in plain:
		if node.t == "op":
			var refs:Array = []
			_collect_var_slots(node, refs)
			for k in range(refs.size() - 1, -1, -1):
				var holder:Dictionary = refs[k]
				var n:int = int(holder.slot.n)
				if out.is_empty() or not _foldable(out.back(), n, stats, 1):
					break
				var producer:Dictionary = out.pop_back()
				holder.parent[holder.key] = {"s": "block", "b": producer}
		out.append(node)
	return _group_conditions(out, stats)


func _group_conditions(nodes:Array, stats:Dictionary) -> Array:
	var out:Array = []
	var i := 0
	while i < nodes.size():
		var node:Dictionary = nodes[i]
		var cond = node.get("cond")
		if node.t == "raw" or cond == null or cond.s != "var":
			out.append(node)
			i += 1
			continue
		var n:int = int(cond.n)
		var group := {"t": "if", "cond": {"s": "var", "n": n}, "body": []}
		while i < nodes.size() and nodes[i].t != "raw" and nodes[i].get("cond") is Dictionary and nodes[i].cond.s == "var" and int(nodes[i].cond.n) == n:
			nodes[i].cond = null
			group.body.append(nodes[i])
			i += 1
		if not out.is_empty() and _foldable(out.back(), n, stats, group.body.size()):
			group.cond = {"s": "block", "b": out.pop_back()}
		out.append(group)
	return out


func _foldable(node, n:int, stats:Dictionary, uses:int) -> bool:
	if not node is Dictionary or node.t != "op":
		return false
	if int(node.get("var", -1)) != n or node.get("cond") != null:
		return false
	return int(stats.writes.get(n, 0)) == 1 and int(stats.reads.get(n, 0)) == uses


func _collect_var_slots(node:Dictionary, out:Array) -> void:
	for i in node.params.size():
		_collect_in_slot(node.params, i, out)


func _collect_in_slot(parent, key, out:Array) -> void:
	var slot:Dictionary = parent[key]
	match str(slot.s):
		"var":
			out.append({"parent": parent, "key": key, "slot": slot})
		"list":
			for i in slot.items.size():
				_collect_in_slot(slot.items, i, out)
		"dict":
			for k in slot.entries:
				_collect_in_slot(slot.entries, k, out)


## 把容器位里旧的单对象 desc 递归归一化为单元素数组，用于折叠一致性比对。
func _normalize_promoted_containers(value):
	if value is Array:
		var out:Array = []
		for item in value:
			out.append(_normalize_promoted_containers(item))
		return out
	if value is Dictionary:
		var copy := {}
		var fn = str(value.get("func_name", ""))
		var cpos:Array = container_params.get(fn, []) if fn != "" else []
		for k in value:
			if k == "parameters" and value[k] is Array:
				var ps:Array = []
				for i in value[k].size():
					var pv = value[k][i]
					if cpos.has(i) and pv is Dictionary and pv.has("func_name") and not pv.has("sub_func"):
						ps.append([_normalize_promoted_containers(pv)])
					else:
						ps.append(_normalize_promoted_containers(pv))
				copy[k] = ps
			else:
				copy[k] = _normalize_promoted_containers(value[k])
		return copy
	return value


# =============== 转发给 JsonCodecEncoder ===============

func encode_effect_list(nodes:Array, context = null) -> Array:
	return JsonCodecEncoder.encode_effect_list(nodes, context)


func encode_list(nodes:Array, alloc:Dictionary, forced_cond = null) -> Array:
	return JsonCodecEncoder.encode_list(nodes, alloc, forced_cond)


func var_stats(effect) -> Dictionary:
	return JsonCodecEncoder.var_stats(effect)


func max_var(value) -> int:
	return JsonCodecEncoder.max_var(value)


static func written_var(node:Dictionary, alloc:Dictionary) -> int:
	return JsonCodecEncoder.written_var(node, alloc)


static func read_vars(value, out:Dictionary = {}) -> Dictionary:
	return JsonCodecEncoder.read_vars(value, out)


static func is_effect_data(value) -> bool:
	return JsonCodecEncoder.is_effect_data(value)


static func is_block_list(items:Array) -> bool:
	if items.is_empty():
		return false
	for item in items:
		if not item is Dictionary or not item.has("func_name") or item.has("sub_func"):
			return false
	return true


static func same(a, b) -> bool:
	return JsonCodecEncoder.same(a, b)
