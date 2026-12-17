extends RefCounted

## 执行已校验的写回条目。字段读写器由调用方按本档字段号注册；
## 本类不依赖具体规则类；创建对象交给 ReplayBirthFactory，且只在调用方注入出生收尾回调后才启用，
## 未注入时对「增」具名拒绝。
## 「删」把编号表里该号换成已删记号（D90.19-89）：类型怎么读由调用方注入（set_type_reader），未注入具名拒绝。
## 撤回「删」（倒写里的「增」）：已删记号里的原对象还活着就绑回原号、字段不动；已释放或本是容器就交工厂按删除时内容重造。
## 倒写里的事实条目是「收回」：交调用方注入的收回回调（set_fact_retractor），未注入具名拒绝。
## 动第一笔之前先整体预检本步的删除/放回/收回（D90.19-92）：全对才写，有一条不对一笔不写。
## 普通字段的前态不一致仍是写到哪查哪，不在预检范围。
const Recorder = preload("res://scripts/match/change_recorder.gd")
const Decoder = preload("res://scripts/match/replay_value_decoder.gd")
const CodecOps = preload("res://scripts/match/replay_change_applier_codec.gd")
const BirthFactory = preload("res://scripts/match/replay_birth_factory.gd")
const DeletedSlot = preload("res://scripts/match/replay_deleted_slot.gd")

var _handlers: Dictionary = {}
var error: String = ""
## 编号表：开局 attach 建一次，之后只通过 bind_object/unbind_object 增删（计划第二节第 1 条）。
## 正查表 id→活对象/容器，或已删记号（DeletedSlot）；反查表按实例号/容器身份找回编号，用于写回前后态比较，只收活的。
var _bindings: Dictionary = {}
## 已删编号集合（编号→true）：与 _bindings 里的已删记号一一对应，供 bindings_snapshot 排除、deleted_ids 列出。
var _deleted: Dictionary = {}
var _reverse: Dictionary = {"objects": {}, "containers": {}}
var _attached: bool = false

func register_field(field_id: int, reader: Callable, writer: Callable) -> bool:
	if field_id <= 0 or not reader.is_valid() or not writer.is_valid():
		error = "字段写回器声明无效"
		return false
	if _handlers.has(field_id):
		error = "字段写回器重复注册: " + str(field_id)
		return false
	_handlers[field_id] = {"reader":reader, "writer":writer}
	return true

func has_field(field_id: int) -> bool:
	return _handlers.has(field_id)

## 建表一次：复制调用方的编号表，之后外部再改原字典不影响本写回器。
## 同一对象/容器出现在两个编号下会让反查歧义，直接拒绝，不静默取其一。
func attach(bindings: Dictionary) -> bool:
	error = ""
	_bindings = {}
	_deleted = {}
	_reverse = {"objects": {}, "containers": {}}
	_attached = false
	for bound_id in bindings:
		if not _bind(int(bound_id), bindings[bound_id]):
			_bindings = {}
			_deleted = {}
			_reverse = {"objects": {}, "containers": {}}
			return false
	_attached = true
	return true

## 登记一个新对象（对象工厂造出一个对象后调用）。编号已占用（含已删记号，编号不重用）或对象已绑在别的编号下都拒绝。
func bind_object(object_id: int, value) -> bool:
	error = ""
	if not _attached:
		error = "写回器未绑定对象表"
		return false
	return _bind(object_id, value)

## 注销一个对象（对象被删除后调用）。编号未绑定时拒绝。
func unbind_object(object_id: int) -> bool:
	error = ""
	if not _attached:
		error = "写回器未绑定对象表"
		return false
	if not _bindings.has(object_id) or _deleted.has(object_id):
		error = "注销对象未绑定: " + str(object_id)
		return false
	_unbind(object_id)
	_bindings.erase(object_id)
	return true

## 把一个号登记成「已删」：原对象（可为空）只留弱引用。撤回用——窗口里被删的对象，倒写时按它放回。
## 号已被占用、或类型名为空拒绝（编号不重用，同 bind_object）。
func mark_deleted(object_id: int, type_name: String, value = null) -> bool:
	error = ""
	if not _attached:
		error = "写回器未绑定对象表"
		return false
	if object_id <= 0 or type_name.is_empty() or _bindings.has(object_id):
		error = "已删记号无效或编号已占用: " + str(object_id)
		return false
	_bindings[object_id] = DeletedSlot.new(type_name, value)
	_deleted[object_id] = true
	return true

func capture_points(plan: Dictionary) -> Array:
	return CodecOps.capture_points(plan, _bindings, _deleted, _handlers)

func restore_points(points: Array) -> void:
	CodecOps.restore_points(points)

## 只摘反查表；正查表由调用方处理（整条删掉或换成已删记号）。
func _unbind(object_id: int) -> void:
	var value = _bindings[object_id]
	if value is Object:
		_reverse.objects.erase(value.get_instance_id())
	elif value is Array or value is Dictionary:
		_reverse.containers.erase(_identity(value))

func is_attached() -> bool:
	return _attached

## 当前编号表的拷贝（含写回过程中新出生并已绑号的对象），只含活的、不含已删记号。字典是拷贝、里面的对象仍是同一批活对象；续录用它建号源。
func bindings_snapshot() -> Dictionary:
	var snapshot: Dictionary = _bindings.duplicate()
	for deleted_id in _deleted:
		snapshot.erase(deleted_id)
	return snapshot

## 已删编号（升序）。续录的下一个号要大于它们，编号不重用。
func deleted_ids() -> Array:
	var ids: Array = _deleted.keys()
	ids.sort()
	return ids

## 旧时点容器可仍持有已注销的来源。仅交接弱引用记号，不重新绑定对象。
func deleted_slots() -> Dictionary:
	var slots := {}
	for id in _deleted:
		slots[id] = _bindings[id]
	return slots

func _bind(object_id: int, value) -> bool:
	if object_id <= 0:
		error = "绑定编号无效: " + str(object_id)
		return false
	if _bindings.has(object_id):
		error = "绑定编号已占用: " + str(object_id)
		return false
	if value is Object:
		var key: int = value.get_instance_id()
		if _reverse.objects.has(key):
			error = "对象已绑定在编号 %d 下，不能再绑到 %d" % [int(_reverse.objects[key]), object_id]
			return false
		_reverse.objects[key] = object_id
	elif value is Array or value is Dictionary:
		# 身份为 0＝原生容器身份扩展不可用：沿用旧口径只进正查表、不进反查表（不报错、不猜）。
		var identity: int = _identity(value)
		if identity != 0:
			if _reverse.containers.has(identity):
				error = "容器已绑定在编号 %d 下，不能再绑到 %d" % [int(_reverse.containers[identity]), object_id]
				return false
			_reverse.containers[identity] = object_id
	else:
		error = "绑定值不是对象或容器: " + str(object_id)
		return false
	_bindings[object_id] = value
	return true

var _fact_writer: Callable = Callable()
## 出生收尾回调：Callable(born:Dictionary)->String，空串＝成功。有效＝启用出生；收尾里发来源、进总表由调用方决定。
var _birth_finish: Callable = Callable()
## 类型读取：Callable(value)->String，与记录器写类型名同一口径；删除条目核类型用。
var _type_reader: Callable = Callable()
## 事实收回：Callable(fact:Dictionary)->bool，收回日志最后一条；核对末尾：Callable(facts:Array)->bool，facts 按日志顺序（旧→新）。
var _fact_retractor: Callable = Callable()
var _fact_tail_check: Callable = Callable()

func set_birth_finish(finish: Callable) -> void:
	_birth_finish = finish

func set_type_reader(reader: Callable) -> void:
	_type_reader = reader

func set_fact_retractor(retract: Callable, tail_check: Callable) -> void:
	_fact_retractor = retract
	_fact_tail_check = tail_check

## 把计划里全部 add 条目一次处理完，再进逐条写回：
##   编号上是已删记号且原对象还活着 → 绑回原号，字段不动；
##   其余（真新出生、原对象已释放、原本是容器）→ 交工厂一次造完（先造壳再填字段、同步互引成立），按出生顺序绑号。
## 绑号这一阶段做过什么记进 undo，后面的收回核对失败时由 _rollback_births 把编号表恢复原样。
## 工厂失败只带出原因：工厂自己不留壳，已做的绑回由调用方按 undo 恢复。
func _build_births(plan: Dictionary, undo: Array) -> bool:
	var births: Array = []
	for entry in plan.entries:
		if not entry is Dictionary or str(entry.get("kind_of_entry", "")) != "add":
			continue
		var id: int = int(entry.get("object", 0))
		if _deleted.has(id):
			var slot = _bindings[id]
			undo.append([id, slot])
			_bindings.erase(id)
			_deleted.erase(id)
			var original = slot.original()
			if original != null:
				if not _bind(id, original):
					return false
				continue
		else:
			undo.append([id, null])
		births.append(entry)
	if births.is_empty():
		return true
	var built: Dictionary = BirthFactory.build(births, plan.get("dictionaries", {}), _bindings, _birth_finish)
	if not bool(built.get("ok", false)):
		error = str(built.get("error", "出生失败"))
		return false
	for id in built.order:
		if not _bind(int(id), built.born[id]):
			return false
	return true

## 撤掉出生阶段对编号表做的事：新绑的号解绑，原来是已删记号的放回记号。逆序处理。
func _rollback_births(undo: Array) -> void:
	for index in range(undo.size() - 1, -1, -1):
		var id: int = int(undo[index][0])
		if _bindings.has(id) and not _deleted.has(id):
			_unbind(id)
			_bindings.erase(id)
		if undo[index][1] != null:
			_bindings[id] = undo[index][1]
			_deleted[id] = true

## 动笔前的整体预检（不写任何东西）：按条目顺序模拟本步的增删，核编号、类型、注入口。
## overlay：本步里已模拟过的号 → [是否活着, 类型名]，后面的条目按它而不是编号表判断。
func _precheck(plan: Dictionary, births_on: bool) -> bool:
	var overlay: Dictionary = {}
	for entry in plan.entries:
		if not entry is Dictionary:
			error = "写回条目无效"
			return false
		var kind: String = str(entry.get("kind_of_entry", "field"))
		var id: int = int(entry.get("object", 0))
		var type_name: String = str(entry.get("type_name", ""))
		match kind:
			"add":
				if not births_on:
					error = "本批不支持创建活对象: %s（待对象工厂）" % str(entry.get("type_name", entry.get("type", "")))
					return false
				if overlay.has(id):
					if bool(overlay[id][0]):
						error = "出生编号无效或重复: " + str(id)
						return false
				elif _deleted.has(id):
					if _bindings[id].type_name != type_name:
						error = "放回对象类型不符: %d 删除时 %s，放回 %s" % [id, _bindings[id].type_name, type_name]
						return false
				elif _bindings.has(id):
					error = "出生编号无效或重复: " + str(id)
					return false
				overlay[id] = [true, type_name]
			"delete":
				if not _type_reader.is_valid():
					error = "删除类型读取未注册"
					return false
				var live_type: String = ""
				if overlay.has(id):
					if not bool(overlay[id][0]):
						error = "删除对象已删除: " + str(id)
						return false
					live_type = str(overlay[id][1])
				elif _deleted.has(id):
					error = "删除对象已删除: " + str(id)
					return false
				elif not _bindings.has(id):
					error = "删除对象未绑定: " + str(id)
					return false
				else:
					live_type = str(_type_reader.call(_bindings[id]))
				if live_type != type_name:
					error = "删除对象类型不符: %d 条目 %s，实际 %s" % [id, type_name, live_type]
					return false
				overlay[id] = [false, type_name]
			"retract":
				if not _fact_retractor.is_valid() or not _fact_tail_check.is_valid():
					error = "事实收回器未注册"
					return false
	return true

## 收回核对：本步要收回的事实按计划顺序是「新→旧」，倒过来必须恰好等于日志末尾那几条。
## 在出生阶段之后做，事实里引用的、本步放回的对象已经绑上号，能解码。
func _check_retracts(plan: Dictionary) -> bool:
	var facts: Array = []
	for entry in plan.entries:
		if str(entry.get("kind_of_entry", "")) != "retract":
			continue
		var fact: Dictionary = _decode_fact(entry)
		if not error.is_empty():
			return false
		facts.append(fact)
	if facts.is_empty():
		return true
	facts.reverse()
	if _fact_tail_check.call(facts) != true:
		error = "事实收回与日志末尾不符（%d 条）" % facts.size()
		return false
	return true

## 删除：编号表里该号换成已删记号，反查表摘掉。预检已核过编号与类型。
func _apply_delete(entry: Dictionary) -> bool:
	var id: int = int(entry.get("object", 0))
	if not _bindings.has(id) or _deleted.has(id):
		error = "删除对象未绑定: " + str(id)
		return false
	var value = _bindings[id]
	_unbind(id)
	_bindings[id] = DeletedSlot.new(str(entry.get("type_name", "")), value)
	_deleted[id] = true
	return true

## 事实条目（计划里 kind_of_entry="fact"）的写入回调由调用方注入；未注入时遇到事实条目直接报错。
func set_fact_writer(writer: Callable) -> void:
	_fact_writer = writer

func _apply_fact(entry: Dictionary) -> bool:
	if not _fact_writer.is_valid():
		error = "事实写回器未注册"
		return false
	var fact: Dictionary = _decode_fact(entry)
	if not error.is_empty():
		return false
	if _fact_writer.call(fact) != true:
		error = "事实写回被拒绝: " + str(entry.get("seq", -1))
		return false
	return true

func _apply_retract(entry: Dictionary) -> bool:
	var fact: Dictionary = _decode_fact(entry)
	if not error.is_empty():
		return false
	if _fact_retractor.call(fact) != true:
		error = "事实收回被拒绝: " + str(entry.get("object", 0))
		return false
	return true

## 计划按字段号给出九字段的名字与值编码，值在写回时才按本档绑定表解码成活动对象/容器。
func _decode_fact(entry: Dictionary) -> Dictionary:
	var codes = entry.get("fact")
	if not codes is Dictionary:
		error = "事实条目形状无效"
		return {}
	var fact: Dictionary = {}
	for name in codes:
		fact[name] = _resolve(codes[name], _bindings)
		if not error.is_empty():
			return {}
	return fact

## 同一个计划里「同号先删、后增」（撤回步骤放回被删对象，D90.19-70）：新增条目本来要在整个计划之前统一处理，
## 这时原对象还绑着。遇到这种情况先按整个计划预检一遍（任一不符一笔不写），再按「后增的编号此前被删过」切成几段顺序执行，
## 每段仍是「先处理新增、再逐条写」。没有这种情况时只有一段，行为与以前完全相同。
func apply(plan: Dictionary) -> bool:
	error = ""
	if not _attached:
		error = "写回器未绑定对象表"
		return false
	if not plan.get("ok", false) or not plan.get("entries") is Array:
		error = "写回计划无效"
		return false
	var chunks: Array = _split_chunks(plan)
	if chunks.size() > 1 and not _precheck(plan, _birth_finish.is_valid()):
		return false
	for chunk in chunks:
		if not _apply_one(chunk):
			return false
	return true

func _split_chunks(plan: Dictionary) -> Array:
	var chunks: Array = []
	var current: Array = []
	var removed: Dictionary = {}
	for entry in plan.entries:
		var kind: String = str(entry.get("kind_of_entry", "field")) if entry is Dictionary else ""
		var id: int = int(entry.get("object", 0)) if entry is Dictionary else 0
		if kind == "add" and removed.has(id) and not current.is_empty():
			var chunk: Dictionary = plan.duplicate()
			chunk["entries"] = current
			chunks.append(chunk)
			current = []
			removed = {}
		if kind == "delete":
			removed[id] = true
		current.append(entry)
	var last: Dictionary = plan.duplicate()
	last["entries"] = current
	chunks.append(last)
	return chunks

func _apply_one(plan: Dictionary) -> bool:
	error = ""
	if not _attached:
		error = "写回器未绑定对象表"
		return false
	if not plan.get("ok", false) or not plan.get("entries") is Array:
		error = "写回计划无效"
		return false
	var codec = Recorder.Codec.new(plan.get("dictionaries", {}))
	_decoder = Decoder.new((plan.get("dictionaries", {}) as Dictionary).get("values", []))
	var bindings: Dictionary = _bindings
	var reverse: Dictionary = _reverse
	var births_on: bool = _birth_finish.is_valid()
	if not _precheck(plan, births_on):
		return false
	var undo: Array = []
	if births_on and not _build_births(plan, undo):
		_rollback_births(undo)
		return false
	if not _check_retracts(plan):
		_rollback_births(undo)
		return false
	for entry in plan.entries:
		var kind: String = str(entry.get("kind_of_entry", "field"))
		match kind:
			"fact":
				if not _apply_fact(entry):
					return false
				continue
			"retract":
				if not _apply_retract(entry):
					return false
				continue
			"delete":
				if not _apply_delete(entry):
					return false
				continue
			"add":
				# 出生与放回已在循环前处理完（预检已确认 births_on）。
				continue
		var object_id: int = int(entry.get("object", 0))
		if not bindings.has(object_id):
			error = "写回对象未绑定: " + str(object_id)
			return false
		if _deleted.has(object_id):
			error = "写回对象已删除: " + str(object_id)
			return false
		if kind == "content":
			if not _apply_content(entry, bindings[object_id], codec, reverse):
				return false
			continue
		var field_id: int = int(entry.get("field", 0))
		if not _handlers.has(field_id):
			error = "写回字段未注册: " + str(field_id) + " " + str(entry.get("field_name", ""))
			return false
		var handler: Dictionary = _handlers[field_id]
		var object = bindings[object_id]
		var label: String = str(object_id) + ":" + str(entry.get("field_name", field_id))
		# 旧值记成「无此值」时不比前态：当前值可能是从未编号的运行期初值（D90.19-78），不必能编码。
		if entry.get("before") != Recorder.MISSING:
			var current: Array = _encode(handler.reader.call(object), reverse, codec)
			if not error.is_empty():
				return false
			if current != entry.get("before"):
				error = "写回前态不一致: " + label
				return false
		var value = _resolve(entry.get("after"), bindings)
		if not error.is_empty():
			return false
		if handler.writer.call(object, value) != true:
			error = "字段写回被拒绝: " + label
			return false
		if entry.get("after") != Recorder.MISSING:
			var written: Array = _encode(handler.reader.call(object), reverse, codec)
			if not error.is_empty():
				return false
			if written != entry.get("after"):
				error = "写回后态不一致: " + label
				return false
	return true

func _apply_content(entry: Dictionary, container, codec, reverse: Dictionary) -> bool:
	return CodecOps.apply_content(self, entry, container, codec, reverse)

func is_same_type(decoded, container) -> bool:
	return CodecOps.is_same_type(decoded, container)

func _encode(value, reverse: Dictionary, codec, depth: int = 0) -> Array:
	return CodecOps.encode(self, value, reverse, codec, depth)

var _decoder = null

func _resolve(code, bindings):
	var value = _decoder.resolve(code, bindings)
	if not _decoder.error.is_empty() and error.is_empty():
		error = _decoder.error
	return value

func _identity(value) -> int:
	return CodecOps.identity(value)
