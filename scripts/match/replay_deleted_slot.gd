extends RefCounted

## 编号表里的「已删记号」（D90.19-89/-91）：对象被删除后，它在写回器编号表里的条目不丢，而是换成这个记号。
## 只记两样：删除时的类型名，以及原对象的弱引用（不阻止释放）。容器没法挂弱引用，只记类型名。
## 撤回「删除」时：原对象还活着就把它绑回原编号；已释放（或本是容器）就交对象工厂按删除时记下的内容重造。
## 编号因此永不重用：记号占着这个号，绑定新对象到这个号仍被拒绝。

var type_name: String = ""
var _origin: WeakRef = null


func _init(deleted_type: String, value) -> void:
	type_name = deleted_type
	if value is Object:
		_origin = weakref(value)


## 原对象还活着就返回它，否则返回 null（容器、已释放）。
func original():
	return _origin.get_ref() if _origin != null else null
