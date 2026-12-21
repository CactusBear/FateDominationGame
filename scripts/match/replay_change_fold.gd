extends RefCounted

## 变化流折叠（format 4）：把物理记录折回主干，只读、纯函数，不碰规则单例、不读写文件。
##
## 输入是 [存档头] + MatchReplay.change_records(SaveFile.read(存档).records)：records[0] 是文件头，
## 其后是 step_begin / change / step_end / visibility_node 记录。
## 输出：
##   steps        主干数组，每个根步 [效果号, 父步号, 条目…]（plan:23 的步形状）
##   dictionaries 文件头字典 + 各记录 dicts 按记录顺序累积后的四份编号字典（plan:24 的顺序）
##   nodes        visibility_node 记录按原记录顺序、原内容透传（不改写、不重排）
##   error        失败时唯一一条具名原因；失败不返回半个主干
##
## 父步号一律取 step_begin 记录里的显式 parent，不从打开顺序推断：
## 记录器虽按嵌套顺序结束（change_recorder.gd:130-131 的 parent 与栈有冗余），
## 折叠只信记录字段，父步位置由“子步结束那一刻父步已收到的条目”决定，即发生位置。

const DICT_KEYS: Array = ["types", "fields", "operations", "values"]

static func fold(records: Array) -> Dictionary:
	if records.is_empty() or not records[0] is Dictionary:
		return _fail("变化流缺少存档头")
	var base = records[0].get("dictionaries")
	if not base is Dictionary:
		return _fail("变化流缺少编号字典")
	var dictionaries: Dictionary = {}
	for key in DICT_KEYS:
		dictionaries[key] = (base.get(key) as Array).duplicate(true) if base.get(key) is Array else []
	var steps: Array = []
	var nodes: Array = []
	# 步号 -> {effect, parent, entries}；用步号而不是栈查找，父步号只认记录里的 parent。
	var open: Dictionary = {}
	var root_start := -1
	for index in range(1, records.size()):
		var record = records[index]
		if not record is Dictionary:
			return _fail("变化流记录不是字典: 第 %d 条" % index)
		var kind: String = str(record.get("kind", ""))
		# 字典增量跟"写下它时正在写的那条记录"走：记录器的 step_begin 也可能携带
		# （_ensure_system_step 在 append 变更之前先写步开始），所以任何记录都要累积（D58.2）。
		var dicts = record.get("dicts")
		if dicts != null and not dicts is Dictionary:
			return _fail("变化流字典增量不是字典: 第 %d 条 %s" % [index, kind])
		_accumulate(dictionaries, dicts)
		if kind == "visibility_node":
			nodes.append(record)
			continue
		if not record.get("step") is int or int(record.step) <= 0:
			return _fail("变化流记录缺少步号: 第 %d 条 %s" % [index, kind])
		var step_id: int = int(record.step)
		if kind == "step_begin":
			if not record.get("parent") is int or not record.get("effect") is int:
				return _fail("变化流步开始缺少父步号或效果号: 步 %d" % step_id)
			var parent: int = int(record.parent)
			if open.has(step_id):
				return _fail("变化流步号重复打开: 步 %d" % step_id)
			if parent != -1 and not open.has(parent):
				return _fail("变化流父步未打开: 步 %d 的父步 %d" % [step_id, parent])
			if parent == -1:
				root_start = index if open.is_empty() else -1
			open[step_id] = {"effect": int(record.effect), "parent": parent, "entries": []}
		elif kind == "change":
			if not open.has(step_id):
				return _fail("变化流变化早于步开始: 步 %d" % step_id)
			if not record.get("entries") is Array:
				return _fail("变化流变化条目不是数组: 步 %d" % step_id)
			(open[step_id] as Dictionary).entries.append_array(record.entries)
		elif kind == "step_end":
			if not open.has(step_id):
				return _fail("变化流步结束未打开: 步 %d" % step_id)
			var closed: Dictionary = open[step_id]
			open.erase(step_id)
			var step: Array = [int(closed.effect), int(closed.parent)]
			step.append_array(closed.entries)
			if int(closed.parent) == -1:
				steps.append(step)
			elif open.has(int(closed.parent)):
				# 子步按 [0,3,子步] 插在父步此刻的条目之后：这就是它的发生位置。
				(open[int(closed.parent)] as Dictionary).entries.append([0, 3, step])
			else:
				return _fail("变化流父步已结束: 步 %d 的父步 %d" % [step_id, int(closed.parent)])
		else:
			return _fail("变化流含未知记录: %s" % kind)
	if not open.is_empty():
		var pending: Array = open.keys()
		pending.sort()
		var refusal := _fail("变化流含未闭合步: " + str(pending))
		# 只标记可分离的 EOF 尾部；已结束父步的孤子、交错根都不能当成断电截尾。
		if root_start > 0 and open.has(records[root_start].step):
			for state in open.values():
				if state.parent != -1 and not open.has(state.parent): return refusal
			refusal["complete_prefix"] = records_through_step(records, steps.size())
		return refusal
	return {"ok": true, "steps": steps, "dictionaries": dictionaries, "nodes": nodes, "error": ""}

## 折叠出的第 count 个根步，在 records（含文件头）里结束于第几条记录：返回「保留前多少条」，即 records.slice(0, 返回值) 恰含文件头与前 count 个根步的全部记录。
## 根步＝parent 为 -1 的 step_begin 到它自己的 step_end。截在第 count 个根步的 step_end 之后立刻停：
## 截点之前的 visibility_node（含根步之间、根步内部的）都在前缀里，截点之后的不要。
## count=0 返回 1（只留文件头）。count 超过实际根步数、或记录本身折叠不了，返回 -1。纯函数，不读文件。
static func records_through_step(records: Array, count: int) -> int:
	if count < 0 or records.is_empty() or not records[0] is Dictionary:
		return -1
	if count == 0:
		return 1
	var roots: Dictionary = {}
	var seen: int = 0
	for index in range(1, records.size()):
		var record = records[index]
		if not record is Dictionary:
			return -1
		var kind: String = str(record.get("kind", ""))
		if kind == "visibility_node":
			continue
		if not record.get("step") is int:
			return -1
		var step_id: int = int(record.step)
		if kind == "step_begin":
			if not record.get("parent") is int:
				return -1
			if int(record.parent) == -1:
				roots[step_id] = true
		elif kind == "step_end" and roots.has(step_id):
			roots.erase(step_id)
			seen += 1
			if seen == count:
				return index + 1
	return -1

## 记录期新增的字典项按记录顺序追加在末尾：号 = 下标 + 1，只追加不重排（D58.2）。
static func _accumulate(dictionaries: Dictionary, dicts) -> void:
	if not dicts is Dictionary:
		return
	for key in DICT_KEYS:
		var items = dicts.get(key)
		if items is Array:
			(dictionaries[key] as Array).append_array(items)

static func _fail(message: String) -> Dictionary:
	return {"ok": false, "steps": [], "dictionaries": {}, "nodes": [], "error": message}
