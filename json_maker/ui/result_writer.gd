extends RefCounted

var _maker

## 按执行时共用的结果表分组。只遍历积木模型，不进入字面量中的卡牌和效果。
func scope_nodes(ui, target) -> Array:
	_maker = ui.maker
	var scopes:Array = []
	for view in ui.effects_view:
		var main:Array = []
		scopes.append(main)
		_walk(view.lists.get("funcs", []), main, scopes)
		_independent(view.lists.get("power_query", []), scopes)
		for option in view.options:
			_walk(option.nodes, main, scopes)
			for req in option.reqs:
				_independent(req, scopes)
		for field in ui.field_stacks:
			if not is_same(field.get("effect"), view.effect): continue
			if view.options.any(func(o): return is_same(o.option.get("select_players"), field.holder)):
				_walk(field.nodes, main, scopes)
			else:
				_independent(field.nodes, scopes)
	for scope in scopes:
		if scope.any(func(n): return is_same(n, target) or is_same(n.get("params"), target)):
			return scope
	return []


func _independent(body:Array, scopes:Array) -> void:
	if body.is_empty(): return
	var local:Array = []
	scopes.append(local)
	_walk(body, local, scopes)


func _walk(value, scope:Array, scopes:Array) -> void:
	if value is Array:
		for element in value: _walk(element, scope, scopes)
		return
	if not value is Dictionary: return
	match value.get("t", ""):
		"op":
			_walk(value.cond, scope, scopes)
			var inner := scope
			if _maker.block_spec(value.func).get("independent_results", false):
				inner = []
				scopes.append(inner)
			for slot in value.params:
				_walk(slot, inner if slot.s in ["script", "options"] else scope, scopes)
			scope.append(value)
		"if":
			_walk(value.cond, scope, scopes)
			_walk(value.body, scope, scopes)
	match value.get("s", ""):
		"block", "desc": _walk(value.b, scope, scopes)
		"script": _walk(value.body, scope, scopes)
		"dict": _walk(value.entries.values(), scope, scopes)
		"list": _walk(value.items, scope, scopes)
		"options":
			for item in value.items:
				_walk(item.body, scope, scopes)
				for req in item.get("reqs", []): _independent(req, scopes)


func show_dialog(ui, node:Dictionary) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = "写入指定结果"
	dlg.ok_button_text = "设置写入目标"
	var col := VBoxContainer.new()
	col.custom_minimum_size.x = 420
	dlg.add_child(col)
	var picker := OptionButton.new()
	picker.name = "ResultTargets"
	picker.add_item("选择同一作用域的结果，或输入已有编号")
	var choices := {}
	var scope := scope_nodes(ui, node)
	var alloc := {"reads": JsonCodec.read_vars(scope)}
	for other in scope:
		if is_same(node, other): continue
		var index := JsonCodec.written_var(other, alloc)
		if index >= 0: choices[index] = ui.slot_menus.say_text(other.func)
	var indices := choices.keys()
	indices.sort()
	for index in indices:
		picker.add_item("结果 %d · %s" % [index, choices[index]])
		picker.set_item_metadata(picker.item_count - 1, index)
	col.add_child(picker)
	var edit := LineEdit.new()
	edit.name = "ResultIndex"
	edit.placeholder_text = "输入已有结果编号，例如 2"
	if node.var >= 0: edit.text = str(node.var)
	col.add_child(edit)
	var hint := Label.new()
	col.add_child(hint)
	var update := func(text:String):
		var valid := text.is_valid_int() and choices.has(text.to_int()) and str(text.to_int()) == text
		dlg.get_ok_button().disabled = not valid
		hint.text = "本步执行后将覆盖结果 %s，其他步骤的引用保持不变。" % text if valid else "请选择已有结果。新编号请使用自动分配。"
	edit.text_changed.connect(func(text):
		picker.select(0)
		update.call(text))
	picker.item_selected.connect(func(i):
		if i > 0:
			edit.text = str(picker.get_item_metadata(i))
			update.call(edit.text))
	update.call(edit.text)
	dlg.confirmed.connect(func():
		if not dlg.get_ok_button().disabled:
			node.var = edit.text.to_int()
			node.erase("tag_var")
			ui._refresh_scripts()
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	ui.add_child(dlg)
	dlg.popup_centered()
	edit.grab_focus()
