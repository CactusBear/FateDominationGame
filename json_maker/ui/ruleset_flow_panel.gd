extends HBoxContainer

const Flow = preload("res://scripts/system/global/match_phase_flow.gd")
const Canvas = preload("res://json_maker/ui/ruleset_flow_canvas.gd")

const QUERY_CHOICES := [
	["round", "当前轮次 (round)"],
	["active_players", "存活人数 (active_players)"],
]
const OP_CHOICES := [
	["edit_score", "修改战果 (edit_score)"],
	["edit_magic", "修改魔力 (edit_magic)"],
	[Flow.DRAW, "抽 1 张牌 (draw_card_from_pl_deck_to_hand)"],
]
const TARGET_CHOICES := [
	["all_active", "全体存活玩家 (all_active)"],
	["first_active", "顺位首位存活玩家 (first_active)"],
]

var host
var form
var canvas: Canvas
var entry_box: HBoxContainer
var node_list: ItemList
var fields: VBoxContainer
var selected_id := ""
var error_node_id := ""
var id_field: LineEdit


func setup(editor) -> void:
	host = editor
	form = editor.form
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 14)
	var left: VBoxContainer = form.panel(self)
	var bar1: HBoxContainer = form.row(left, 6)
	form.button(bar1, "InitFlow", "由阶段生成流程", _init_from_phases, true)
	form.button(bar1, "ClearFlow", "关闭自定义流程", _clear_flow)
	entry_box = form.row(bar1, 6)
	entry_box.size_flags_horizontal = SIZE_EXPAND_FILL
	var bar2: HBoxContainer = form.row(left, 6)
	for spec in [["AddStageNode", "＋阶段", "stage"], ["AddOpNode", "＋操作", "operation"],
			["AddCondNode", "＋条件", "condition"], ["AddLoopNode", "＋循环", "loop"],
			["AddChoiceNode", "＋等待选择", "choice"], ["AddEndNode", "＋结束", "end"]]:
		form.button(bar2, spec[0], spec[1], _add_node.bind(spec[2]))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	left.add_child(scroll)
	canvas = Canvas.new()
	canvas.name = "FlowCanvas"
	canvas.node_selected.connect(_select_node)
	scroll.add_child(canvas)
	var right_scroll := ScrollContainer.new()
	right_scroll.custom_minimum_size.x = 430
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(right_scroll)
	var right: VBoxContainer = form.panel(right_scroll)
	right.get_parent().size_flags_vertical = SIZE_EXPAND_FILL
	var rtools: HBoxContainer = form.row(right)
	form.title(rtools, "流程节点").size_flags_horizontal = SIZE_EXPAND_FILL
	form.button(rtools, "DeleteFlowNode", "删除节点", _delete_node)
	node_list = ItemList.new()
	node_list.name = "FlowNodeList"
	node_list.custom_minimum_size.y = 120
	node_list.size_flags_vertical = SIZE_EXPAND_FILL
	node_list.item_selected.connect(func(idx: int): _select_node(str(node_list.get_item_metadata(idx))))
	right.add_child(node_list)
	fields = form.column(right, 8)


func reset() -> void:
	selected_id = ""
	error_node_id = ""
	canvas.reset_layout()


static func can_edit(flow: Variant) -> bool:
	if not flow is Dictionary or not flow.get("entry") is String or not flow.get("nodes") is Dictionary:
		return false
	for id in flow.nodes:
		if not id is String or not flow.nodes[id] is Dictionary:
			return false
	return true


func load_data() -> void:
	var flow: Dictionary = _flow()
	var nodes: Dictionary = flow.get("nodes", {})
	if selected_id.is_empty() or not nodes.has(selected_id):
		selected_id = str(flow.get("entry", "")) if nodes.has(flow.get("entry", "")) else (str(nodes.keys()[0]) if not nodes.is_empty() else "")
	_refresh_all()


func locate(node_id: String) -> void:
	error_node_id = node_id
	var nodes: Dictionary = _flow().get("nodes", {})
	if not node_id.is_empty() and nodes.has(node_id):
		selected_id = node_id
	_refresh_all()


func has_pending_node_id() -> bool:
	return not selected_id.is_empty() and is_instance_valid(id_field) and id_field.text != selected_id


func _flow() -> Dictionary:
	return host.data.get("phase_flow", {}) if host.data.get("phase_flow") is Dictionary else {}


func _ensure_flow() -> Dictionary:
	if not host.data.has("phase_flow") or not host.data.phase_flow is Dictionary:
		host.data["phase_flow"] = {"entry": "", "nodes": {}}
	return host.data.phase_flow


func _init_from_phases() -> void:
	var phases: Array = host.data.get("phases", [])
	if phases.is_empty():
		host.show_message("请先在「阶段与操作」页至少添加一个阶段。", true)
		return
	var nodes := {}
	for i in phases.size():
		var id := "stage_" + str(phases[i].name)
		var next_id := "stage_" + str(phases[i + 1].name) if i + 1 < phases.size() else "end"
		nodes[id] = {"type": "stage", "phase": str(phases[i].name), "next": next_id}
	nodes["end"] = {"type": "end"}
	host.data["phase_flow"] = {"entry": "stage_" + str(phases[0].name), "nodes": nodes}
	selected_id = "stage_" + str(phases[0].name)
	error_node_id = ""
	canvas.reset_layout()
	host.mark_changed()
	_refresh_all()


func _clear_flow() -> void:
	if not host.data.has("phase_flow"):
		return
	host.data.erase("phase_flow")
	selected_id = ""
	error_node_id = ""
	canvas.reset_layout()
	host.mark_changed()
	_refresh_all()


func _next_node_id(prefix: String) -> String:
	var nodes: Dictionary = _flow().get("nodes", {})
	var i := 1
	while nodes.has(prefix + "_" + str(i)):
		i += 1
	return prefix + "_" + str(i)


func _add_node(kind: String) -> void:
	var flow := _ensure_flow()
	var nodes: Dictionary = flow.nodes
	var id := _next_node_id(kind)
	var first_end := "end" if nodes.has("end") else ""
	var node: Dictionary
	match kind:
		"stage":
			var ph := _unused_phase()
			node = {"type": "stage", "phase": ph, "next": first_end}
		"operation":
			node = {"type": "operation", "func_name": "edit_score", "target": "all_active", "amount": 1, "next": first_end}
		"condition":
			node = {"type": "condition", "query": "round", "minimum": 2, "if_true": first_end, "if_false": first_end}
		"loop":
			node = {"type": "loop", "count": 2, "body": first_end, "next": first_end}
		"choice":
			node = {"type": "choice", "prompt": "请选择分支", "options": [{"id": "opt_1", "label": "选项 1", "next": first_end}]}
		"end":
			id = "end" if not nodes.has("end") else id
			node = {"type": "end"}
	nodes[id] = node
	if str(flow.get("entry", "")).is_empty():
		flow.entry = id
	selected_id = id
	host.mark_changed()
	_refresh_all()


func _unused_phase() -> String:
	var used := {}
	for n in _flow().get("nodes", {}).values():
		if n is Dictionary and n.get("type") == "stage":
			used[str(n.get("phase", ""))] = true
	for p in host.data.get("phases", []):
		if not used.has(str(p.name)):
			return str(p.name)
	return str(host.data.phases[0].name) if not host.data.get("phases", []).is_empty() else ""


func _delete_node() -> void:
	var flow := _flow()
	var nodes: Dictionary = flow.get("nodes", {})
	if selected_id.is_empty() or not nodes.has(selected_id):
		return
	var target := selected_id
	nodes.erase(target)
	if flow.get("entry") == target:
		flow.entry = str(nodes.keys()[0]) if not nodes.is_empty() else ""
	_replace_target_refs(nodes, target, "")
	if error_node_id == target:
		error_node_id = ""
	selected_id = str(nodes.keys()[0]) if not nodes.is_empty() else ""
	host.mark_changed()
	_refresh_all()


func _rename_node(new_id: String) -> void:
	if new_id == selected_id:
		return
	var trimmed := new_id.strip_edges()
	var flow := _flow()
	var nodes: Dictionary = flow.get("nodes", {})
	if trimmed.is_empty() or nodes.has(trimmed):
		host.show_message("节点标识为空或重复，切换节点时将保留原标识。", true)
		return
	var node = nodes[selected_id]
	nodes.erase(selected_id)
	nodes[trimmed] = node
	if flow.get("entry") == selected_id:
		flow.entry = trimmed
	_replace_target_refs(nodes, selected_id, trimmed)
	if error_node_id == selected_id:
		error_node_id = trimmed
	selected_id = trimmed
	host.mark_changed()
	_refresh_all()


func _replace_target_refs(nodes: Dictionary, old_id: String, new_id: String) -> void:
	for n in nodes.values():
		if not n is Dictionary:
			continue
		for k in ["next", "if_true", "if_false", "body"]:
			if n.has(k) and str(n[k]) == old_id:
				n[k] = new_id
		if n.get("type") == "choice" and n.get("options") is Array:
			for opt in n.options:
				if opt is Dictionary and str(opt.get("next", "")) == old_id:
					opt.next = new_id


func _select_node(id: String) -> void:
	selected_id = id
	_refresh_all()


func _node_choices(include_empty := true) -> Array:
	var out: Array = [["", "(未连接 / 断线)"]] if include_empty else []
	var nodes: Dictionary = _flow().get("nodes", {})
	for id in nodes:
		var kind := str(nodes[id].get("type", "")) if nodes[id] is Dictionary else ""
		out.append([str(id), "%s [%s]" % [str(id), Canvas.TYPE_NAMES.get(kind, kind)]])
	return out


func _refresh_all() -> void:
	var flow := _flow()
	var nodes: Dictionary = flow.get("nodes", {})
	host.ui.widgets.clear(entry_box)
	if not nodes.is_empty():
		form.choice(entry_box, "FlowEntry", "入口节点", _node_choices(true), str(flow.get("entry", "")), func(v):
			flow.entry = v
			error_node_id = ""
			host.mark_changed()
			canvas.display(flow, selected_id, error_node_id))
	node_list.clear()
	var keys := nodes.keys()
	for i in keys.size():
		var id := str(keys[i])
		var kind := str(nodes[id].get("type", ""))
		var prefix := "▶ " if id == str(flow.get("entry", "")) else ""
		node_list.add_item("%s%s  (%s)" % [prefix, id, Canvas.TYPE_NAMES.get(kind, kind)])
		node_list.set_item_metadata(i, id)
		if id == selected_id:
			node_list.select(i)
	_build_inspector(nodes)
	canvas.display(flow, selected_id, error_node_id)


func _build_inspector(nodes: Dictionary) -> void:
	id_field = null
	host.ui.widgets.clear(fields)
	if selected_id.is_empty() or not nodes.has(selected_id):
		fields.add_child(host.ui.widgets.hint("点击画布或列表中的节点以编辑其参数与连线。"))
		return
	var node: Dictionary = nodes[selected_id]
	var targets := _node_choices(true)
	id_field = form.text(fields, "FlowNodeId", "节点标识", selected_id, _rename_node)
	match str(node.get("type", "")):
		"stage":
			var ph_choices: Array = []
			for p in host.data.get("phases", []):
				ph_choices.append([str(p.name), "%s (%s)" % [str(p.label), str(p.name)]])
			form.choice(fields, "StagePhase", "对应阶段", ph_choices, str(node.get("phase", "")), func(v): _set_field(node, "phase", v))
			form.choice(fields, "StageNext", "下一节点", targets, str(node.get("next", "")), func(v): _set_field(node, "next", v))
		"operation":
			form.choice(fields, "FlowOpFunc", "动作类型", OP_CHOICES, str(node.get("func_name", "edit_score")), func(v):
				node.func_name = v
				if v == Flow.DRAW:
					node.erase("amount")
				elif not node.has("amount"):
					node["amount"] = 1
				error_node_id = ""
				host.mark_changed()
				_refresh_all())
			form.choice(fields, "FlowOpTarget", "目标玩家", TARGET_CHOICES, str(node.get("target", "all_active")), func(v): _set_field(node, "target", v))
			if str(node.get("func_name", "")) != Flow.DRAW:
				form.number(fields, "FlowOpAmount", "变化量", int(node.get("amount", 1)), func(v): _set_field(node, "amount", v))
			form.choice(fields, "FlowOpNext", "下一节点", targets, str(node.get("next", "")), func(v): _set_field(node, "next", v))
		"condition":
			form.choice(fields, "CondQuery", "查询指标", QUERY_CHOICES, str(node.get("query", "round")), func(v): _set_field(node, "query", v))
			form.number(fields, "CondMin", "最小值 (>＝)", int(node.get("minimum", 1)), func(v): _set_field(node, "minimum", v), 0)
			form.choice(fields, "CondTrue", "满足去向", targets, str(node.get("if_true", "")), func(v): _set_field(node, "if_true", v))
			form.choice(fields, "CondFalse", "不满足去向", targets, str(node.get("if_false", "")), func(v): _set_field(node, "if_false", v))
		"loop":
			var cnt: SpinBox = form.number(fields, "LoopCount", "循环次数", int(node.get("count", 1)), func(v): _set_field(node, "count", v), 0)
			cnt.max_value = Flow.MAX_LOOP_ITERATIONS
			form.choice(fields, "LoopBody", "循环体入口", targets, str(node.get("body", "")), func(v): _set_field(node, "body", v))
			form.choice(fields, "LoopNext", "循环后出口", targets, str(node.get("next", "")), func(v): _set_field(node, "next", v))
		"choice":
			form.text(fields, "ChoicePrompt", "提示文案", str(node.get("prompt", "")), func(v): _set_field(node, "prompt", v))
			_build_choice_options(node, targets)
		"end":
			fields.add_child(host.ui.widgets.hint("轮内流程出口节点，无额外参数。"))


func _build_choice_options(node: Dictionary, targets: Array) -> void:
	form.title(fields, "选项列表", 15)
	var opts: Array = node.get("options", [])
	for i in opts.size():
		var opt: Dictionary = opts[i]
		var box: VBoxContainer = form.panel(fields)
		var r1: HBoxContainer = form.row(box, 6)
		form.text(r1, "OptId_%d" % i, "标识", str(opt.get("id", "")), func(v): opt.id = v; host.mark_changed())
		form.button(r1, "DelOpt_%d" % i, "删", func(): opts.remove_at(i); host.mark_changed(); _refresh_all()).disabled = opts.size() <= 1
		form.text(box, "OptLabel_%d" % i, "显示名", str(opt.get("label", "")), func(v): opt.label = v; host.mark_changed(); canvas.display(_flow(), selected_id, error_node_id))
		form.choice(box, "OptNext_%d" % i, "去向节点", targets, str(opt.get("next", "")), func(v): opt.next = v; error_node_id = ""; host.mark_changed(); canvas.display(_flow(), selected_id, error_node_id))
	form.button(fields, "AddChoiceOpt", "＋ 添加选项", func():
		var n := opts.size() + 1
		while opts.any(func(o): return str(o.get("id", "")) == "opt_" + str(n)):
			n += 1
		opts.append({"id": "opt_" + str(n), "label": "选项 %d" % n, "next": ""})
		host.mark_changed()
		_refresh_all())


func _set_field(node: Dictionary, key: String, val) -> void:
	node[key] = val
	error_node_id = ""
	host.mark_changed()
	canvas.display(_flow(), selected_id, error_node_id)
