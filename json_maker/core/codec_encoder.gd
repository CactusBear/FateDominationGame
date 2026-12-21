class_name JsonCodecEncoder
extends RefCounted

## JsonCodec 回编与变量/占位符分析子模块（与原版 node.t / slot.s 模型 100% 兼容）：
## - D1 + B-02：desc 回编传入外层 out，不丢前置步骤；
## - B-09：空 if 不输出死代码，if 内子节点自身 cond 与 forced_cond 用 and_func 合并；
## - B-10：支持含占位符的 dict 槽与递归 has_placeholder；
## - B-23：_walk_vars 与 read_vars 隔离独立 _self_vars 子作用域。


static func encode_effect_list(nodes:Array, context = null) -> Array:
	return encode_list(nodes, {"next": maxi(max_var(nodes), max_var(context)) + 1, "reads": read_vars(nodes)})


static func encode_list(nodes:Array, alloc:Dictionary, forced_cond = null) -> Array:
	var out:Array = []
	for node in nodes:
		encode_stmt(node, alloc, out, forced_cond)
	return out


static func encode_stmt(node:Dictionary, alloc:Dictionary, out:Array, forced_cond) -> void:
	match str(node.t):
		"raw":
			out.append(node.v)
		"if":
			if not node.get("body") is Array or (node.body as Array).is_empty():
				return
			var ref = encode_slot(node.cond, alloc, out)
			if ref == null:
				ref = false
			if forced_cond != null:
				var both:int = _take_var(alloc)
				out.append({"func_name": "and_func", "parameters": [forced_cond, ref], "var_index": both})
				ref = {"self_var": both}
			for child in node.body:
				encode_stmt(child, alloc, out, ref)
		_:
			out.append(encode_block(node, alloc, out, forced_cond))


static func encode_block(node:Dictionary, alloc:Dictionary, out, forced_cond = null) -> Dictionary:
	var params:Array = []
	var last:int = node.params.size() - 1
	while last >= 0 and node.params[last] is Dictionary and str(node.params[last].get("s", "")) == "omit":
		last -= 1
	for i in last + 1:
		params.append(encode_slot(node.params[i], alloc, out))
	var cond = forced_cond
	var has_cond:bool = forced_cond != null
	if node.get("cond") is Dictionary:
		var own_cond = encode_slot(node.cond, alloc, out)
		if has_cond:
			var both:int = _take_var(alloc)
			out.append({"func_name": "and_func", "parameters": [forced_cond, own_cond], "var_index": both})
			cond = {"self_var": both}
		else:
			cond = own_cond
			has_cond = true
	var fields := {
		"func_name": node.func,
		"parameters": params,
		"var_index": written_var(node, alloc)
	}
	if has_cond:
		fields["condition"] = cond
	var result := {}
	var keys:Array = node.get("keys", [])
	for key in keys:
		if fields.has(key):
			result[key] = fields[key]
		elif node.get("extra", {}).has(key):
			result[key] = node.extra[key]
	for key in fields:
		if not result.has(key):
			if not keys.is_empty() and not keys.has(key):
				if key == "var_index" and int(fields[key]) == -1:
					continue
				if key == "parameters" and params.is_empty():
					continue
			result[key] = fields[key]
	for key in node.get("extra", {}):
		if not result.has(key):
			result[key] = node.extra[key]
	return result


static func encode_slot(slot:Dictionary, alloc:Dictionary, out):
	match str(slot.s):
		"num":
			return {"number_index": int(slot.i)}
		"qty":
			return {"option_quantity_index": int(slot.i)}
		"var":
			return {"self_var": int(slot.n)}
		"block":
			var b:Dictionary = slot.b
			var encoded := encode_block(b, alloc, out)
			var n:int = written_var(b, alloc)
			if n < 0:
				n = _take_var(alloc)
			encoded["var_index"] = n
			out.append(encoded)
			return {"self_var": n}
		"desc":
			# B-02：把前置步骤写入外层 out，防止静默丢步与悬空 self_var
			return encode_block(slot.b, alloc, out)
		"script":
			return encode_list(slot.body, alloc)
		"omit":
			return null if slot.get("loop", false) else slot.get("d")
		"list":
			var items:Array = []
			for item in slot.items:
				items.append(encode_slot(item, alloc, out))
			return items
		"dict":
			var d := {}
			for k in slot.entries:
				d[k] = encode_slot(slot.entries[k], alloc, out)
			return d
		"options":
			var options:Array = []
			for item in slot.items:
				var option := {}
				var funcs := encode_list(item.body, alloc)
				for key in item.get("keys", []):
					if key == "funcs":
						option["funcs"] = funcs
					elif item.opt.has(key):
						option[key] = item.opt[key]
				for key in item.opt:
					if not option.has(key):
						option[key] = item.opt[key]
				if not option.has("funcs"):
					option["funcs"] = funcs
				if item.has("reqs") and option.get("activation_requirements") is Array:
					var reqs:Array = option.activation_requirements.duplicate(true)
					for ri in mini(reqs.size(), item.reqs.size()):
						if reqs[ri] is Dictionary:
							reqs[ri]["funcs"] = encode_effect_list(item.reqs[ri])
					option["activation_requirements"] = reqs
				options.append(option)
			return options
	return slot.get("v")


static func written_var(node:Dictionary, alloc:Dictionary) -> int:
	var n := int(node.get("var", -1))
	if n >= 0:
		return n
	var tag := int(node.get("tag_var", -1))
	if tag >= 0 and (alloc.get("reads", {}) as Dictionary).has(tag):
		return tag
	return -1


static func is_effect_data(value) -> bool:
	return value is Dictionary and value.has("effect_name")


static func read_vars(value, out:Dictionary = {}) -> Dictionary:
	if value is Dictionary:
		if is_effect_data(value):
			return out
		if str(value.get("s", "")) == "var":
			out[int(value.n)] = true
		for key in value:
			if key in ["keys", "reqs", "activation_requirements", "select_cards", "select_players"]:
				continue
			read_vars(value[key], out)
	elif value is Array:
		for item in value:
			read_vars(item, out)
	return out


static func var_stats(effect) -> Dictionary:
	var stats := {"reads": {}, "writes": {}}
	walk_vars(effect, stats)
	return stats


static func walk_vars(value, stats:Dictionary) -> void:
	if value is Dictionary:
		if is_effect_data(value):
			return
		if value.has("self_var"):
			var n:int = int(value.self_var)
			stats.reads[n] = int(stats.reads.get(n, 0)) + 1
		if value.has("var_index") and (value.has("func_name") or value.has("sub_func")):
			var w:int = int(value.var_index)
			if w >= 0:
				stats.writes[w] = int(stats.writes.get(w, 0)) + 1
		for key in value:
			if key in ["activation_requirements", "select_cards", "select_players"]:
				continue
			if key == "parameters" and str(value.get("func_name", "")) == "build_effect":
				continue
			walk_vars(value[key], stats)
	elif value is Array:
		for item in value:
			walk_vars(item, stats)


static func max_var(value) -> int:
	var best := -1
	if is_effect_data(value):
		return best
	if value is Dictionary:
		for key in ["self_var", "var_index"]:
			if value.has(key) and (value[key] is int or value[key] is float):
				best = maxi(best, int(value[key]))
		if value.has("s") and str(value.get("s")) == "var":
			best = maxi(best, int(value.n))
		if value.has("t") and value.has("var"):
			best = maxi(best, int(value.var))
		if value.has("t") and value.has("tag_var"):
			best = maxi(best, int(value.tag_var))
		for key in value:
			best = maxi(best, max_var(value[key]))
	elif value is Array:
		for item in value:
			best = maxi(best, max_var(item))
	return best


static func has_placeholder(value) -> bool:
	if value is Dictionary:
		for key in ["number_index", "self_var", "option_quantity_index", "func_name", "sub_func"]:
			if value.has(key):
				return true
		for key in value:
			if has_placeholder(value[key]):
				return true
		return false
	if value is Array:
		for item in value:
			if has_placeholder(item):
				return true
	return false


static func same(a, b) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for key in a:
			if not b.has(key) or not same(a[key], b[key]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not same(a[i], b[i]):
				return false
		return true
	if typeof(a) != typeof(b):
		return false
	return a == b


static func _take_var(alloc:Dictionary) -> int:
	var n:int = int(alloc.next)
	alloc.next = n + 1
	return n
