extends RefCounted

const Result = preload("res://scripts/match/replay_rebuild_result.gd")
const Capture = preload("res://scripts/match/replay_initial_state.gd")

# 只准备新建对象的来源；不执行规则、不安装全局状态。
# 本入口只管「从私有重建结果里挑出运行对象清单」；给一批对象发来源的规则在 bind_objects，出生条目工厂共用。
static func prepare(result, context:SessionContext) -> Dictionary:
	if not result is RefCounted or result.get_script() != Result or not result.ok or result.handed_over:
		return _reject("不是可准备的私有重建结果")
	if not SessionGeneration.validate_context(context).ok: return _reject("恢复来源无效")
	if not result.execution.get("context_groups") is Array or not result.execution.get("runtime_objects") is Array:
		return _reject("运行对象清单缺失或无效")
	var subjects:Dictionary = {}
	for code in result.execution.runtime_objects:
		if not code is Array or code.size() != 2 or not code[0] is String or code[0] != "r" or not Capture._index(code[1],2147483647):
			return _reject("运行对象引用无效")
		var id:int = int(code[1])
		var value = result.objects.get(id)
		if subjects.has(id) or not (value is BaseObject or value is BaseFunc): return _reject("运行对象重复、缺失或类型无效",id)
		if not result.owns_created_object(id,value): return _reject("运行对象不是本结果新建的对象",id)
		subjects[id] = value
	var groups:Dictionary = {}
	for pair in result.execution.context_groups:
		if not pair is Array or pair.size() != 2 or not Capture._index(pair[0],2147483647) or not Capture._index(pair[1],2147483647): return _reject("上下文分组无效")
		var id:int = int(pair[0])
		if groups.has(id) or not subjects.has(id) or not (subjects[id] is BaseEffect or subjects[id] is BaseFunc): return _reject("上下文对象无效",id)
		groups[id] = int(pair[1])
	var bound:Dictionary = bind_objects(subjects,context,"execution.runtime_objects",groups,result.context_groups)
	# 绑定中途失败时前面的对象可能已领了来源，整个私有结果不能再被信任（与拆分前行为一致）。
	if not bound.ok and bound.error == "运行来源绑定失败": result.invalidate("运行来源准备失败")
	return bound

# 给一批「刚造出、从未绑定」的对象发本局新来源：先排好依赖顺序、核全部合法，再统一绑定，失败不留局部绑定。
# subjects：{编号: BaseObject 或 BaseFunc}；label：错误路径前缀，调用方说明这批对象的来历。
static func bind_objects(subjects:Dictionary, context:SessionContext, label:String, groups:Dictionary, handles:Dictionary) -> Dictionary:
	if not SessionGeneration.validate_context(context).ok: return _reject("恢复来源无效",0,label)
	var ids:Dictionary = {}
	for id in subjects:
		var value = subjects[id]
		if not (value is BaseObject or value is BaseFunc): return _reject("运行对象重复、缺失或类型无效",int(id),label)
		if SessionGeneration.origin_of(value).reason != &"unbound_origin": return _reject("已绑定对象不能重新领取来源",int(id),label)
		if (value is BaseEffect or value is BaseFunc) and value.runtime_context() != null: return _reject("旧运行对象不能重新领取来源",int(id),label)
		if (value is BaseEffect or value is BaseFunc) and not groups.has(id): return _reject("缺少上下文组号",int(id),label)
		ids[value.get_instance_id()] = int(id)
	var order:Array = []
	var ready:Dictionary = {}
	var dependencies:Dictionary = {}
	for id in subjects:
		var value:Object = subjects[id]
		if value is BaseFunc:
			var needed:Dictionary = {}
			if not _dependencies([value._parameters,value._condition],ids,[],needed,context): return _reject("函数依赖缺少运行声明或含回调",int(id),label)
			dependencies[id] = needed
		else:
			if value is BaseEffect and not _dependencies([value._funcs,value._options],ids,[],{},context): return _reject("效果函数缺少运行声明或含回调",int(id),label)
			order.append(id)
			ready[id] = true
	# 先确定完整顺序再绑定；循环依赖不靠临时删参数绕过原来源门。
	while not dependencies.is_empty():
		var advanced:bool = false
		for id in dependencies.keys():
			var complete:bool = true
			for dependency in dependencies[id]:
				if not ready.has(dependency): complete = false; break
			if not complete: continue
			order.append(id)
			ready[id] = true
			dependencies.erase(id)
			advanced = true
		if not advanced: return _reject("函数来源依赖成环，现有绑定入口无法安全恢复",0,label)
	for id in order:
		var value:Object = subjects[id]
		if value is BaseFunc and not value.execution_capability_status().ok: return _reject("函数无合法注册定义",int(id),label)
	for id in order:
		var value:Object = subjects[id]
		var group:int = groups.get(id,0)
		var bound:Dictionary = SessionGeneration.bind_origin(value,context.token(),context.origin(),handles.get(group))
		if not bound.ok or ((value is BaseEffect or value is BaseFunc) and not value.bind_runtime_context(bound.get("context"))):
			return _reject("运行来源绑定失败",int(id),label)
		if group > 0: handles[group] = bound.context
	return {"ok":true,"error":"","count":subjects.size()}

static func _dependencies(value, ids:Dictionary, visited:Array, found:Dictionary, context:SessionContext = null) -> bool:
	if value is Callable: return false
	if value is BaseFunc or value is BaseEffect:
		if ids.has(value.get_instance_id()):
			found[ids[value.get_instance_id()]] = true
			return true
		if context == null:
			return false
		var origin:Dictionary = SessionGeneration.origin_of(value)
		var runtime_ctx = value.runtime_context()
		if not bool(origin.get("ok", false)) or origin.get("context") == null or not is_same(origin.context.token(), context.token()):
			return false
		if runtime_ctx == null or not SessionGeneration.validate_context(runtime_ctx).ok or not is_same(runtime_ctx.token(), context.token()):
			return false
		if value is BaseFunc and not value.execution_capability_status().ok:
			return false
		return true
	if not (value is Array or value is Dictionary): return true
	for previous in visited:
		if is_same(previous,value): return true
	visited.append(value)
	if value is Dictionary:
		for key in value:
			if not _dependencies(key,ids,visited,found,context) or not _dependencies(value[key],ids,visited,found,context): return false
	else:
		for item in value:
			if not _dependencies(item,ids,visited,found,context): return false
	return true

static func _reject(error:String, id:int = 0, label:String = "execution.runtime_objects") -> Dictionary:
	return {"ok":false,"error":error,"path":label + ("[object=" + str(id) + "]" if id > 0 else ""),"count":0}
