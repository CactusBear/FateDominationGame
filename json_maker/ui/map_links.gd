extends HBoxContainer

const Preview = preload("res://scripts/match/route_preview.gd")
const Route = preload("res://scripts/system/move_route.gd")
const Defaults = preload("res://scripts/system/global/default_match_rules.gd")
const Form = preload("res://json_maker/ui/definition_form.gd")
const Canvas = preload("res://json_maker/ui/map_graph_canvas.gd")
var page
var form: Form
var canvas
var inspector: VBoxContainer
var hint: Label
var pairs: CheckBox
var listing: ItemList
var fields: VBoxContainer
var selected := -1
var origin := ""
var preview := false
var data: Dictionary
var names := {}
var start: OptionButton
var target: OptionButton
var limit: SpinBox
var summary: Label
var details: Label
var choices: VBoxContainer
var path: Array = []
var undo: Button
var reset_path: Button
var graph := {}
var available := {}
var best := {}

func setup(host) -> void:
	page = host
	form = host.form
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation",14)
	var left := form.panel(self)
	var tools := form.row(left)
	hint = host.ui.widgets.hint("")
	tools.add_child(hint)
	pairs = form.toggle(tools,"Bidirectional","同时添加反向边",false,func(_value): pass)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	left.add_child(scroll)
	canvas = Canvas.new()
	canvas.name = "GraphCanvas"
	canvas.size_flags_horizontal = SIZE_EXPAND_FILL
	canvas.size_flags_vertical = SIZE_EXPAND_FILL
	canvas.area_clicked.connect(_click)
	canvas.edge_clicked.connect(_pick_edge)
	scroll.add_child(canvas)
	var right := ScrollContainer.new()
	right.custom_minimum_size.x = 430
	right.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(right)
	inspector = form.panel(right)
	inspector.get_parent().size_flags_vertical = SIZE_EXPAND_FILL

func reset() -> void:
	canvas.reset_layout()
	selected = -1
	origin = ""
	pairs.button_pressed = false
	path.clear()
	data = {}

func can_edit(edges: Array) -> bool:
	for edge in edges:
		if not edge is Dictionary or not edge.get("id") is String or not edge.get("from") is String or not edge.get("to") is String: return false
		if not edge.get("step_forward",false) is bool or not edge.get("step_reverse",false) is bool: return false
		if edge.has("cost") and typeof(edge.cost) not in [TYPE_FLOAT, TYPE_INT]: return false
	return true

func display(show_preview: bool) -> void:
	data = page.data
	preview = show_preview
	origin = ""
	path.clear()
	names.clear()
	for area in data.areas: names[area.id] = area.name
	page.ui.widgets.clear(inspector)
	pairs.visible = not preview
	if preview: _preview_panel()
	else: _edit_panel()

func _edit_panel() -> void:
	var tools := form.row(inspector)
	form.title(tools,"有向连线").size_flags_horizontal = SIZE_EXPAND_FILL
	form.button(tools,"CancelLink","取消起点",_cancel)
	form.button(tools,"DeleteEdge","删除连线",_delete).disabled = data.edges.is_empty()
	listing = ItemList.new()
	listing.name = "EdgeList"
	listing.custom_minimum_size.y = 110
	listing.size_flags_vertical = SIZE_EXPAND_FILL
	listing.item_selected.connect(_pick_edge)
	inspector.add_child(listing)
	fields = form.column(inspector)
	_select(clampi(selected,0,data.edges.size()-1) if not data.edges.is_empty() else -1)

func _select(index: int) -> void:
	selected = index
	origin = ""
	page.ui.widgets.clear(fields)
	if index >= 0:
		var edge: Dictionary = data.edges[index]
		form.text(fields,"EdgeId","连线标识",edge.id,_update.bind("id"))
		_picker(fields,"EdgeFrom","出发战区",names.keys().find(edge.from),_endpoint.bind("from"))
		_picker(fields,"EdgeTo","到达战区",names.keys().find(edge.to),_endpoint.bind("to"))
		var price := form.number(fields,"EdgeCost","移动费用",_cost(edge),_update.bind("cost"),0)
		price.editable = edge.has("cost")
		form.toggle(fields,"OverrideCost","单独定价（关闭时沿用离开费用）",price.editable,_override)
		var flags := form.row(fields)
		form.toggle(flags,"Forward","按步前进首选",edge.get("step_forward",false),_update.bind("step_forward"))
		form.toggle(flags,"Reverse","按步后退首选",edge.get("step_reverse",false),_update.bind("step_reverse"))
		fields.add_child(page.ui.widgets.hint("同一起点只能指定一条前进首选边，同一终点只能指定一条后退首选边。"))
	else:
		fields.add_child(page.ui.widgets.hint("点击图中的两个战区建立连线。反向边可独立调整费用。"))
	_refresh()

func _cost(edge: Dictionary) -> int:
	for area in data.areas:
		if area.id == edge.from: return Canvas.edge_cost(edge,area)
	return Canvas.edge_cost(edge,{})

func _refresh() -> void:
	hint.text = "点选起点，再点终点  ·  点击边可编辑" if origin.is_empty() else "已选 %s，请点击终点" % names[origin]
	listing.clear()
	for i in data.edges.size():
		var edge: Dictionary = data.edges[i]
		listing.add_item("%02d   %s → %s    ·    %d 魔力" % [i+1,names.get(edge.from,"? " + edge.from),names.get(edge.to,"? " + edge.to),_cost(edge)])
		listing.set_item_tooltip(i,edge.id)
	if selected >= 0:
		listing.select(selected)
		listing.ensure_current_is_visible()
	canvas.display(data,selected,origin,[])

func _click(id: String) -> void:
	if preview:
		if path.is_empty():
			start.select(names.keys().find(id))
			_rebuild()
		return
	if origin.is_empty():
		origin = id
		_refresh()
		return
	selected = data.edges.size()
	_append(origin,id)
	if pairs.button_pressed and origin != id: _append(id,origin)
	page._changed()
	display(false)

func _append(a: String,b: String) -> void:
	data.edges.append({"id":page._next_id("edge_",data.edges),"from":a,"to":b})

func _cancel() -> void:
	origin = ""
	_refresh()

func _delete() -> void:
	if selected < 0: return
	data.edges.remove_at(selected)
	page._changed()
	display(false)

func _pick_edge(index: int) -> void:
	if index < 0 or index >= data.edges.size(): return
	if not preview:
		_select(index)
		return
	_step(data.edges[index].id)

func _update(value, key: String) -> void:
	data.edges[selected][key] = value
	page._changed()
	_refresh()

func _endpoint(index: int, key: String) -> void:
	_update(data.areas[index].id,key)
	_select(selected)

func _override(enabled: bool) -> void:
	var edge: Dictionary = data.edges[selected]
	if enabled: edge.cost = _cost(edge)
	else: edge.erase("cost")
	page._changed()
	_select(selected)

func locate(field_path: String) -> void:
	var index := field_path.get_slice("[",1).get_slice("]",0).to_int()
	if index < 0 or index >= data.edges.size(): return
	_select(index)
	var ids := {"id":"EdgeId","from":"EdgeFrom","to":"EdgeTo","step_forward":"Forward","step_reverse":"Reverse","cost":"EdgeCost"}
	var control = fields.find_child(ids.get(field_path.get_slice(".",2),"EdgeId"),true,false)
	if control != null: control.grab_focus()

func _picker(parent: Control, key: String, label: String, index: int, action: Callable) -> OptionButton:
	var picker := OptionButton.new()
	picker.fit_to_longest_item = false
	for id in names: picker.add_item("%s   ·   %s" % [names[id],id])
	picker.select(index)
	picker.item_selected.connect(action)
	form.field(parent,key,label,picker)
	return picker

func _preview_panel() -> void:
	hint.text = "地图基础费用  ·  不计角色折扣、占位与临时封锁"
	form.title(inspector,"路线预览")
	start = _picker(inspector,"RouteStart","出发战区",0,_rebuild)
	target = _picker(inspector,"RouteTarget","目标战区",data.areas.size()-1,_rebuild)
	limit = form.number(inspector,"PreviewLimit","步数上限",0,_rebuild,0)
	limit.allow_greater = false
	limit.max_value = Defaults.MAX_CONFIGURED_ROUTE_STEPS
	inspector.add_child(page.ui.widgets.hint("0 禁止重复经过战区。设置正数可在上限内绕圈，仅影响本次预览。"))
	summary = form.title(inspector,"",17)
	summary.name = "RouteSummary"
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details = page.ui.widgets.hint("")
	inspector.add_child(details)
	var actions := form.row(inspector)
	undo = form.button(actions,"UndoStep","撤销一步",_undo)
	reset_path = form.button(actions,"ResetRoute","重新试走",_rebuild)
	form.title(inspector,"可选下一段",16)
	choices = form.column(inspector,6)
	choices.name = "RouteChoices"
	_rebuild()

func _rebuild(_index := 0) -> void:
	path.clear()
	graph = {"start":data.areas[start.selected].id,"budget":Route.MAX_EXACT,"discount":0,"route_max_steps":int(limit.value),"nodes":{}}
	for area in data.areas: graph.nodes[area.id] = {"edges":[]}
	for edge in data.edges:
		graph.nodes[edge.from].edges.append({"id":edge.id,"to":edge.to,"cost":_cost(edge)})
	var goal: String = data.areas[target.selected].id
	best = {}
	if graph.start != goal:
		best = Preview.distances(graph,graph.start,{},false).get(goal,{})
	elif graph.route_max_steps > 0:
		# 只给预览增加独立出发点，排除原地零步解。合法战区 ID 均非空。
		graph.nodes[""] = graph.nodes[graph.start]
		best = Preview.distances(graph,"",{},false).get(goal,{})
		graph.nodes.erase("")
	_show_path()

func _undo() -> void:
	path.pop_back()
	_show_path()

func _step(id: String) -> void:
	if not available.has(id): return
	path.append(available[id])
	_show_path()

func _show_path() -> void:
	available.clear()
	page.ui.widgets.clear(choices)
	var goal: Dictionary = data.areas[target.selected]
	var ids := [graph.start]
	var cost := 0
	for edge in path:
		cost += edge.cost
		ids.append(edge.to)
	undo.disabled = path.is_empty()
	reset_path.disabled = path.is_empty()
	var highlight: Array = best.get("edges",[]) if path.is_empty() else path.map(func(edge): return edge.id)
	canvas.display(data,-1,graph.start,highlight)
	if best.is_empty():
		summary.text = "当前步数内不可达"
		details.text = "回到起点需要设置正数步数上限。" if graph.start == goal.id and graph.route_max_steps == 0 else "检查连线方向与步数上限。"
		return
	summary.text = "已走 %d 步 · %d 魔力    最低 %d 魔力" % [path.size(),cost,best.cost]
	var display_ids := ids.duplicate()
	if path.is_empty():
		for id in highlight:
			for edge in graph.nodes[display_ids.back()].edges:
				if edge.id == id:
					display_ids.append(edge.to)
					break
	details.text = ("推荐  " if path.is_empty() else "已选  ") + " → ".join(display_ids.map(func(id): return names[id]))
	if not goal.can_move_to or not goal.locations.any(func(slot): return slot.will_move_to and slot.capacity != 0):
		details.text += "\n该区没有常规移动落点，仅展示连线费用。"
	if ids.back() == goal.id and not path.is_empty(): details.text += "\n已抵达目标。"
	for item in Preview.choices(graph,path,goal.id):
		var edge: Dictionary = item.edge
		var label := "%s   +%d   ·   全程最低 %d" % [names[edge.to],edge.cost,item.minimum]
		available[edge.id] = edge
		var button := form.button(choices,"Step%d" % choices.get_child_count(),label,_step.bind(edge.id))
		button.tooltip_text = edge.id
		button.clip_text = true
