extends RefCounted

## 撤回模块（D90.19-56/-58/-63/-105）：打标记 → 之后做错了就把标记之后的改动倒序写回，替代整局快照。
## 只做编排，不认识任何规则：录制器、随机流、凭据容器、日志读写都由调用方注入（本类不碰全局单例）。
##   begin   打标记：开录制器的留存标记；记随机流状态；把凭据容器（值里带本局凭据、不进变化表的那几个）各浅复制一份。
##   commit  成功提交：释放标记（含它里面还开着的内层标记）；外层标记不受影响，仍能撤。
##   undo    撤回：先还原随机流 → 倒序写回标记后的全部改动 → 凭据容器原地换回 → 丢掉这段留存。
##           任一步写不回就整体放回写之前的样子（字段原始值、容器内容、日志末尾、随机流），返回具名原因，不撤一半。
## 标记可嵌套（按栈）：撤外层时内层标记作废；撤内层只丢内层那段留存，外层之后仍可撤剩下的部分。
## 撤回写入时录制器暂停（写回走游戏自己的写入口，不能再记一遍）；录制器基线与撤回步骤入档属下一块。
## 已知退不回的情形（具名拒绝）：标记窗口里有容器「首次上报」——录制器没有它之前的内容，无从倒写。
const Plan = preload("res://scripts/match/replay_change_plan.gd")
const Applier = preload("res://scripts/match/replay_change_applier.gd")
const Handlers = preload("res://scripts/match/replay_field_handlers.gd")
const Recorder = preload("res://scripts/match/change_recorder.gd")
const Journal = preload("res://scripts/match/match_journal.gd")

var error: String = ""
## 随机流：snapshot() -> Dictionary；restore(Dictionary) -> bool。两者都不给就不管随机流。
var random_snapshot: Callable = Callable()
var random_restore: Callable = Callable()
## 凭据容器：() -> {名字: 容器}。打标记时浅复制第一层，撤回时原地换回。
var credentials: Callable = Callable()
## 日志：reader() -> Array（按旧→新）；writer(fact) -> bool（把一条事实追加回去，失败回滚时补回被收回的末尾）。
var facts_reader: Callable = Callable()
var fact_writer: Callable = Callable()
## 只读事实条数，不复制事实表；仅用于标记的跨进程核对，不参与原有倒写。
var fact_boundary: Callable = Callable()
## 出生收尾：重造被删对象后由调用方决定放哪（缺省什么都不做，表成员靠前面的容器改动还原）。
var birth_finish: Callable = Callable()
## 撤回成功后调用（例：重置执行现场核对的起点）。
var after_undo: Callable = Callable()
## 撤回开始前调用（缺省什么都不做）：让调用方把「标记之后、还没上报进变化表」的改动先对账（例：执行现场统一上报），
## 否则倒写时前态对不上被拒。必须在读留存条目之前调，所以放在 undo 最前面。
var before_undo: Callable = Callable()

var _recorder = null
var _marks: Dictionary = {}
var _order: Array = []
var _serial: int = 0


## 打标记。返回标记号（>0）；失败返回 -1，原因在 error。
func begin(recorder) -> int:
	error = ""
	if recorder == null or not recorder.enabled or not recorder.error.is_empty():
		error = "录制器不可用，不能打撤回标记"
		return -1
	if _recorder != null and not is_same(_recorder, recorder) and not _marks.is_empty():
		error = "撤回标记属于另一个录制器"
		return -1
	var recorder_mark: int = recorder.open_mark()
	if recorder_mark < 0:
		error = "录制器拒绝开标记: " + str(recorder.error)
		return -1
	_recorder = recorder
	var mark: Dictionary = {"mark": recorder_mark, "random": null, "credentials": {}}
	mark["entries_from"] = recorder.written_entry_boundary()
	mark["facts_from"] = fact_boundary.call() if fact_boundary.is_valid() else -1
	if random_snapshot.is_valid():
		mark["random"] = random_snapshot.call()
	if credentials.is_valid():
		var held = credentials.call()
		if held is Dictionary:
			for name in held:
				mark.credentials[name] = [held[name], _shallow_copy(held[name])]
	_serial += 1
	_marks[_serial] = mark
	_order.append(_serial)
	return _serial


func has_mark(token: int) -> bool:
	return _marks.has(token)


## 只取单个连续撤回窗口的纯数据，不保存或安装守卫、会话凭据和运行标记号。
## 两个范围均为 [起点, 终点)；编号变化须由调用方与同一档的物理变化流核对。
func portable_window(token: int) -> Dictionary:
	var unavailable := "撤回标记不在独占的活录制窗口"
	if _marks.size() != 1 or not _marks.has(token) or _recorder == null:
		return {"ok": false, "error": unavailable}
	var mark: Dictionary = _marks[token]
	var rec = _recorder
	if not rec.enabled or not rec.error.is_empty() or not rec.has_mark(mark.mark):
		return {"ok": false, "error": unavailable}
	var entries: Array = rec.entries_since(mark.mark)
	var entries_to: int = rec.written_entry_boundary()
	var facts_to: int = fact_boundary.call() if fact_boundary.is_valid() else -1
	if mark.entries_from < 0 or entries_to - mark.entries_from != entries.size():
		return {"ok": false, "error": "撤回留存与物理变化边界不连续"}
	if mark.facts_from < 0 or facts_to < mark.facts_from:
		return {"ok": false, "error": "撤回事实边界不可用"}
	var dictionaries: Dictionary = rec.dictionaries()
	var plan: Dictionary = _window_plan(rec, entries, dictionaries)
	if not plan.ok:
		return plan
	var facts := 0
	for entry in plan.entries:
		if entry.get("kind_of_entry") in ["add", "fact"]:
			return {"ok": false, "error": "撤回需重建已删除对象: %s" % entry.object}
		if entry.get("kind_of_entry") == "retract":
			facts += 1
	if facts != facts_to - mark.facts_from:
		return {"ok": false, "error": "撤回变化中的事实与日志边界不一致"}
	var containers := {}
	var live = credentials.call() if credentials.is_valid() else {}
	for name in mark.credentials:
		var pair: Array = mark.credentials[name]
		var saved = pair[1]
		if not live is Dictionary or not is_same(live.get(name), pair[0]) or not (saved is Array or saved is Dictionary) or not saved.is_empty():
			return {"ok": false, "error": "撤回缺少可重建的凭据前态: %s" % name}
		containers[name] = saved.duplicate()
	if not mark.random is Dictionary or not Journal._plain(mark.random):
		return {"ok": false, "error": "撤回缺少可携带的规则随机前态"}
	return {"ok": true, "error": "", "window": {
		"changes": [mark.entries_from, entries_to], "facts": [mark.facts_from, facts_to],
		"entries": entries, "rule_random": mark.random.duplicate(true), "empty_credentials": containers}}


## 只接受已经与同档物理流核对的窗口；重新建立本进程持有的标记，不复活标记号或凭据。
func adopt_archive_window(rec, window:Dictionary) -> int:
	error = ""
	if not _marks.is_empty() or not is_same(rec, Recorder.active()) or not random_restore.is_valid() or not fact_boundary.is_valid() or fact_boundary.call() != window.facts[1]:
		error = "已恢复撤回窗口没有独占录制器或事实尾"
		return -1
	var held:Dictionary = credentials.call() if credentials.is_valid() else {}
	if held.size() != window.empty_credentials.size():
		error = "已恢复撤回窗口凭据槽不一致"
		return -1
	var bound := {}
	for name in window.empty_credentials:
		var value = held.get(name)
		var prior = window.empty_credentials[name]
		if typeof(value) != typeof(prior):
			error = "已恢复撤回窗口凭据槽形状不一致: " + str(name)
			return -1
		bound[name] = [value, prior.duplicate()]
	var plan:Dictionary = _window_plan(rec, window.entries, rec.dictionaries())
	if not plan.ok:
		error = plan.error
		return -1
	for entry in plan.entries:
		if entry.get("kind_of_entry") in ["add", "fact"]:
			error = "已恢复撤回需重建删除对象: %s" % entry.object
			return -1
	var handle:int = rec.retain_archive_window(window.entries, window.changes[1])
	if handle < 0:
		error = "新录制器拒绝接管已验证的撤回条目"
		return -1
	_recorder = rec
	_serial += 1
	_marks[_serial] = {"mark":handle, "random":window.rule_random.duplicate(true), "credentials":bound, "entries_from":window.changes[0], "facts_from":window.facts[0]}
	_order.append(_serial)
	return _serial


## 成功提交：释放这个标记与它里面还开着的内层标记。
func commit(token: int) -> bool:
	error = ""
	if not _marks.has(token):
		error = "撤回标记不存在: " + str(token)
		return false
	_release_from(token)
	return true


## 只释放这一个标记，不碰它前后开着的其他标记（与 commit 的区别：commit 连内层一起释放）。
## 给「多个独立事务各持一个标记、按各自结束时间释放」的调用方用；录制器侧只释放这一个留存标记。
func release(token: int) -> bool:
	error = ""
	if not _marks.has(token):
		error = "撤回标记不存在: " + str(token)
		return false
	var index: int = _order.find(token)
	if _recorder != null:
		_recorder.release_mark(int(_marks[token].mark))
	_marks.erase(token)
	if index >= 0:
		_order.remove_at(index)
	if _marks.is_empty():
		_recorder = null
	return true


## 撤回到标记那一刻。返回 {ok, error, entries}：entries 是被倒写的条目数；失败时局面已放回写之前的样子。
func undo(token: int) -> Dictionary:
	error = ""
	if not _marks.has(token):
		return _fail("撤回标记不存在: " + str(token))
	var mark: Dictionary = _marks[token]
	var recorder = _recorder
	if recorder == null or not recorder.enabled or not recorder.error.is_empty() or not recorder.has_mark(int(mark.mark)):
		return _fail("录制器已失效，撤不回")
	# 先对账：标记之后改了、还没上报进变化表的东西，倒写前必须先进表，否则倒写时前态对不上。
	if before_undo.is_valid():
		before_undo.call()
		if not recorder.error.is_empty():
			return _fail("撤回前对账使录制器失效: " + str(recorder.error))
	var entries: Array = recorder.entries_since(int(mark.mark))
	var dictionaries: Dictionary = recorder.dictionaries()
	var plan: Dictionary = _window_plan(recorder, entries, dictionaries)
	if not plan.ok:
		return _fail(plan.error)
	var applier = Applier.new()
	if not Handlers.register_all(applier, dictionaries, true):
		return _fail("字段写回器登记失败: " + applier.error)
	applier.set_birth_finish(birth_finish.bind(recorder) if birth_finish.is_valid() else func(_born:Dictionary, _groups:Dictionary) -> String: return "")
	var live: Dictionary = recorder.live_bindings()
	var deleted: Array = []
	for entry in plan.entries:
		if str(entry.get("kind_of_entry", "")) == "add":
			deleted.append([int(entry.object), str(entry.get("type_name", "")), live.get(int(entry.object))])
			live.erase(int(entry.object))
	if not applier.attach(live):
		return _fail("编号表绑定失败: " + applier.error)
	for item in deleted:
		if not applier.mark_deleted(int(item[0]), str(item[1]), item[2]):
			return _fail("已删记号登记失败: " + applier.error)
	# 先还原随机流：它与字段无关，被拒绝时还什么都没动。
	var random_now = random_snapshot.call() if random_snapshot.is_valid() else null
	if mark.random != null and random_restore.is_valid() and random_restore.call(mark.random) != true:
		return _fail("随机流还原被拒绝，撤不回")
	var points: Array = applier.capture_points(plan)
	var facts_before: Array = _facts()
	var paused: bool = is_same(Recorder.active(), recorder)
	if paused:
		Recorder.uninstall(recorder)
	var applied: bool = applier.apply(plan)
	if paused:
		Recorder.install(recorder)
	if not applied:
		var reason: String = applier.error
		var paused_again: bool = is_same(Recorder.active(), recorder)
		if paused_again:
			Recorder.uninstall(recorder)
		applier.restore_points(points)
		_restore_facts(facts_before)
		if paused_again:
			Recorder.install(recorder)
		if random_now != null and random_restore.is_valid():
			random_restore.call(random_now)
		return _fail("撤回写回失败（已放回原样）: " + reason)
	for name in mark.credentials:
		_refill(mark.credentials[name][0], mark.credentials[name][1])
	# 撤回已写回：把它作为一个 undo 步骤写进存档（读档按普通步骤正写即得撤回后的局面），
	# 同时让录制器的已知编号、容器基线与局面对齐。入档失败＝录制必须停，局面已经撤了，不能装作没发生。
	var containers: Dictionary = {}
	var reborn: Dictionary = {}
	var bound: Dictionary = applier.bindings_snapshot()
	for entry in plan.entries:
		var kind_of: String = str(entry.get("kind_of_entry", ""))
		var oid: int = int(entry.object)
		if kind_of == "content" and bound.has(oid):
			containers[oid] = bound[oid]
		elif kind_of == "add" and bound.has(oid):
			reborn[oid] = bound[oid]
	if not recorder.record_undo(entries, containers, reborn):
		return _fail("撤回已写回，但撤回步骤没能入档: " + str(recorder.error))
	recorder.discard_since(int(mark.mark))
	_release_from(token)
	if after_undo.is_valid():
		after_undo.call()
	return {"ok": true, "error": "", "entries": plan.entries.size()}


func _fail(message: String) -> Dictionary:
	error = message
	return {"ok": false, "error": message, "entries": 0}


func _window_plan(recorder, entries: Array, dictionaries: Dictionary) -> Dictionary:
	var step: Array = [0, -1]
	step.append_array(entries)
	var plan: Dictionary = Plan.build([step], true, [], dictionaries, _known_before(recorder, entries))
	if not plan.ok:
		return {"ok": false, "error": "撤回计划无效: " + str(plan.error)}
	for entry in plan.entries:
		if str(entry.get("kind_of_entry", "")) in ["field", "content"] and entry.get("after") == Recorder.MISSING:
			return {"ok": false, "error": "撤回范围内有容器首次上报，没有它之前的内容，退不回: 对象 %d" % int(entry.get("object", 0))}
	return plan


## 释放这个标记及其后开的所有内层标记（栈里从它到栈顶）。
func _release_from(token: int) -> void:
	var index: int = _order.find(token)
	if index < 0:
		return
	for position in range(_order.size() - 1, index - 1, -1):
		var id: int = int(_order[position])
		if _recorder != null:
			_recorder.release_mark(int(_marks[id].mark))
		_marks.erase(id)
	_order.resize(index)
	if _marks.is_empty():
		_recorder = null


## 标记窗口开始前「已知编号」的集合：现在的已知集合，反着撤销窗口里的出生/删除/首次内容。
func _known_before(recorder, entries: Array) -> Dictionary:
	var known: Dictionary = recorder.known_ids()
	for index in range(entries.size() - 1, -1, -1):
		var entry = entries[index]
		if not entry is Array or entry.size() < 2:
			continue
		var id: int = int(entry[0])
		match int(entry[1]):
			2:
				known.erase(id)
			0:
				known[id] = true
			1:
				for item in entry.slice(2):
					if item is Array and item.size() == 3 and item[1] == Recorder.MISSING:
						known.erase(id)
	return known


func _facts() -> Array:
	if not facts_reader.is_valid():
		return []
	var read = facts_reader.call()
	return (read as Array).duplicate() if read is Array else []


## 回滚时日志末尾若被收回了，按原顺序补回。
func _restore_facts(before: Array) -> void:
	if not facts_reader.is_valid() or not fact_writer.is_valid():
		return
	var now: Array = _facts()
	if now.size() >= before.size():
		return
	for fact in before.slice(now.size()):
		fact_writer.call(fact)


func _shallow_copy(container):
	return container.duplicate(false) if container is Array or container is Dictionary else container


## 容器原地换回：保住其他持有者拿着的同一个引用。
func _refill(container, saved) -> void:
	if container is Array and saved is Array:
		container.clear()
		container.append_array(saved)
	elif container is Dictionary and saved is Dictionary:
		container.clear()
		for key in saved:
			container[key] = saved[key]
