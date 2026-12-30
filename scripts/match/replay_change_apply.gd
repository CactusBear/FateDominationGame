extends RefCounted

## S4-6 变化流写回编排：初始表装载后，把其后的变化按顺序应用到刚装载的局面。
## 只做编排：折叠（ChangeFold）→ 逐根步计划（ChangePlan）→ 写回（ChangeApplier）。
## 不读文件、不碰存档头：记录、字典、对象表都由调用方传入；本文件不新造任何解析或写入。
## 不含新增/删除对象：遇到出生/删除条目由 ChangeApplier 具名拒绝（待对象工厂），本文件把它原样带出。
## 失败只返回「第几个根步、哪个条目、什么原因」，不做回滚——收场（整局丢弃）归调用方（D74.1）。

const Fold = preload("res://scripts/match/replay_change_fold.gd")
const Plan = preload("res://scripts/match/replay_change_plan.gd")
const Handlers = preload("res://scripts/match/replay_field_handlers.gd")
const Applier = preload("res://scripts/match/replay_change_applier.gd")
const Schema = preload("res://scripts/match/replay_state_schema.gd")


## records：Journal.read_all(...).records 原样（records[0] 是文件头）。
## objects：初始表装载结果的 id→对象（ReplayRebuildResult.objects）。
## globals：初始表装载结果的 id→{type, fields}（宿主单例的编号与类型）；用于把宿主编号绑到真实单例。
## 返回 {ok, steps, applied, error, step_index, nodes, bindings, deleted, dictionaries}：bindings＝写回器最终编号表的拷贝（只含活的）、
##   deleted＝已删编号（续录下一个号要大于它们，D90.19-93）、dictionaries＝折叠后的四份编号字典（装配前失败都为空），续录据此建号源与记录器；
##   steps 折叠出的根步数；applied 已成功应用的根步数；step_index 失败的根步序号（从 1 起，0 表示折叠阶段）。
##   nodes 折叠时透传的亮出节点，供调用方日后核对，不在此处理。
## strict：写回器登记口径，默认 true（字典里出现的类型，其写回器字段必须都拿到号）；用合成字典的调用方可传 false。
## birth_finish：出生收尾回调 Callable(born:Dictionary, groups:Dictionary)->String（空串＝成功），默认空时拒绝出生。
##   本文件不决定出生对象放哪：对象总表/效果总表的成员靠变化流里的总表补丁还原（D83），回调里不要再按类型挂表，否则重复。
static func apply_all(records: Array, objects: Dictionary, globals: Dictionary, strict: bool = true, birth_finish: Callable = Callable()) -> Dictionary:
	var cursor := prepare(records, objects, globals, strict, birth_finish)
	while cursor.advance(): pass
	return cursor.report()

## 只持有本次装载的对象映射；失败的步可能已写入一部分，调用方必须弃掉该局面。
class Cursor:
	var steps: Array = []
	var dictionaries: Dictionary = {}
	var nodes: Array = []
	var known: Dictionary = {}
	var applier = null
	var applied := 0
	var failed_step := 0
	var error := ""

	func advance() -> bool:
		if not error.is_empty() or applied >= steps.size() or applier == null: return false
		var plan: Dictionary = Plan.build([steps[applied]], false, [], dictionaries, known)
		if not bool(plan.get("ok", false)):
			error = "变化计划失败: " + str(plan.get("error", ""))
		elif not applier.apply(plan):
			error = "变化写回失败: " + applier.error
		else:
			applied += 1
			return true
		failed_step = applied + 1
		return false

	func report() -> Dictionary:
		return {"ok":error.is_empty(), "steps":steps.size(), "applied":applied, "error":error, "step_index":failed_step,
			"nodes":nodes if error.is_empty() else [], "bindings":applier.bindings_snapshot() if applier != null else {},
			"deleted_slots":applier.deleted_slots() if applier != null else {},
			"deleted":applier.deleted_ids() if applier != null else [], "dictionaries":dictionaries}

static func prepare(records: Array, objects: Dictionary, globals: Dictionary, strict: bool = true, birth_finish: Callable = Callable()) -> Cursor:
	var cursor := Cursor.new()
	var folded: Dictionary = Fold.fold(records)
	if not bool(folded.get("ok", false)):
		cursor.error = "变化流折叠失败: " + str(folded.get("error", ""))
		return cursor
	cursor.steps = folded.steps
	var applier = Applier.new()
	if not Handlers.register_all(applier, folded.dictionaries, strict):
		cursor.error = "字段写回器登记失败: " + applier.error
		return cursor
	var table: Dictionary = binding_table(objects, globals)
	if not table.ok:
		cursor.error = str(table.error)
		return cursor
	applier.set_birth_finish(birth_finish)
	if not applier.attach(table.bindings):
		cursor.error = "对象表绑定失败: " + applier.error
		return cursor
	cursor.nodes = folded.nodes
	cursor.dictionaries = folded.dictionaries
	cursor.applier = applier
	for bound_id in table.bindings: cursor.known[int(bound_id)] = true
	return cursor


## 编号表＝装载结果里的普通对象＋「宿主编号→真实单例」。宿主类型来自 Schema.global_objects，不在此写死名字。
## 一个宿主类型在表里出现两次、或装载结果里编号与宿主编号冲突，都直接拒绝，不静默取其一。
static func binding_table(objects: Dictionary, globals: Dictionary) -> Dictionary:
	var bindings: Dictionary = objects.duplicate()
	var hosts: Dictionary = Schema.global_objects()
	for id in globals:
		var entry = globals[id]
		if not entry is Dictionary or not entry.get("type") is String or not hosts.has(str(entry.type)):
			return {"ok": false, "error": "宿主编号表无效: " + str(id), "bindings": {}}
		if bindings.has(int(id)):
			return {"ok": false, "error": "宿主编号与对象编号冲突: " + str(id), "bindings": {}}
		bindings[int(id)] = hosts[str(entry.type)]
	return {"ok": true, "error": "", "bindings": bindings}
