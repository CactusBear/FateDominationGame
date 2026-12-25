class_name JsonMakerEffectValidator
extends RefCounted

## 效果与积木脚本专用校验器：
## 桥接游戏权威 AllOperations.TABLE / BoardPowerQuery.supports_descriptor / EffectDescriptorCheck，
## 负责 options/funcs 互斥、作用域白名单、参数上下界、全树递归（含 options/script/build_effect/build_card）
## 以及 effect_numbers / option_quantity_index 引用与孤儿条目检查。

var _owner_ref:WeakRef
var _owner:
	get: return _owner_ref.get_ref()
var _maker_ref:WeakRef
var _maker:
	get: return _maker_ref.get_ref()


func _init(maker, owner) -> void:
	_maker_ref = weakref(maker)
	_owner_ref = weakref(owner)


const BODY_CONFLICT := "options 与 funcs 互斥，不能同时填写"

static func conflicting_bodies(data:Dictionary) -> bool:
	return data.has("options") and data.get("funcs") is Array and not data.funcs.is_empty()

func check_effect_shape(data:Dictionary, spec:Dictionary, where:String, obj_kind:String, current_kind:String) -> void:
	var has_opt_key := data.has("options")
	if has_opt_key:
		if not data.options is Array or data.options.is_empty():
			_owner.add_error(_pfx(where) + "options 必须为非空数组（否则会短路 funcs）")
		if conflicting_bodies(data):
			_owner.add_error(_pfx(where) + BODY_CONFLICT)
	else:
		if not data.has("funcs"):
			_owner.add_error(_pfx(where) + "执行步骤（funcs）没填")
		elif not data.funcs is Array:
			_owner.add_error(_pfx(where) + "执行步骤（funcs）应为列表")
	for block in spec.get("blocks", []):
		var key := str(block.key)
		if not data.has(key):
			continue
		if key == "power_query" and current_kind != "" and not (current_kind in ["situation", "event"]):
			if data[key] is Array and not data[key].is_empty():
				_owner.add_warning(_pfx(where) + "仅局势牌与事件牌支持 power_query，当前卡种上该字段运行时不生效")
		if not data[key] is Array:
			_owner.add_error(_pfx(where) + str(block.get("shown", key)) + " 应为列表")
			continue
		var is_pq := key == "power_query"
		for i in data[key].size():
			check_block(data[key][i], _pfx(where) + str(block.get("shown", key)) + " 第 " + str(i + 1) + " 步", is_pq, is_pq and current_kind == "event")
	if obj_kind == "effect":
		var prob:Dictionary = EffectDescriptorCheck.describe_effects_problem([data])
		if not bool(prob.get("ok", false)):
			var msg := str(prob.get("reason", prob.get("message", "效果脚本不符合引擎要求")))
			if not _owner.has_error_containing(msg):
				_owner.add_error(_pfx(where) + "引擎规则校验：" + msg)
		_check_number_refs(data, where)
		_check_option_qty_refs(data, where)


static func missing_slot(op:Dictionary, index:int, value, loop_fill:int) -> bool:
	if value != null or index == loop_fill or index >= op.get("params", []).size(): return false
	var param:Dictionary = op.params[index]
	return bool(param.required) and not param.has("null_label")


func check_block(block, label:String, is_power_query:bool, event_root := false) -> void:
	if not block is Dictionary:
		_owner.add_error(label + " 应为对象")
		return
	if block.has("sub_func"):
		_owner.add_error(label + " 使用了已废弃的 sub_func，请改用常规操作")
		return
	var func_name := str(block.get("func_name", ""))
	if func_name == "":
		_owner.add_error(label + " 缺少操作名")
		return
	if func_name == "pay_magic":
		_owner.add_error(label + " 的 pay_magic 为运行期内部操作，请改用 edit_magic")
	if is_power_query:
		if _maker.block_spec(func_name).get("event_root_only", false) and (not event_root or block.has("condition")):
			_owner.add_error(label + " 的战场地利倍率只能直接放在事件牌威力计算最外层，不支持附加条件")
		if not BoardPowerQuery.supports_descriptor(func_name):
			_owner.add_error(label + " 在 power_query 中不支持操作「" + func_name + "」")
	else:
		if _maker.ops.is_power_only_op(func_name):
			_owner.add_error(label + " 的威力计算块「" + func_name + "」只能写在 power_query 里")
		elif not AllOperations.TABLE.has(func_name):
			_owner.add_error(label + " 的操作「" + func_name + "」未登记在 AllOperations.TABLE 中")
	var op:Dictionary = _maker.ops.operation_of(func_name)
	var all_params:Array = op.get("params", [])
	var required_count := 0
	for i in all_params.size():
		if not _maker.ops.is_internal_param(all_params[i]) and bool(all_params[i].required):
			required_count = i + 1
	var params = block.get("parameters", [])
	if not params is Array:
		_owner.add_error(label + " 的 parameters 应为列表")
		return
	if not op.is_empty():
		if params.size() < required_count:
			_owner.add_error(label + "（" + func_name + "）参数不足：至少需要 " + str(required_count) + " 个")
		if not op.get("variadic", false) and params.size() > all_params.size():
			_owner.add_error(label + "（" + func_name + "）参数过多：最多允许 " + str(all_params.size()) + " 个")
	if block.has("condition") and block.condition is Dictionary:
		if not (block.condition.size() == 1 and block.condition.has("self_var")):
			check_block(block.condition, label + " 的条件", is_power_query)
	var opt_pos:Array = _maker.ops.option_params().get(func_name, [])
	var script_pos:Array = _maker.ops.container_params().get(func_name, [])
	var custom_cards:Array = _maker.schema._custom_cards_of_block(block, _maker.ops)
	for i in params.size():
		var p = params[i]
		if i < all_params.size() and _maker.ops.is_internal_param(all_params[i]) and p != null:
			_owner.add_error(label + " 的第 %d 个参数供运行时使用，请省略或留空" % (i + 1))
		if custom_cards.any(func(hit): return is_same(hit.card, p)):
			continue
		if i < all_params.size() and _maker.param_kind(func_name, all_params[i].name) == "effect_number_only":
			if not (p is Dictionary and p.size() == 1 and p.has("number_index")):
				_owner.add_error(label + " 的倍率必须引用效果数字")
		if opt_pos.has(i) and p is Array:
			for oi in p.size():
				if p[oi] is Dictionary:
					_owner.check_object(p[oi], _maker.item_spec("option"), label + " 选项 " + str(oi + 1), "option")
			continue
		if script_pos.has(i):
			if p is Array:
				for si in p.size():
					check_block(p[si], label + " 子步骤 " + str(si + 1), is_power_query)
				continue
			elif p is Dictionary and p.has("func_name"):
				check_block(p, label + " 子步骤", is_power_query)
				continue
		if func_name == "build_effect" and i == 0 and p is Dictionary:
			_owner.check_object(p, _maker.item_spec("effect"), label + " 内嵌效果", "effect")
			continue
		_check_param_deep(p, label + " 第 " + str(i + 1) + " 个参数", is_power_query)
	for hit in custom_cards:
		_owner.check_object(hit.card, _maker.kind_spec(str(hit.kind)), label + " 的自定义牌", str(hit.kind))


func _check_param_deep(param, label:String, is_power_query:bool) -> void:
	if param is Dictionary:
		if param.has("func_name") or param.has("sub_func"):
			check_block(param, label, is_power_query)
			return
		for k in param:
			_check_param_deep(param[k], label + "." + str(k), is_power_query)
	elif param is Array:
		for i in param.size():
			_check_param_deep(param[i], label + "[" + str(i) + "]", is_power_query)


func _check_number_refs(effect:Dictionary, where:String) -> void:
	var nums = effect.get("effect_numbers", [])
	if not nums is Array:
		return
	var used := {}
	_walk_num_refs(effect, nums.size(), where, used)
	for i in nums.size():
		if not used.has(i):
			_owner.add_warning(_pfx(where) + "效果数字 #" + str(i) + " 未被任何步骤引用（孤儿条目）")


func _walk_num_refs(node, count:int, where:String, used:Dictionary) -> void:
	if node is Dictionary:
		if node.has("number_index"):
			var raw = node.number_index
			if not (raw is int or (raw is float and raw == floor(raw))) or int(raw) < 0 or int(raw) >= count:
				_owner.add_error(_pfx(where) + "引用了越界或非法的效果数字下标 " + str(raw))
			else:
				used[int(raw)] = true
		for k in node:
			if k == "effect_numbers":
				continue
			if k == "parameters" and str(node.get("func_name", "")) == "build_effect":
				continue
			_walk_num_refs(node[k], count, where, used)
	elif node is Array:
		for item in node:
			_walk_num_refs(item, count, where, used)


func _check_option_qty_refs(effect:Dictionary, where:String) -> void:
	var opt_count:int = effect.options.size() if effect.get("options") is Array else 0
	_walk_qty_refs(effect, opt_count, where)


func _walk_qty_refs(node, opt_count:int, where:String) -> void:
	if node is Dictionary:
		if node.has("option_quantity_index"):
			var raw = node.option_quantity_index
			if not (raw is int or (raw is float and raw == floor(raw))) or int(raw) < 0 or int(raw) >= opt_count:
				_owner.add_error(_pfx(where) + "引用了不存在的选项数量下标 " + str(raw))
		for k in node:
			if k == "parameters" and str(node.get("func_name", "")) in ["build_effect", "ask_player_option", "ask_players_secret_option", "queue_optional_effect_for_players"]:
				continue
			_walk_qty_refs(node[k], opt_count, where)
	elif node is Array:
		for item in node:
			_walk_qty_refs(item, opt_count, where)


func _pfx(where:String) -> String:
	return where + "：" if where != "" else ""
