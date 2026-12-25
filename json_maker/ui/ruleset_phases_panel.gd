extends ScrollContainer

const Flow = preload("res://scripts/system/global/match_phase_flow.gd")

const OP_CHOICES := [
	["edit_score", "修改战果 (edit_score)"],
	["edit_magic", "修改魔力 (edit_magic)"],
	[Flow.DRAW, "从牌库抽 1 张牌 (draw_card_from_pl_deck_to_hand)"],
]
const TARGET_CHOICES := [
	["all_active", "全体存活玩家 (all_active)"],
	["first_active", "顺位首位存活玩家 (first_active)"],
]

var host
var form
var phase_list: ItemList
var phase_form: VBoxContainer
var action_form: VBoxContainer
var action_list: ItemList
var phase_id_field: LineEdit
var phase_index := -1
var action_index := -1
var custom_flow := false
var linear_actions: Dictionary = {}
var custom_op_ids: Array = []


func setup(editor) -> void:
	host = editor
	form = editor.form
	size_flags_vertical = SIZE_EXPAND_FILL
	var body: HBoxContainer = form.row(self, 14)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(985, 490)
	var left: VBoxContainer = form.panel(body, 248)
	form.title(left, "阶段顺序")
	phase_list = ItemList.new()
	phase_list.name = "Phases"
	phase_list.size_flags_vertical = SIZE_EXPAND_FILL
	phase_list.item_selected.connect(_select_phase)
	left.add_child(phase_list)
	var tools: HBoxContainer = form.row(left)
	form.button(tools, "PhaseUp", "上移", _move_phase.bind(-1))
	form.button(tools, "PhaseDown", "下移", _move_phase.bind(1))
	form.button(tools, "DeletePhase", "删除", _delete_phase)
	form.button(left, "AddPhase", "＋  添加阶段", _add_phase, true)
	phase_form = form.panel(body)
	action_form = form.panel(body)


func load_data() -> void:
	_parse_flow_state()
	_select_phase(0 if not host.data.phases.is_empty() else -1)


func has_pending_phase_id() -> bool:
	return phase_index >= 0 and phase_index < host.data.phases.size() \
		and is_instance_valid(phase_id_field) and phase_id_field.text != host.data.phases[phase_index].name


func operation_count() -> int:
	if custom_flow:
		return custom_op_ids.size()
	var total := 0
	for key in linear_actions:
		total += linear_actions[key].size()
	return total


func _time_point_choices() -> Array:
	var out: Array = []
	for key in TimePoints.shown_time_points:
		out.append([str(key), "%s (%s)" % [str(TimePoints.shown_time_points[key]), str(key)]])
	return out


func _parse_flow_state() -> void:
	linear_actions = {}
	custom_op_ids = []
	custom_flow = false
	var phases: Array = host.data.get("phases", [])
	for phase in phases:
		if phase is Dictionary and phase.get("name") is String:
			linear_actions[phase.name] = []
	if not host.data.has("phase_flow"):
		return
	var flow = host.data.get("phase_flow")
	if not _try_extract_linear(flow, phases):
		custom_flow = true
		linear_actions.clear()
		if flow is Dictionary and flow.get("nodes") is Dictionary:
			for id in flow.nodes:
				var node = flow.nodes[id]
				if node is Dictionary and node.get("type") == "operation":
					custom_op_ids.append(str(id))


func _try_extract_linear(flow: Variant, phases: Array) -> bool:
	if not flow is Dictionary or not flow.get("entry") is String or not flow.get("nodes") is Dictionary:
		return false
	if phases.is_empty():
		return false
	var nodes: Dictionary = flow.nodes
	var cursor: String = flow.entry
	var visited := {}
	var extracted := {}
	for i in phases.size():
		var phase: Dictionary = phases[i]
		if not nodes.has(cursor) or visited.has(cursor):
			return false
		var stage = nodes[cursor]
		if not stage is Dictionary or stage.get("type") != "stage" or stage.get("phase") != phase.name:
			return false
		visited[cursor] = true
		var next_id = stage.get("next")
		if not next_id is String or not nodes.has(next_id):
			return false
		cursor = next_id
		var ops: Array = []
		while nodes.has(cursor) and nodes[cursor] is Dictionary and nodes[cursor].get("type") == "operation":
			if visited.has(cursor):
				return false
			visited[cursor] = true
			var op_node: Dictionary = nodes[cursor]
			var entry := {
				"id": cursor,
				"func_name": str(op_node.get("func_name", "edit_score")),
				"target": str(op_node.get("target", "all_active")),
			}
			if op_node.has("amount"):
				entry["amount"] = int(op_node.amount)
			ops.append(entry)
			var after = op_node.get("next")
			if not after is String or not nodes.has(after):
				return false
			cursor = after
		extracted[phase.name] = ops
	if not nodes.has(cursor) or visited.has(cursor):
		return false
	var tail = nodes[cursor]
	if not tail is Dictionary or tail.get("type") != "end":
		return false
	visited[cursor] = true
	if visited.size() != nodes.size():
		return false
	linear_actions = extracted
	return true


func _sync_linear_flow() -> void:
	if custom_flow:
		return
	var phases: Array = host.data.phases
	var has_ops := false
	for phase in phases:
		if not linear_actions.get(phase.name, []).is_empty():
			has_ops = true
			break
	if not has_ops or phases.is_empty():
		host.data.erase("phase_flow")
		return
	var chain: Array = []
	for phase in phases:
		chain.append({"id": "stage_" + phase.name, "node": {"type": "stage", "phase": phase.name, "next": ""}})
		for op in linear_actions.get(phase.name, []):
			var op_node := {
				"type": "operation",
				"func_name": str(op.func_name),
				"target": str(op.target),
				"next": "",
			}
			if str(op.func_name) != Flow.DRAW:
				op_node["amount"] = int(op.get("amount", 1))
			chain.append({"id": str(op.id), "node": op_node})
	var nodes := {}
	for i in chain.size():
		var next_id: String = str(chain[i + 1].id) if i + 1 < chain.size() else "end"
		chain[i].node["next"] = next_id
		nodes[str(chain[i].id)] = chain[i].node
	nodes["end"] = {"type": "end"}
	host.data["phase_flow"] = {"entry": str(chain[0].id), "nodes": nodes}


func _next_phase_id() -> String:
	var ids: Array = host.data.phases.map(func(item): return str(item.name))
	var i := 1
	while ids.has("phase_" + str(i)):
		i += 1
	return "phase_" + str(i)


func _next_op_id() -> String:
	var used := {}
	for key in linear_actions:
		for op in linear_actions[key]:
			used[str(op.id)] = true
	var i := 1
	while used.has("op_" + str(i)):
		i += 1
	return "op_" + str(i)


func _add_phase() -> void:
	var phase: Dictionary = host.ui.maker.blank("ruleset_phase")
	phase.name = _next_phase_id()
	phase.label = "新阶段 %d" % (host.data.phases.size() + 1)
	host.data.phases.append(phase)
	if not custom_flow:
		linear_actions[phase.name] = []
		_sync_linear_flow()
	_select_phase(host.data.phases.size() - 1)
	host.mark_changed()


func _move_phase(delta: int) -> void:
	var next := phase_index + delta
	if phase_index < 0 or next < 0 or next >= host.data.phases.size():
		return
	var entry = host.data.phases.pop_at(phase_index)
	host.data.phases.insert(next, entry)
	_sync_linear_flow()
	_select_phase(next)
	host.mark_changed()


func _delete_phase() -> void:
	if phase_index < 0:
		return
	var phase: Dictionary = host.data.phases[phase_index]
	var op_count: int = linear_actions.get(phase.name, []).size() if not custom_flow else 0
	var detail := "删除阶段「%s」" % phase.label + ("及其 %d 个操作动作？" % op_count if op_count > 0 else "？")
	host.ui.widgets.confirm("确认删除", detail, "删除", func():
		host.data.phases.remove_at(phase_index)
		if not custom_flow:
			linear_actions.erase(phase.name)
			_sync_linear_flow()
		_select_phase(mini(phase_index, host.data.phases.size() - 1))
		host.mark_changed())


func _rename_phase(value: String, phase: Dictionary) -> void:
	if value == phase.name:
		refresh_summary()
		return
	var trimmed := value.strip_edges()
	if trimmed.is_empty() or host.data.phases.any(func(other): return other.name == trimmed):
		host.show_message("阶段标识为空或重复，切换阶段时将保留上一个有效标识。", true)
		return
	var old_name: String = phase.name
	phase.name = trimmed
	if not custom_flow:
		linear_actions[trimmed] = linear_actions.get(old_name, [])
		linear_actions.erase(old_name)
		_sync_linear_flow()
	elif host.data.has("phase_flow") and host.data.phase_flow.get("nodes") is Dictionary:
		for node in host.data.phase_flow.nodes.values():
			if node is Dictionary and node.get("type") == "stage" and node.get("phase") == old_name:
				node.phase = trimmed
	host.mark_changed()


func _set_phase_bool(value: bool, phase: Dictionary, key: String, default_value: bool) -> void:
	if value == default_value:
		phase.erase(key)
	else:
		phase[key] = value
	host.mark_changed()


func _select_phase(index: int) -> void:
	phase_index = index
	phase_id_field = null
	host.ui.widgets.clear(phase_form)
	form.title(phase_form, "阶段属性")
	if index < 0 or index >= host.data.phases.size():
		phase_form.add_child(host.ui.widgets.hint("从左侧添加阶段，或打开已有规则集。"))
		_select_action(-1)
		return
	var phase: Dictionary = host.data.phases[index]
	var tp_choices := _time_point_choices()
	form.text(phase_form, "PhaseLabel", "显示名称", str(phase.get("label", "")), func(v): phase.label = v; host.mark_changed())
	phase_id_field = form.text(phase_form, "PhaseId", "阶段标识", str(phase.get("name", "")), _rename_phase.bind(phase))
	form.choice(phase_form, "PhaseStart", "开始时点", tp_choices, str(phase.get("start", "")), func(v): phase.start = v; host.mark_changed())
	form.choice(phase_form, "PhaseMid", "进行时点", tp_choices, str(phase.get("mid", "")), func(v): phase.mid = v; host.mark_changed())
	form.choice(phase_form, "PhaseEnd", "结束时点", tp_choices, str(phase.get("end", "")), func(v): phase.end = v; host.mark_changed())
	form.toggle(phase_form, "RevealEvents", "进入时翻开明暗事件 (reveal_events)", bool(phase.get("reveal_events", false)), _set_phase_bool.bind(phase, "reveal_events", false))
	form.toggle(phase_form, "ResolveBattle", "阶段结算战斗 (resolve_battle)", bool(phase.get("resolve_battle", false)), _set_phase_bool.bind(phase, "resolve_battle", false))
	form.toggle(phase_form, "PlayerWindow", "开启逐人行动窗口 (player_window)", bool(phase.get("player_window", true)), _set_phase_bool.bind(phase, "player_window", true))
	var current_ops := _current_ops()
	_select_action(0 if not current_ops.is_empty() else -1)


func _current_ops() -> Array:
	if custom_flow:
		return custom_op_ids
	if phase_index < 0 or phase_index >= host.data.phases.size():
		return []
	var key: String = str(host.data.phases[phase_index].name)
	if not linear_actions.has(key):
		linear_actions[key] = []
	return linear_actions[key]


func _add_action() -> void:
	if custom_flow or phase_index < 0:
		return
	var op: Dictionary = host.ui.maker.blank("ruleset_operation")
	op["id"] = _next_op_id()
	op.erase("type")
	op.erase("next")
	var ops := _current_ops()
	ops.append(op)
	_sync_linear_flow()
	_select_action(ops.size() - 1)
	host.mark_changed()


func _move_action(delta: int) -> void:
	if custom_flow:
		return
	var ops := _current_ops()
	var next := action_index + delta
	if action_index < 0 or next < 0 or next >= ops.size():
		return
	var item = ops.pop_at(action_index)
	ops.insert(next, item)
	_sync_linear_flow()
	_select_action(next)
	host.mark_changed()


func _delete_action() -> void:
	if custom_flow or action_index < 0:
		return
	var ops := _current_ops()
	if action_index >= ops.size():
		return
	ops.remove_at(action_index)
	_sync_linear_flow()
	_select_action(mini(action_index, ops.size() - 1))
	host.mark_changed()


func _select_action(index: int) -> void:
	action_index = index
	host.ui.widgets.clear(action_form)
	form.title(action_form, "流程操作节点" if custom_flow else "阶段后动作与参数")
	if custom_flow:
		action_form.add_child(host.ui.widgets.hint("当前规则含自定义流程连线，此处可编辑操作节点参数。"))
	action_list = ItemList.new()
	action_list.name = "Actions"
	action_list.custom_minimum_size.y = 110
	action_list.size_flags_vertical = SIZE_EXPAND_FILL
	action_list.item_selected.connect(_select_action)
	action_form.add_child(action_list)
	var ops := _current_ops()
	if not custom_flow:
		var tools: HBoxContainer = form.row(action_form, 6)
		form.button(tools, "AddAction", "＋ 添加动作", _add_action, true).disabled = phase_index < 0
		form.button(tools, "ActionUp", "上移", _move_action.bind(-1)).disabled = index <= 0
		form.button(tools, "ActionDown", "下移", _move_action.bind(1)).disabled = index < 0 or index + 1 >= ops.size()
		form.button(tools, "DeleteAction", "删除", _delete_action).disabled = index < 0
	if index >= 0 and index < ops.size():
		var op: Dictionary = host.data.phase_flow.nodes[ops[index]] if custom_flow else ops[index]
		form.choice(action_form, "ActionFunc", "动作类型", OP_CHOICES, str(op.get("func_name", "edit_score")), func(v):
			op["func_name"] = v
			if v == Flow.DRAW:
				op.erase("amount")
			elif not op.has("amount"):
				op["amount"] = 1
			_sync_linear_flow()
			_select_action(action_index)
			host.mark_changed())
		form.choice(action_form, "ActionTarget", "目标玩家", TARGET_CHOICES, str(op.get("target", "all_active")), func(v):
			op["target"] = v
			_sync_linear_flow()
			host.mark_changed())
		if str(op.get("func_name", "")) != Flow.DRAW:
			form.number(action_form, "ActionAmount", "变化量", int(op.get("amount", 1)), func(v):
				op["amount"] = v
				_sync_linear_flow()
				host.mark_changed())
		else:
			action_form.add_child(host.ui.widgets.hint("从牌库顶抽 1 张牌，无需填写数量。"))
	refresh_summary()


func refresh_summary() -> void:
	phase_list.clear()
	for i in host.data.phases.size():
		var phase: Dictionary = host.data.phases[i]
		var ops_count: int = linear_actions.get(phase.name, []).size() if not custom_flow else 0
		var suffix := " · %d 动作" % ops_count if ops_count > 0 else ""
		phase_list.add_item("%02d   %s%s" % [i + 1, str(phase.get("label", phase.name)), suffix])
		phase_list.set_item_tooltip(i, str(phase.get("name", "")))
	if phase_index >= 0 and phase_index < phase_list.item_count:
		phase_list.select(phase_index)
	if not is_instance_valid(action_list):
		return
	action_list.clear()
	var ops := _current_ops()
	for i in ops.size():
		var op: Dictionary = host.data.phase_flow.nodes[ops[i]] if custom_flow else ops[i]
		var fn := str(op.get("func_name", ""))
		var desc := "抽 1 张牌" if fn == Flow.DRAW else "%s %+d" % ["战果" if fn == "edit_score" else "魔力", int(op.get("amount", 0))]
		var tgt := "全体" if str(op.get("target", "")) == "all_active" else "首位"
		var prefix := "[%s] " % str(ops[i]) if custom_flow else "%02d   " % (i + 1)
		action_list.add_item("%s%s · %s" % [prefix, desc, tgt])
	if action_index >= 0 and action_index < action_list.item_count:
		action_list.select(action_index)
