extends RefCounted

# 只转换显式现场；不读取单例、不签发来源、不安装或执行规则。
const LOOP_OPERATIONS := {"foreach":"foreach_func", "for":"for_func", "while":"while_func"}
const LOOP_FIELDS := ["kind","iteration","body_index","limit","phase","item_present","condition_result","last_result","item","bodies"]
const VALUE_FIELDS := ["last_result","item","condition_result","bodies"]

static func count_value(value) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 and value == int(value)

#循环实参按被调 exec 的签名验收：第三参可缺省；传了就该是原样 bool，或是可转 int 的有限数值。
#不另立非负/整数/上限规则——那属原 exec 的 int 形参转换与消费语义，恢复时按原值重放。
static func loop_arguments_ok(parameters:Array) -> bool:
	if parameters.size() < 2 or parameters.size() > 3: return false
	#bool 直接放行、不经 float 归一化：存档保留原 bool，转换交给原 int 形参。
	return parameters.size() == 2 or parameters[2] is bool or ((parameters[2] is int or parameters[2] is float) and is_finite(float(parameters[2])))

#选中次数按原记录入口的转换验收：record_selection_usage 原样存传入值(可能留浮点次数)，展开时按 int 转换。
#只挡会让期望列表静默缩短的值，不重验已消耗的配额。
static func selection_count_ok(value) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and int(value) >= 1

static func encode(state:Dictionary, encode_value:Callable) -> Dictionary:
	var run:Dictionary = state.run
	var frames:Array = []
	for frame in run.choice_frames:
		var row:Dictionary = {"function":encode_value.call(frame.function,"waiting.frame.function"),"effect":encode_value.call(frame.effect,"waiting.frame.effect"),"stage":frame.stage,"parameters":[],"loop":{}}
		for value in frame.parameters: row.parameters.append(encode_value.call(value,"waiting.frame.parameters"))
		for name in LOOP_FIELDS:
			if not frame.loop.has(name): continue
			row.loop[name] = encode_value.call(frame.loop[name],"waiting.loop." + name) if name in VALUE_FIELDS else frame.loop[name]
		frames.append(row)
	var funcs:Array = []
	for f in run.funcs: funcs.append(encode_value.call(f,"waiting.run.funcs"))
	return {"choice":encode_value.call(state.choice,"waiting.choice"),"run":{"effect":encode_value.call(run.effect,"waiting.run.effect"),"funcs":funcs,"index":run.index,"applied":run.applied,"choice_frames":frames}}

static func decode(state, resolve:Callable, value_count:int, parent_mode:String = "") -> Dictionary:
	if not state is Dictionary or state.size() != 2 or not state.has_all(["choice","run"]): return bad("等待记录形状无效")
	var wire = state.run
	if not wire is Dictionary or wire.size() != 5 or not wire.has_all(["effect","funcs","index","applied","choice_frames"]): return bad("父执行记录形状无效")
	if not wire.funcs is Array or not wire.choice_frames is Array or not count_value(wire.index) or not wire.applied is bool: return bad("父执行记录字段无效")
	var references:Array = [state.choice,wire.effect] + wire.funcs
	for row in wire.choice_frames:
		if not row is Dictionary or row.size() != 5 or not row.has_all(["function","effect","stage","parameters","loop"]): return bad("父调用帧字段不完整")
		if not row.parameters is Array or not row.loop is Dictionary: return bad("参数或循环字段无效")
		references.append_array([row.function,row.effect] + row.parameters)
		for name in VALUE_FIELDS:
			if row.loop.get(name) is Array: references.append(row.loop[name])
			elif not parent_mode.is_empty() and row.loop.has(name): return bad("循环字段缺少值引用: " + name)
	for code in references:
		if not code is Array or code.size() != 2 or not code[0] is String or code[0] not in ["v","r"]: return bad("现场引用形状无效")
		if not count_value(code[1]) or code[1] < 1: return bad("现场引用编号无效")
		if code[0] == "v" and code[1] > value_count: return bad("现场值编号越界")
		if code[0] == "r" and resolve.call(code) == null: return bad("现场对象引用悬空")
	var run:Dictionary = {"effect":resolve.call(wire.effect),"funcs":[],"index":int(wire.index),"applied":wire.applied,"choice_frames":[]}
	for code in wire.funcs: run.funcs.append(resolve.call(code))
	for row in wire.choice_frames:
		var frame:Dictionary = {"function":resolve.call(row.function),"effect":resolve.call(row.effect),"stage":row.stage,"parameters":[],"loop":{}}
		for code in row.parameters: frame.parameters.append(resolve.call(code))
		for name in row.loop:
			if name not in LOOP_FIELDS: return bad("未知循环字段: " + str(name))
			var value = row.loop[name]
			frame.loop[name] = resolve.call(value) if name in VALUE_FIELDS and value is Array else value
		for name in ["iteration","body_index","limit"]:
			if not count_value(frame.loop.get(name)): return bad("循环下标无效: " + name)
			frame.loop[name] = int(frame.loop[name])
		run.choice_frames.append(frame)
	var decoded:Dictionary = {"choice":resolve.call(state.choice),"run":run}
	var checked:Dictionary = validate(decoded) if parent_mode.is_empty() else validate_single_parent(decoded, parent_mode)
	return {"ok":true,"error":"","state":decoded} if checked.ok else checked

static func validate(state:Dictionary) -> Dictionary:
	if not state.get("choice") is BaseEffect or not state.get("run") is Dictionary: return bad("等待或父效果无效")
	var run:Dictionary = state.run
	if not run.get("effect") is BaseEffect or state.choice == run.effect: return bad("父效果无效")
	if run.effect._is_manual or state.choice._is_manual: return bad("手动效果前态尚不支持恢复")
	if not run.get("funcs") is Array or not count_value(run.get("index")) or not run.get("applied") is bool: return bad("父函数列表或执行下标无效")
	if run.index >= run.funcs.size(): return bad("父执行下标越界")
	if not run.get("choice_frames") is Array or run.choice_frames.is_empty(): return bad("缺少父调用帧")
	var functions := _validate_parent_functions(run)
	if not functions.ok: return functions
	return _validate_frames(run)

static func validate_single_parent(state:Dictionary, mode:String) -> Dictionary:
	var run = state.get("run")
	if not run is Dictionary: return bad("缺少父执行记录")
	var frames = run.get("choice_frames")
	if not frames is Array: return bad("缺少父调用帧列表")
	if mode == "in_function":
		if frames.size() != 1: return bad("函数内暂停必须保留一层父调用帧")
		var checked := validate(state)
		if not checked.ok: return checked
		var frame:Dictionary = frames[0]
		var body = frame.parameters[0]
		var bodies:Array = frame.loop.bodies
		if body is Array:
			if not is_same(bodies, body): return bad("循环体与父函数实参不是同一数组")
		elif bodies.size() != 1 or not is_same(bodies[0], body):
			return bad("单项循环体与父函数实参不一致")
		return checked
	if mode != "after_function" or not frames.is_empty(): return bad("普通返回不能携带父调用帧")
	if not state.get("choice") is BaseEffect or not run.get("effect") is BaseEffect or is_same(state.choice, run.effect): return bad("等待或父效果无效")
	if run.effect._is_manual or state.choice._is_manual: return bad("手动效果前态尚不支持恢复")
	if not run.get("funcs") is Array or not run.get("applied") is bool: return bad("父函数列表或执行标记无效")
	if not count_value(run.get("index")) or run.index < 1 or run.index > run.funcs.size(): return bad("父函数返回游标越界")
	return _validate_parent_functions(run)

static func _validate_parent_functions(run:Dictionary) -> Dictionary:
	#期望列表由另一处保存的规则状态(_options+_chosen_selection)重算，与 run.funcs 独立互校。
	if run.effect.has_options():
		for idx in run.effect._chosen_selection:
			if not (idx is int) or idx < 0 or idx >= run.effect._options.size(): return bad("选择下标无效")
			if not selection_count_ok(run.effect._chosen_selection[idx]): return bad("选择次数无效")
		#按待核列表的实际长度推导展开总长：只用除法与剩余量，不先乘巨大次数，避免比较前就耗尽内存。
		var remaining:int = run.funcs.size()
		for idx in run.effect._chosen_selection:
			var branch:Array = run.effect._options[idx].get("funcs", [])
			#空分支不管次数多大都不产生函数，可能是合法状态，不参与长度换算。
			if branch.is_empty(): continue
			var count:int = int(run.effect._chosen_selection[idx])
			if count <= 0 or count > remaining / branch.size(): return bad("父函数列表与效果不一致")
			remaining -= count * branch.size()
		if remaining != 0: return bad("父函数列表与效果不一致")
	var expected:Array = run.effect.get_chosen_funcs() if run.effect.has_options() else run.effect._funcs
	#整体数组比较不可用：必须长度相同且逐元素同一实例同序(同名同参不同实例要判不等)。
	if run.funcs.size() != expected.size(): return bad("父函数列表与效果不一致")
	for i in run.funcs.size():
		if not is_same(run.funcs[i],expected[i]): return bad("父函数列表与效果不一致")
	for f in run.funcs:
		if not f is BaseFunc: return bad("父函数类型无效")
	return {"ok":true,"error":""}

static func _validate_frames(run:Dictionary) -> Dictionary:
	for frame in run.choice_frames:
		if not frame is Dictionary or not frame.get("function") is BaseFunc or frame.get("effect") != run.effect: return bad("帧所属效果无效")
		if not frame.get("stage") is String or frame.stage != "call": return bad("尚不支持此函数阶段")
		if not frame.get("parameters") is Array or not frame.get("loop") is Dictionary: return bad("缺少参数或循环现场")
		var loop:Dictionary = frame.loop
		if not loop.get("kind") is String or not LOOP_OPERATIONS.has(loop.kind) or frame.function._name != LOOP_OPERATIONS[loop.kind]: return bad("循环类型与函数不一致")
		if not loop.get("bodies") is Array or not loop.has("last_result"): return bad("循环体或上次结果缺失")
		for name in ["iteration","body_index","limit"]:
			if not count_value(loop.get(name)): return bad("循环下标无效: " + name)
		if loop.iteration >= loop.limit or loop.body_index > loop.bodies.size(): return bad("循环游标越界")
		if loop.kind == "foreach":
			if not loop.get("item_present") is bool or not loop.has("item"): return bad("当前项存在性未声明")
			if not loop_arguments_ok(frame.parameters) or not frame.parameters[1] is Array: return bad("遍历参数无效")
		elif loop.kind == "for":
			if frame.parameters.size() != 2: return bad("计数循环参数无效")
		elif loop.kind == "while":
			if not loop_arguments_ok(frame.parameters): return bad("条件循环参数无效")
			if not loop.get("phase") is String or loop.phase not in ["condition","condition_ready","body"]: return bad("条件循环阶段无效")
			if loop.phase != "condition" and not loop.has("condition_result"): return bad("条件结果缺失")
	if run.choice_frames[0].function != run.funcs[int(run.index)]: return bad("父游标与调用帧不一致")
	return {"ok":true,"error":""}

static func bad(reason:String) -> Dictionary:
	return {"ok":false,"error":reason}
