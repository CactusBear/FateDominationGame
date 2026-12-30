extends RefCounted

## 变化记录器只保存普通 Variant；不依赖规则单例、基础类或回放类。
## 类型号/字段号/操作号/值号全部来自开局初始表随档保存的四份字典（本局只追加、不重排），
## 对象号沿用初始表的编号空间（由 InitialStateCapture 持有），记录器不另编一套号。
## 条目形状：改 [对象号, 1, [字段号, 旧值, 新值]…]；增 [对象号, 2, 类型号, [字段号, 值]…]；
## 删 [对象号, 0, 类型号, [对象表位置, 效果表位置, 效果登记表位置], [字段号, 值]…]；
## 子步作为条目 [0, 3, 子步] 按发生顺序插在父步条目之间；步主干 [效果号, 父步号, 条目…]。
## 值编码：标量 ["v", 值号]、对象/容器 ["r", 号]、弱引用 ["w", 所指对象号]（0=已失效）、容器内容 ["l", [元素…]]、无此值 ["x"]。
const Schema = preload("res://scripts/match/replay_state_schema.gd")
const Codec = preload("res://scripts/match/change_recorder_codec.gd")
const Validator = preload("res://scripts/match/change_recorder_validator.gd")
const UndoOps = preload("res://scripts/match/change_recorder_undo.gd")
const Encoder = preload("res://scripts/match/change_recorder_encoder.gd")
const Steps = preload("res://scripts/match/change_recorder_steps.gd")
const FACT_TYPE := "GameLog.fact"
const FACT_FIELDS := ["round", "phase", "type", "actor", "target", "place", "object", "tags", "data"]
const MISSING := ["x"]

## 数组内容变化用补丁（旧值 ["h",前态指纹]、新值 ["d",段…]）的最小元素数；0=不产生补丁（D77.3，由调用方设，不写死）。
## 只在有落盘回调时产生：无回调的内存消费者仍走同格合并，合并只认整串。
var patch_min_items: int = 0

static var _active = null
var error: String = ""
var enabled: bool = false
var _codec = Codec.new()
var _next_object_id: int = 1
var _number_source = null
var context_ids:Dictionary = {}
var _object_ids: Dictionary = {}
var _objects: Dictionary = {}
var _container_content: Dictionary = {}
var _steps: Array = []
var _open: Dictionary = {}
var _stack: Array = []
var _next_step_id: int = 1
var _system_step: int = 0
## 同步写入器：每条记录产生后立即调用，true 才算落盘；旧测试不传时只维护内存视图。
var _writer: Callable = Callable()
## 录制器启动后成功写出的 change 条目总数；撤回会追加新条目，不倒退这个游标。
var _written_entries: int = 0
## 当前这一笔写入里首次编号的新对象/容器：先全部编号，再按发现顺序写出生条目。
var _closure: Array = []
var _closure_new_ids: Dictionary = {}
var _container_entries: Array = []
## 本局已知编号（初始表号段＋已写出的出生）：每条变化只查自身条目，不复制整局字典。
var _known_ids: Dictionary = {}
## 哪个字段号是声明型（容器类型声明不是值编码）；增量维护，不每条记录重扫全表。
var _declaration_ids: Dictionary = {}
var _declaration_scan: int = 0
## 本笔已编码、待 writer 确认后才算写出的出生号。
var _pending_born: Dictionary = {}
## 本笔刚建立的对象/容器号映射；writer 失败时回滚，避免重试把未写出号当成已知。
var _new_mappings: Array = []
## 撤回标记（D90.19-56/-105）：标记开着时，每次写出的条目按发生顺序在内存多留一份（不合并、不入档、不影响落盘）。
## 标记＝留存区里的起点下标；全部标记释放后留存区清空，没人开标记时一条都不留。
var _retained: Array = []
## 标记开着时被删的对象多持一份强引用：对象一释放，它引用的子对象也跟着没了，撤回就放不回原样；全部标记释放后清空。
var _held_deleted: Array = []
var _marks: Dictionary = {}
var _mark_serial: int = 0

static func install(recorder) -> void:
	_active = recorder

static func uninstall(recorder) -> void:
	if _active == recorder:
		_active = null

static func track(object: Object, field_name: String, before, after, value_type: String = "variant") -> bool:
	return _active != null and _active.record_change(object, field_name, before, after, value_type)

static func active():
	return _active

## 已编号容器被原地修改后上报：记录器与上次内容比对，有差异才写一条内容变化；无记录器/容器无编号时什么都不做。
static func track_container(container) -> bool:
	return _active != null and _active.record_container_change(container)

## 删除必须在摘表之前上报：位置是删除前在对象总表/效果总表/效果登记表的下标，不在表里写 -1。
static func record_deleted(object: Object, positions: Array) -> bool:
	return _active != null and _active.record_delete(object, positions)

## 加入总表/效果表即出生：这里只登记号与"本步首次见到"，字段值在步末统一拍。
static func register_object(object: Object) -> bool:
	return _active != null and _active.register_birth_object(object)

## 写入方走了保存声明之外的字段：报错带上下文，不中止对局（D52.10）。
static func report_unrecorded(object: Object, field_name: String) -> bool:
	if _active == null:
		return false
	if _active.error.is_empty():
		_active.error = "变化字段未声明: %s @ %s" % [field_name, _active._context_label(object)]
	return false

## 字典（类型/字段/操作/值）与起始号由调用方注入；number_source 是初始表捕获器（持有对象号索引）。
## writer 是同步落盘回调：每条记录立即写入，true 才提交本笔的字典增量。
func start(dictionaries: Dictionary = {}, allocation: Dictionary = {}, number_source = null, writer: Callable = Callable(), prefix_change_entries: int = 0) -> void:
	error = ""
	enabled = true
	_codec = Codec.new(dictionaries)
	_next_object_id = int(allocation.get("next_id", 1))
	_initial_next_id = _next_object_id
	_number_source = number_source
	context_ids = {}
	if number_source != null and number_source.get("context_ids") is Dictionary:
		context_ids = number_source.context_ids
	_writer = writer
	_written_entries = prefix_change_entries
	_stack.clear()
	_steps.clear()
	_open.clear()
	_closure.clear()
	_closure_new_ids.clear()
	_container_entries.clear()
	_system_step = 0
	_known_ids.clear()
	_declaration_ids.clear()
	_declaration_scan = 0
	_pending_born.clear()
	_new_mappings.clear()
	_retained.clear()
	_held_deleted.clear()
	_marks.clear()
	for object_id in range(1, _initial_next_id):
		_known_ids[int(object_id)] = true

func stop() -> void:
	enabled = false
	_retained.clear()
	_held_deleted.clear()
	_marks.clear()
	_stack.clear()
	_open.clear()
	_closure.clear()
	_closure_new_ids.clear()
	_container_entries.clear()
	_writer = Callable()
	_system_step = 0
	_declaration_ids.clear()
	_declaration_scan = 0
	_pending_born.clear()
	_new_mappings.clear()

func dictionaries() -> Dictionary:
	return _codec.dicts.duplicate(true)

## 本步新增的类型/字段/操作/值：只给自上次取走后追加在末尾的那一段（A1）。
func take_dictionary_appends() -> Dictionary:
	return _codec.take_appends()

func allocation() -> Dictionary:
	return {"next_id": _number_source.next_id() if _number_source != null else _next_object_id}

## 开一个撤回标记：此后写出的条目都留一份，可嵌套（后开的标记起点不早于先开的）。返回标记号，失败返回 -1。
func open_mark() -> int:
	if not enabled or not error.is_empty():
		return -1
	_mark_serial += 1
	_marks[_mark_serial] = _retained.size()
	return _mark_serial

## 标记之后按发生顺序写出的全部条目（深拷贝，含子步里的）；标记不存在返回 []，调用方先用 has_mark 区分。
func entries_since(mark: int) -> Array:
	if not _marks.has(mark):
		return []
	return _retained.slice(int(_marks[mark])).duplicate(true)

## 从当前档起算的物理变化条目边界；没有落盘回调时没有可携带边界。
func written_entry_boundary() -> int:
	return _written_entries if _writer.is_valid() else -1

## 此批已由载入器从原档校验；给新标记保留倒写材料，不把旧变化再录一次。
func retain_archive_window(entries:Array, through:int) -> int:
	if not _writer.is_valid() or _written_entries != through or not _stack.is_empty() or not _open.is_empty() or not _marks.is_empty() or not _retained.is_empty() or entries.is_empty():
		return -1
	var mark := open_mark()
	if mark > 0: _retained = entries.duplicate(true)
	return mark

func has_mark(mark: int) -> bool:
	return _marks.has(mark)

## 释放一个标记；全部释放后清空留存区。返回是否真有这个标记。
func release_mark(mark: int) -> bool:
	if not _marks.has(mark):
		return false
	_marks.erase(mark)
	if _marks.is_empty():
		_retained.clear()
		_held_deleted.clear()
	return true

## 撤回成功后丢掉标记之后的留存：这些条目已被倒写抵消；起点晚于新长度的内层标记收回到新长度。
func discard_since(mark: int) -> bool:
	if not _marks.has(mark):
		return false
	var keep: int = int(_marks[mark])
	_retained.resize(keep)
	for other in _marks:
		_marks[other] = mini(int(_marks[other]), keep)
	return true

func _holders_first(removes: Array) -> Array:
	return Validator.holders_first(removes)

func _collect_refs(code: Array, found: Dictionary, depth: int) -> void:
	Validator.collect_refs(code, found, depth)

func record_undo(window: Array, containers: Dictionary = {}, reborn: Dictionary = {}) -> bool:
	return UndoOps.record_undo(self, window, containers, reborn)

func _snapshot_binding(object_id: int):
	return UndoOps.snapshot_binding(self, object_id)

func _restore_rebound(backup: Array) -> void:
	UndoOps.restore_rebound(self, backup)

func _erase_cached_id(object_id: int) -> void:
	UndoOps.erase_cached_id(self, object_id)

func _rebind_object(object_id: int, value) -> void:
	UndoOps.rebind_object(self, object_id, value)

## 已知编号集合的拷贝（只读副本）：撤回用它推出标记窗口开始前的集合。
func known_ids() -> Dictionary:
	return _known_ids.duplicate()

## 当前留存的条目数（只给测试与诊断读）。
func retained_count() -> int:
	return _retained.size()

## 编号→活对象/容器：号源认识的、还没被释放的全部（含已删但对象还活着的）。号源不提供时只给对象。
## 撤回用它建写回器的编号表；容器在无号源的夹具里认不出来，不在表里。
func live_bindings() -> Dictionary:
	if _number_source != null and _number_source.has_method("live_bindings"):
		return _number_source.live_bindings()
	var result: Dictionary = {}
	for instance_id in _object_ids:
		var saved: WeakRef = _objects.get(instance_id)
		var target = saved.get_ref() if saved != null else null
		if target != null:
			result[int(_object_ids[instance_id])] = target
	return result

func begin_step(kind: String, parent_step: int = -1, effect: int = 0, metadata: Dictionary = {}) -> int:
	if not enabled or not error.is_empty():
		return 0
	_close_system_step()
	if not error.is_empty():
		return 0
	if parent_step < 0 and not _stack.is_empty():
		parent_step = int(_stack.back())
	var step_id := _next_step_id
	_next_step_id += 1
	_open[step_id] = {"id":step_id, "kind":kind, "parent":parent_step, "effect":int(effect),
		"entries":[], "segment":{}}
	_stack.append(step_id)
	var start: Dictionary = {"step": step_id, "parent": parent_step, "effect": int(effect), "step_kind": kind}
	for key in metadata:
		if key not in start:
			start[key] = metadata[key]
	if not _emit("step_begin", start):
		_stack.pop_back()
		_open.erase(step_id)
		return 0
	return step_id

func is_open_root(step_id:int) -> bool:
	return _open.has(step_id) and _open[step_id].parent == -1

func end_step(step_id: int) -> Array:
	if not enabled or step_id <= 0 or _stack.is_empty() or int(_stack.back()) != step_id:
		error = "变化步骤必须按嵌套顺序结束"
		return []
	var step: Dictionary = _open.get(step_id, {})
	if step.is_empty():
		error = "变化步骤不存在"
		return []
	var body: Array = step.entries.duplicate(true)
	var result: Array = [int(step.effect), int(step.parent)]
	result.append_array(body)
	if not _emit("step_end", {"step": step_id}):
		return []
	_stack.pop_back()
	_open.erase(step_id)
	if _stack.is_empty():
		# 已交给 journal 的根步不再留在内存；无 writer 的旧消费者仍能读回完整步骤。
		if not _writer.is_valid():
			_steps.append(result)
	else:
		# 子步按发生顺序插在父步当前条目之后；父步此后的同格写入另起一段。
		var parent: Dictionary = _open[int(_stack.back())]
		parent.entries.append([0, 3, result])
		parent.segment.clear()
	return result

func record_change(object: Object, field_name: String, before, after, value_type: String = "variant") -> bool:
	return Steps.record_change(self, object, field_name, before, after)

func record_container_change(container) -> bool:
	return Steps.record_container_change(self, container)

func seed_container_baselines(containers: Array, exclude: Array = [], deleted_slots: Dictionary = {}) -> bool:
	return UndoOps.seed_container_baselines(self, containers, exclude, deleted_slots)

func _commit_write(tail_entries: Array) -> bool:
	return Steps.commit_write(self, tail_entries)

func record_fact(fact: Dictionary) -> bool:
	return Steps.record_fact(self, fact)

func record_delete(object: Object, positions: Array) -> bool:
	return Steps.record_delete(self, object, positions)

func register_birth_object(object: Object) -> bool:
	return Steps.register_birth_object(self, object)

func steps() -> Array:
	_close_system_step()
	return _steps.duplicate(true)

func take_steps() -> Array:
	_close_system_step()
	# 移交所有权：返回已结束根步的原数组，内部换新数组；不再深拷贝后丢弃旧账。
	var result: Array = _steps
	_steps = []
	return result

## 只查不分配：记录器是否已给这个对象编过号（出生条目已写、或初始表里有）。discard_unpublished 靠它判断要不要记删除。
func object_id_known(object: Object) -> bool:
	return object != null and _known_id(object) > 0

## 对象或容器是否已有号；只查不分配（plan:20）。
func value_known(value) -> bool:
	return value != null and _known_id(value) > 0

func object_id(object: Object) -> int:
	if object == null:
		return 0
	return _object_id(object)

# 编号字典已拆到 change_recorder_codec.gd
# ---------------------------------------------------------------- 编号与值编码

func _object_id(object: Object) -> int:
	return Encoder.object_id(self, object)

func _known_id(value) -> int:
	return Encoder.known_id(self, value)

func _ensure_reference(value) -> int:
	return Encoder.ensure_reference(self, value)

func _begin_write() -> void:
	_closure.clear()
	_closure_new_ids.clear()
	_container_entries.clear()
	_pending_born.clear()
	_new_mappings.clear()

func _abandon_write() -> void:
	for mapping in _new_mappings:
		if bool(mapping[0]):
			_object_ids.erase(int(mapping[1]))
			_objects.erase(int(mapping[1]))
		else:
			_object_ids.erase(int(mapping[1]))
	_new_mappings.clear()
	_closure.clear()
	_closure_new_ids.clear()
	_container_entries.clear()
	_pending_born.clear()

func _close_closure() -> Array:
	return Encoder.close_closure(self)

func _append_unless_default(fields: Array, type_name: String, name: String, kind: String, raw, code: Array) -> void:
	Encoder.append_unless_default(self, fields, type_name, name, kind, raw, code)

func _container_birth_fields(container, type_name: String) -> Array:
	return Encoder.container_birth_fields(self, container, type_name)

func _emit(kind: String, payload: Dictionary) -> bool:
	return Steps.emit(self, kind, payload)

func _commit_emit() -> void:
	Steps.commit_emit(self)

func _revert_known(journal: Array) -> void:
	Steps.revert_known(self, journal)

func _sync_declarations() -> void:
	Steps.sync_declarations(self)

func _current_step_id() -> int:
	return int(_current_step().get("id", 0))

func _allocate_number(object = null) -> int:
	var id: int = 0
	if _number_source != null and object != null:
		id = int(_number_source.number_for(object, true))
	if id <= 0:
		if _number_source != null:
			id = int(_number_source.allocate_number())
		if id <= 0:
			id = _next_object_id
			_next_object_id += 1
	elif _number_source != null:
		_next_object_id = maxi(_next_object_id, int(_number_source.next_id()))
	return id

var _born_emitted: Dictionary = {}
var _initial_next_id: int = 1

func _field_items(object: Object, type_name: String, skip_runtime: bool) -> Array:
	return Encoder.field_items(self, object, type_name, skip_runtime)

func _value_code(value, record_content: bool, allow_allocate: bool = true) -> Array:
	return Encoder.value_code(self, value, record_content, allow_allocate)

func _content_code(container, allow_allocate: bool = true) -> Array:
	return Encoder.content_code(self, container, allow_allocate)

func _patch_codes(previous, content: Array, container) -> Array:
	return Encoder.patch_codes(self, previous, content, container)

func _container_id(container) -> int:
	return Encoder.container_id(self, container)

func _fallback_identity(container) -> int:
	return Encoder.fallback_identity(self, container)

func _current_step() -> Dictionary:
	if not _stack.is_empty():
		return _open[int(_stack.back())]
	return _open[_ensure_system_step()]

func _append_step_entries(step: Dictionary, entries: Array) -> void:
	Steps.append_step_entries(self, step, entries)

func _ensure_system_step() -> int:
	return Steps.ensure_system_step(self)

func _close_system_step() -> void:
	Steps.close_system_step(self)

func _type_name(object: Object) -> String:
	return Encoder.type_name(object)

func _context_label(object: Object) -> String:
	return Encoder.context_label(object)

static func validate_step_records(records: Array, existing_objects: Array = [], dictionaries: Dictionary = {}, known_set = null) -> Dictionary:
	return Validator.validate_step_records(records, existing_objects, dictionaries, known_set)

static func _validate_step(record, known: Dictionary, types: int, fields: int, shared: bool = false, declarations: Dictionary = {}, journal = null) -> Dictionary:
	return Validator.validate_step(record, known, types, fields, shared, declarations, journal)

static func _validate_entry(entry, seen: Dictionary, born: Array, removed: Array, types: int, fields: int, declarations: Dictionary = {}, frame_born: Dictionary = {}, journal = null) -> Dictionary:
	return Validator.validate_entry(entry, seen, born, removed, types, fields, declarations, frame_born, journal)
