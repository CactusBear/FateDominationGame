extends RefCounted

const Types = preload("res://scripts/match/replay_restore_types.gd")

# 重建结果的持有者：交出后重建器不再管它；自己释放时断开引用并清理整图。
var ok: bool = true
var error: String = ""
var objects: Dictionary = {}
var globals: Dictionary = {}
var header: Dictionary = {}
var roots: Dictionary = {}
var position = ""
var allocation: Dictionary = {}
var execution:Dictionary = {}
var context_groups:Dictionary = {}
var values:Array = []
var _created_objects:Dictionary = {}
var _restored_births:Dictionary = {}
var _ownership:Dictionary = {"handed_over":false}
var handed_over:bool:
	get: return _ownership.handed_over
	set(value): _ownership.handed_over = value


func _init(graph:Dictionary, deferred:Dictionary, table_header:Dictionary, table_roots:Dictionary, table_position, table_allocation:Dictionary, table_execution:Dictionary, table_values:Array = []) -> void:
	objects = graph
	globals = deferred
	header = table_header
	roots = table_roots
	position = table_position
	allocation = table_allocation
	execution = table_execution
	values = table_values
	for id in graph:
		if graph[id] is Object: _created_objects[id] = weakref(graph[id])

func remember_restored_births(born:Dictionary) -> void:
	for value in born.values():
		remember_owned_birth(value)

func remember_owned_birth(value) -> void:
	if value is BaseObject or value is BaseNumber or value is BaseFunc:
		_restored_births[value.get_instance_id()] = weakref(value)

# 仅脱开本结果新建对象的自身引用；字段指向的容器可能被外部共享。
static func _detach_restored_births(births:Dictionary) -> void:
	for ref:WeakRef in births.values():
		var object = ref.get_ref()
		if object != null: Types.detach(object)
	births.clear()

# 来源工厂只处理本结果实际新建的对象，拒绝后来塞入的旧活对象。
func owns_created_object(id:int, value:Object) -> bool:
	var original:WeakRef = _created_objects.get(id)
	return ok and not handed_over and original != null and is_same(original.get_ref(),value)

# 执行位置段只引用本表编号；值码仍走同一标量字典，不另造解码格式。
func resolve(code):
	if not code is Array or code.size() != 2: return null
	if code[0] == "r": return objects.get(int(code[1]))
	if code[0] != "v" or int(code[1]) < 1 or int(code[1]) > values.size(): return null
	return values[int(code[1]) - 1]


# 交出管理权后，重建器的 discard/再次prepare/销毁都不再释放本结果。
func hand_over() -> bool:
	if handed_over or not ok: return false
	handed_over = true
	return true


# 仅供创建本结果的重建器在未交出时调用：旧结果失效并释放整图。
func invalidate(reason:String = "准备结果已失效") -> bool:
	if handed_over or not ok: return false
	ok = false
	error = reason
	Types.release_graph(objects,globals)
	values.clear()
	_created_objects.clear()
	return true


# 与全局槽同批交出，不能先清空编号表来放弃断环责任。
func ownership_backing() -> Dictionary:
	return _ownership

# 接收方仅在全局使用关系解除后调用，外部仍持有旧回执时也必须失效。
func retire() -> void:
	ok = false
	error = "已安装结果已退出对局"
	_detach_restored_births(_restored_births)
	Types.release_graph(objects,globals)
	values.clear()
	_created_objects.clear()


func _notification(what:int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_detach_restored_births(_restored_births)
		Types.release_graph(objects,globals)
		values.clear()
		_created_objects.clear()
