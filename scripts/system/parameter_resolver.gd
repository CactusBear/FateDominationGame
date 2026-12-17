extends RefCounted

# 普通效果与版图威力各有自己的变量表。只遍历声明里的值，引用读出的对象已经是运行时值。
static func resolve(value, operation:String, position:int, lookup:Callable) -> Array:
	if not (value is Dictionary or value is Array): return [true, value]
	var spec:Dictionary = AllOperations.TABLE.get(operation, {})
	if position in spec.get("deferred", []):
		return _reference(value, lookup, false) if _is_reference(value) else [true, value]
	return _visit(value, lookup, spec.get("log_filter", -1) == position, [])


static func _is_reference(value) -> bool:
	return value is Dictionary and value.size() == 1 and (value.has("self_var") or value.has("number_index") or value.has("option_quantity_index"))


static func _reference(value:Dictionary, lookup:Callable, numeric:bool) -> Array:
	var index = value.values()[0]
	if not (index is int or (index is float and is_finite(index) and index == floor(index))) or index < 0:
		return [false, null]
	var result:Array = lookup.call(value)
	if numeric and result[0] and result[1] is BaseNumber:
		return [true, result[1].number]
	return result


# 原样保留未发生替换的容器，以便增删数组、写字典等操作仍能作用于原对象。
# 同一参数里共享的子容器只展开一次。循环引用不是有效的 JSON 声明，按无效参数跳过。
static func _visit(value, lookup:Callable, numeric:bool, memo:Array) -> Array:
	if not (value is Dictionary or value is Array): return [true, value]
	if _is_reference(value): return _reference(value, lookup, numeric)
	if value.is_empty(): return [true, value]
	for entry in memo:
		if is_same(entry[0], value): return entry[1]
	var pair := [value, [false, null]]
	memo.append(pair)
	var out = value
	for key in (value.keys() if value is Dictionary else value.size()):
		var child = value[key]
		if not (child is Dictionary or child is Array): continue
		var resolved := _visit(child, lookup, numeric, memo)
		if not resolved[0]: return resolved
		if is_same(child, resolved[1]): continue
		if is_same(out, value):
			# 占位字典可能替换成整数或对象，结果不能沿用原容器的值类型约束。
			if value is Array:
				out = Array(value, TYPE_NIL, &"", null)
			else:
				out = Dictionary(value, TYPE_NIL, &"", null, TYPE_NIL, &"", null)
		out[key] = resolved[1]
	pair[1] = [true, out]
	return pair[1]
