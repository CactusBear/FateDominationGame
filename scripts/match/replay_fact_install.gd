extends RefCounted

## 事实日志与日志上下文的读档准备：只检查、只产出待提交写入，不写当前局。
## 由 replay_graph_install 在既有全量预检阶段调用，写入并入同一批原子提交。

# 事实的记录形状由 GameLog._record_into 唯一决定；这里只核形状，不解释 tags/data 内容。
const FACT_FIELDS := {
	"round": TYPE_INT, "phase": TYPE_STRING, "type": TYPE_STRING,
	"actor": TYPE_INT, "target": TYPE_INT, "place": TYPE_STRING,
	"tags": TYPE_ARRAY, "data": TYPE_DICTIONARY,
}
const CONTEXT_KEYS := ["round", "phase"]

static func prepare(result) -> Dictionary:
	if not result is RefCounted: return _rejected("事实与日志上下文根不可用")
	var roots:Dictionary = result.roots
	for name in ["facts", "log_context"]:
		if not roots.has(name): return _rejected("缺少恢复根: " + name)
	var facts = result.resolve(roots.facts)
	if not facts is Array: return _rejected("事实根不是数组")
	var log = result.resolve(roots.log_context)
	if not log is Array or log.size() != CONTEXT_KEYS.size() or typeof(log[0]) != TYPE_INT or typeof(log[1]) != TYPE_STRING:
		return _rejected("日志上下文形状无效")
	# 同进程内 instance_id 即精确身份；只收重建结果自己的对象，不按名字或内容认同。
	var known:Dictionary = {}
	for id in result.objects:
		var value = result.objects[id]
		if value is Object and is_instance_valid(value): known[value.get_instance_id()] = true
	for index in facts.size():
		var fact = facts[index]
		if not fact is Dictionary: return _rejected("事实形状无效: " + str(index))
		# 缺键不能靠查询端默认值兜过去（会被当成第0回合/空字符串），与类型不符一起拒绝。
		for name in FACT_FIELDS:
			if not fact.has(name) or typeof(fact[name]) != FACT_FIELDS[name]:
				return _rejected("事实字段无效: " + str(index) + "." + name)
		if not fact.has("object"): return _rejected("事实字段无效: " + str(index) + ".object")
		var object = fact.object
		if object == null: continue
		if not object is Object or not is_instance_valid(object) or not known.has(object.get_instance_id()):
			return _rejected("事实引用不在重建图中: " + str(index))
	var view = GameLog.fact_service_view()
	if not view is Dictionary: return _rejected("当前日志不可用")
	var journal = view.get("journal")
	var context = view.get("log_context")
	if journal == null or not journal.get("entries") is Array: return _rejected("事实日志不可用")
	var entries:Array = journal.entries
	if entries.is_typed() or entries.is_read_only(): return _rejected("事实日志根不可写")
	if not context is Dictionary or context.is_typed() or context.is_read_only(): return _rejected("日志上下文不可写")
	var writes:Array = []
	for i in CONTEXT_KEYS.size():
		writes.append({"target":context, "key":CONTEXT_KEYS[i], "value":log[i], "kind":&"journal"})
	# 整体替换内容不改根身份，旧快照只能靠受管写版本推进失效；复用 owner 的零写版本计划。
	var expected:Dictionary = journal.managed_writer_snapshot()
	var version:Dictionary = journal.prepare_managed_install_version(expected)
	if version.get("status") != "COMPLETED":
		return _rejected("受管写版本不可用: " + str(version.get("reason","")))
	var plan:Dictionary = version.write
	var version_write:Dictionary = {"target":plan.target, "key":plan.key, "value":plan.value, "kind":plan.kind, "version":true}
	return {"ok":true, "error":"", "count":facts.size(), "container":entries, "facts":facts, "writes":writes,
		"journal":journal, "expected":expected, "version":version_write}

# 版本计划是零写观察：封存前复验 expected，期间任何受管写都让整批拒绝，不能被本批覆盖。
static func version_intact(prepared:Dictionary) -> bool:
	return prepared.journal.managed_writer_matches(prepared.expected)

static func _rejected(reason:String) -> Dictionary:
	return {"ok":false, "error":reason, "count":0, "container":null, "facts":null, "writes":[]}
