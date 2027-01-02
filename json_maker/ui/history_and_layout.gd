class_name JsonMakerHistoryAndLayout
extends RefCounted

## 分隔条布局记忆与整卡撤回/重做历史。

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func bind_splits() -> void:
	for split in ui.splits:
		split.dragged.connect(remember_ratio.bind(split).unbind(1))
		split.resized.connect(on_split_resized.bind(split))


func on_split_resized(split:SplitContainer) -> void:
	var total := _split_length(split)
	var previous_total = float(split.get_meta("layout_length", -1.0))
	var ratio = float(split.get_meta("ratio", 0.5))
	if total > 8 and is_equal_approx(previous_total, total):
		var expected := int(ratio * (total - 8.0))
		if abs(split.split_offset - expected) > 1:
			remember_ratio(split)
			split.set_meta("layout_length", total)
			return
	apply_ratio(split)
	split.set_meta("layout_length", total)


func apply_ratio(split:SplitContainer) -> void:
	var total := _split_length(split)
	var first := _first_child(split)
	if total <= 0 or first == null:
		return
	if split is HSplitContainer:
		first.size_flags_horizontal = Control.SIZE_FILL
	else:
		first.size_flags_vertical = Control.SIZE_FILL
	var offset = int(float(split.get_meta("ratio", 0.5)) * (total - 8))
	if split.split_offset != offset:
		split.split_offset = offset


func remember_ratio(split:SplitContainer) -> void:
	var total := _split_length(split)
	if total > 8:
		split.set_meta("ratio", clampf(_first_length(split) / (total - 8), 0.02, 0.98))
	save_layout()


func load_layout() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(ui.LAYOUT_PATH) == OK:
		for split in ui.splits:
			if cfg.has_section_key("ratio", split.name):
				var saved_ratio := float(cfg.get_value("ratio", split.name))
				if split.name == "SplitOuter" and is_equal_approx(saved_ratio, 0.2):
					continue
				if split.name == "SplitPalette" and is_equal_approx(saved_ratio, 0.19):
					continue
				split.set_meta("ratio", saved_ratio)
	ui.call_deferred("_apply_all_ratios")


func save_layout() -> void:
	var cfg := ConfigFile.new()
	for split in ui.splits:
		cfg.set_value("ratio", split.name, float(split.get_meta("ratio", 0.5)))
	cfg.save(ui.LAYOUT_PATH)


func _split_length(split:SplitContainer) -> float:
	return split.size.x if split is HSplitContainer else split.size.y


func _first_length(split:SplitContainer) -> float:
	for child in split.get_children():
		if child is Control and child.visible:
			return child.size.x if split is HSplitContainer else child.size.y
	return 0.0


func _first_child(split:SplitContainer) -> Control:
	for child in split.get_children():
		if child is Control:
			return child
	return null


# =============== 修改记录 ===============

func reset_history(lbl:String, saved:bool) -> void:
	ui.history.clear()
	ui.history_index = -1
	push_history(lbl, "", saved)


func push_history(lbl:String, where:String, saved:bool) -> void:
	ui.history.resize(ui.history_index + 1)
	ui.history.append({"data": ui.data.duplicate(true) if ui.data is Dictionary else null, "label": lbl, "where": where, "time": Time.get_ticks_msec(), "clock": Time.get_time_string_from_system(), "saved": saved})
	if ui.history.size() > ui.HISTORY_LIMIT:
		ui.history.remove_at(0)
	ui.history_index = ui.history.size() - 1
	paint_history()


func record_history() -> void:
	if ui.history_restoring or ui.history.is_empty() or ui.data == null:
		return
	var current:Dictionary = ui.history[ui.history_index]
	if JsonCodec.same(current.data, ui.data):
		return
	var where = _first_diff(current.data, ui.data, [])
	var lbl := _where_shown(where)
	var now := Time.get_ticks_msec()
	var key := "/".join(PackedStringArray(where.map(func(p): return str(p))))
	if ui.history_index > 0 and ui.history_index == ui.history.size() - 1 and not current.saved and current.where == key and now - int(current.time) < ui.HISTORY_MERGE_MSEC:
		current.data = ui.data.duplicate(true)
		current.time = now
		current.clock = Time.get_time_string_from_system()
		paint_history()
		return
	push_history(lbl, key, false)


func restore_history(index:int) -> void:
	if index < 0 or index >= ui.history.size():
		return
	if index == ui.history_index:
		paint_history()
		return
	ui.history_restoring = true
	ui.history_index = index
	var snapshot = ui.history[index].data
	ui.data = snapshot.duplicate(true) if snapshot is Dictionary else null
	ui.subpage.ensure_valid_after_restore()
	ui._load_effects()
	ui._refresh_all()
	ui.history_restoring = false
	ui.dirty = not bool(ui.history[index].saved)
	paint_history()
	ui._set_status("回到：" + str(ui.history[index].label))


func mark_saved() -> void:
	if ui.history.is_empty():
		return
	for node in ui.history:
		node.saved = false
	ui.history[ui.history_index].saved = true
	paint_history()


func paint_history() -> void:
	if ui.history_view == null:
		return
	ui.history_view.clear()
	for i in ui.history.size():
		var node:Dictionary = ui.history[i]
		var text := str(i) + ". " + str(node.clock) + "  " + str(node.label) + ("  ✓ 已保存" if node.saved else "")
		ui.history_view.add_item(text)
		ui.history_view.set_item_tooltip(i, str(node.label) + ("\n" + str(node.where) if str(node.where) != "" else ""))
		if i > ui.history_index:
			ui.history_view.set_item_custom_fg_color(i, ui.C_DIM2)
	if ui.history_index >= 0:
		ui.history_view.select(ui.history_index)
		ui.history_view.ensure_current_is_visible()
	ui.undo_button.disabled = ui.history_index <= 0
	ui.redo_button.disabled = ui.history_index >= ui.history.size() - 1


func _first_diff(a, b, where:Array) -> Array:
	if a is Dictionary and b is Dictionary:
		for key in b:
			if not a.has(key):
				return where + [key]
			var inner := _first_diff(a[key], b[key], where + [key])
			if not inner.is_empty():
				return inner
		for key in a:
			if not b.has(key):
				return where + [key]
		return []
	if a is Array and b is Array:
		for i in mini(a.size(), b.size()):
			var inner := _first_diff(a[i], b[i], where + [i])
			if not inner.is_empty():
				return inner
		return [] if a.size() == b.size() else where
	return [] if JsonCodec.same(a, b) else where


func _where_shown(where:Array) -> String:
	if where.is_empty():
		return "修改"
	if ui._key_names.is_empty():
		_collect_key_names(ui.maker.types)
	var owners:Array = []
	var node = ui.data
	var last_key := ""
	for part in where:
		if node is Dictionary and node.has(part):
			node = node[part]
			last_key = str(part)
		elif node is Array and part is int and part < node.size():
			node = node[part]
		else:
			break
		if node is Dictionary:
			var nm = ui._owner_name(node, "")
			if nm != "" and (owners.is_empty() or owners[-1] != nm):
				owners.append(nm)
	var field = str(ui._key_names.get(last_key, last_key))
	return ("【" + " / ".join(PackedStringArray(owners)) + "】" if not owners.is_empty() else "") + "改了 " + field


func _collect_key_names(node) -> void:
	if node is Dictionary:
		if node.has("key") and node.has("shown") and not ui._key_names.has(str(node.key)):
			ui._key_names[str(node.key)] = str(node.shown)
		for key in node:
			_collect_key_names(node[key])
	elif node is Array:
		for item in node:
			_collect_key_names(item)
