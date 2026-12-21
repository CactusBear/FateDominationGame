extends RefCounted

## 读档后把「重建出的根容器」同步进游戏正在用的活表（D90.19-79）。
## 只认调用方传入的名单与映射，不知道具体是哪几张表；两步分开：check 只检查、不写，apply 只写、不再判断。
## 条目（嵌套的字典/数组）不拷贝：活表与重建容器共用同一批条目，记录器按集合身份给条目编号，拷贝会让编号对不上。
## 重建容器随重建结果退役时才被清空，那只发生在局间（下一次安装或整局清理之后），局进行中活表不受影响。

## names：要同步的根名；live_roots：根名→活表；result_roots：根名→值码 ["r", 编号]；bindings：编号→重建容器。
## 返回 {ok, error, items}；items 逐项是 {name, id, live, rebuilt}，交给 apply。
static func check(names:Array, live_roots:Dictionary, result_roots:Dictionary, bindings:Dictionary) -> Dictionary:
	var items:Array = []
	for name in names:
		var code = result_roots.get(name)
		if not code is Array or code.size() != 2 or str(code[0]) != "r" or not (code[1] is int or code[1] is float):
			return _rejected("存档里没有可同步的根: " + str(name))
		var id:int = int(code[1])
		if not bindings.has(id): return _rejected("根的重建容器未绑定: %s（编号 %d）" % [name, id])
		if not live_roots.has(name): return _rejected("当前局没有对应的活表: " + str(name))
		var rebuilt = bindings[id]
		var live = live_roots[name]
		var valid:bool = (live is Array and rebuilt is Array) or (live is Dictionary and rebuilt is Dictionary)
		if not valid: return _rejected("活表与重建容器类型不一致: " + str(name))
		if live.is_typed() or live.is_read_only() or rebuilt.is_typed(): return _rejected("活表不可写或带类型: " + str(name))
		items.append({"name":name, "id":id, "live":live, "rebuilt":rebuilt})
	return {"ok":true, "error":"", "items":items}

## 把重建容器的内容原位放进活表（先清再放，活表身份不变），并返回换成活表的编号表。
## 活表与重建容器本来就是同一个容器时什么都不动。调用前必须已通过 check。
static func apply(items:Array, bindings:Dictionary) -> Dictionary:
	var result:Dictionary = bindings.duplicate()
	for item in items:
		if not is_same(item.live, item.rebuilt):
			item.live.clear()
			if item.live is Array: item.live.append_array(item.rebuilt)
			else: item.live.merge(item.rebuilt)
		result[int(item.id)] = item.live
	return result

static func _rejected(reason:String) -> Dictionary:
	return {"ok":false, "error":reason, "items":[]}
