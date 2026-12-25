extends PanelContainer

const Form = preload("res://json_maker/ui/definition_form.gd")
const ModeDef = preload("res://scripts/system/match_mode_definition.gd")
const MapDef = preload("res://scripts/system/map_definition.gd")
const Selection = preload("res://scripts/selection/selection_catalog.gd")

var ui
var form: Form
var data: Dictionary
var dirty := false
var path := ""
var style := {}
var data_root := ""
var documents: Dictionary = {}
var heading: Label
var status: Label
var mode_info: HBoxContainer
var root_label: Label
var deps_col: VBoxContainer
var roles_col: VBoxContainer
var diag_col: VBoxContainer
var dialog: FileDialog
var root_dialog: FileDialog
var zip_dialog: FileDialog


static func attach(host) -> void:
	var page = new()
	page.name = "ModeEditor"
	page.ui = host
	page.form = Form.new(host.widgets)
	host.add_child(page)
	page.hide()
	var bar = host.kind_button.get_parent()
	var entry = page.form.button(bar, "ModeEditorButton", "模式编辑", page.enter, true)
	bar.move_child(entry, 3)


func enter() -> void:
	ui.get_node("VBoxContainer").hide()
	for sibling in ["MapEditor", "RulesetEditor"]:
		var node = ui.get_node_or_null(sibling)
		if node != null:
			node.hide()
	show()
	refresh_catalog()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_theme_stylebox_override("panel", ui.widgets.flat(ui.C_BG, 0, 20))
	data_root = LoadHelper.get_data_dir()
	var stack := form.column(self, 14)
	var bar := form.row(stack)
	form.button(bar, "BackToCards", "‹  卡牌编辑", func(): hide(); ui.get_node("VBoxContainer").show())
	heading = form.title(bar, "模式编辑", 22)
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	form.button(bar, "NewMode", "新建", func(): _replace(_blank))
	form.button(bar, "OpenMode", "打开…", func(): _replace(_browse.bind(false)))
	form.button(bar, "ValidateMode", "检查模式", validate_mode)
	form.button(bar, "SaveModeAs", "另存为…", _browse.bind(true))
	form.button(bar, "SaveMode", "保存模式", save, true)
	form.button(bar, "ExportModePack", "导出内容包…", _browse_zip)
	var root_bar := form.row(stack, 10)
	root_label = ui.widgets.hint("")
	root_label.name = "DataRootLabel"
	root_label.size_flags_horizontal = SIZE_EXPAND_FILL
	root_bar.add_child(root_label)
	form.button(root_bar, "PickDataRoot", "切换内容目录…", func():
		root_dialog.current_dir = ProjectSettings.globalize_path(data_root)
		root_dialog.popup_centered_ratio(0.72))
	form.button(root_bar, "RefreshCatalog", "刷新依赖", refresh_catalog)
	mode_info = form.row(stack, 24)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	stack.add_child(scroll)
	var body := form.row(scroll, 14)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(985, 480)
	deps_col = form.panel(body)
	roles_col = form.panel(body)
	diag_col = form.panel(body)
	status = ui.widgets.hint("")
	status.name = "ModeStatus"
	stack.add_child(status)
	dialog = FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; 对局模式 JSON"])
	dialog.file_selected.connect(func(file):
		if dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
			save_to(file)
		else:
			open_path(file))
	add_child(dialog)
	root_dialog = FileDialog.new()
	root_dialog.access = FileDialog.ACCESS_FILESYSTEM
	root_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	root_dialog.dir_selected.connect(set_data_root)
	add_child(root_dialog)
	zip_dialog = FileDialog.new()
	zip_dialog.access = FileDialog.ACCESS_FILESYSTEM
	zip_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	zip_dialog.filters = PackedStringArray(["*.zip ; 内容包 ZIP"])
	zip_dialog.file_selected.connect(export_pack_zip)
	add_child(zip_dialog)
	_blank()


func set_data_root(dir: String) -> void:
	data_root = dir
	refresh_catalog()


func refresh_catalog() -> void:
	root_label.text = "内容目录: " + data_root
	documents = {}
	var snap := MatchSaveContent.collect(data_root)
	if snap.ok:
		for file in snap.jsons:
			documents[file] = JSON.parse_string(snap.jsons[file].get_string_from_utf8())
	_rebuild_panels()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or dialog.visible or root_dialog.visible or zip_dialog.visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and event.keycode == KEY_S:
		get_viewport().set_input_as_handled()
		save()


func _replace(action: Callable) -> void:
	_commit_numbers()
	if dirty:
		ui.widgets.confirm("放弃模式修改？", "当前对局模式还没有保存。", "放弃修改", action)
	else:
		action.call()


func _blank() -> void:
	_load(ui.maker.blank("game_mode"), "", {})
	status.text = "填写模式标识和名称，选择地图、规则、选人与卡池，绑定战区角色。"


func _load(value: Dictionary, file: String, format: Dictionary) -> void:
	data = value
	path = file
	style = format
	dirty = false
	ui.widgets.clear(mode_info)
	form.text(mode_info, "ModeId", "模式标识", str(data.get("id", "")), func(v): data.id = v; _changed(), "例如 harbor_short")
	form.text(mode_info, "ModeName", "模式名称", str(data.get("name", "")), func(v): data.name = v; _changed(), "大厅显示的模式名")
	for child in mode_info.get_children():
		child.size_flags_horizontal = SIZE_EXPAND_FILL
	refresh_catalog()
	_update_heading()


func _browse(saving: bool) -> void:
	if saving and not validate_mode():
		return
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE if saving else FileDialog.FILE_MODE_OPEN_FILE
	dialog.title = "另存对局模式" if saving else "打开对局模式"
	var directory := data_root.path_join("game_modes") if path.is_empty() else path.get_base_dir()
	dialog.current_dir = ProjectSettings.globalize_path(directory)
	dialog.current_file = str(data.get("id", "")) + ".json" if saving else ""
	dialog.popup_centered_ratio(0.76)


func open_path(file: String) -> void:
	var result: Dictionary = ui.maker.load_file(file)
	if not result.ok:
		_message(result.error, true)
		return
	var shape_issues: Array = ui.maker.validate(result.data, "game_mode", file)
	if not shape_issues.is_empty():
		_message(str(shape_issues[0]), true)
		return
	var parent_dir := file.get_base_dir()
	if parent_dir.get_file() == "game_modes":
		data_root = parent_dir.get_base_dir()
	_load(result.data, file, result.style)
	var resolved := _resolve_current()
	if not resolved.ok:
		_message("已载入但存在依赖或容量问题：" + str(resolved.error), true)
	else:
		_message("已打开  " + file)


func _resolve_current() -> Dictionary:
	var mid := str(data.get("id", ""))
	if not mid.is_valid_identifier():
		return {"ok": false, "error": "模式标识无效，需为合法标识符"}
	var merged := documents.duplicate(false)
	merged["game_modes/%s.json" % mid] = data.duplicate(true)
	return ModeDef.resolve(merged, mid)


func validate_mode() -> bool:
	_commit_numbers()
	refresh_catalog()
	var resolved := _resolve_current()
	if not resolved.ok:
		_message(str(resolved.error), true)
		return false
	_message("检查通过 · 地图 %s / 规则 %s / 人数 %d–%d" % [data.map, data.ruleset, int(data.players.min), int(data.players.max)])
	return true


func save() -> void:
	if path.is_empty() or path.get_file() != str(data.get("id", "")) + ".json":
		_browse(true)
	else:
		save_to(path)


func save_to(file: String) -> void:
	if not validate_mode():
		return
	if file.get_file() != str(data.get("id", "")) + ".json":
		_message("请将文件命名为 %s.json，方便大厅与专服按标识引用。" % str(data.get("id", "")), true)
		return
	var result: Dictionary = ui.maker.save_file(file, data, "game_mode", style)
	if not result.ok:
		_message(result.error, true)
		return
	path = file
	dirty = false
	_update_heading()
	_message("已保存  " + path)


func _browse_zip() -> void:
	if not validate_mode():
		return
	zip_dialog.title = "导出模式内容包"
	zip_dialog.current_dir = ProjectSettings.globalize_path(data_root)
	zip_dialog.current_file = str(data.get("id", "mode")) + "_pack.zip"
	zip_dialog.popup_centered_ratio(0.76)


func export_pack_zip(zip_path: String) -> Dictionary:
	if not validate_mode():
		return {"ok": false, "error": status.text}
	var mode_file := data_root.path_join("game_modes").path_join(str(data.id) + ".json")
	if dirty or not FileAccess.file_exists(mode_file):
		save_to(mode_file)
		if dirty:
			return {"ok": false, "error": status.text}
	var rels: Array = [
		"maps/%s.json" % str(data.map),
		"rulesets/%s.json" % str(data.ruleset),
		"game_modes/%s.json" % str(data.id),
		"selection_modes.json",
	]
	if str(data.card_pool) != "all":
		rels.append("card_pools/%s.json" % str(data.card_pool))
	var files: Array = []
	for rel in rels:
		var full := data_root.path_join(rel)
		if not FileAccess.file_exists(full):
			_message("导出失败，缺少文件：" + rel, true)
			return {"ok": false, "error": "缺少文件：" + rel}
		files.append(full)
	var packed: Dictionary = ui.maker.zip_files(files, zip_path, data_root)
	if not packed.ok:
		_message(str(packed.get("error", "导出失败")), true)
		return packed
	_message("已导出内容包（%d 项）  %s" % [int(packed.count), zip_path])
	return packed


func _changed() -> void:
	dirty = true
	status.text = "修改尚未保存   ·   Ctrl+S 保存模式"
	status.add_theme_color_override("font_color", ui.C_DIM)
	_update_heading()
	_rebuild_roles_and_diag()


func _message(text: String, failed := false) -> void:
	status.text = text
	status.add_theme_color_override("font_color", ui.C_WARN if failed else ui.C_OK)


func _update_heading() -> void:
	heading.text = "模式编辑   ·   %s%s" % [str(data.get("name", "")) if not str(data.get("name", "")).is_empty() else "未命名模式", "  *" if dirty else ""]


func _commit_numbers() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit and is_ancestor_of(focus) and focus.get_parent() is SpinBox:
		focus.get_parent().apply()


func _collect_choices(prefix: String, current: String, extra: Array = []) -> Array:
	var out: Array = extra.duplicate(true)
	var seen := {}
	for pair in out:
		seen[str(pair[0])] = true
	var keys := documents.keys()
	keys.sort()
	for file in keys:
		if not str(file).begins_with(prefix) or not str(file).ends_with(".json"):
			continue
		var id := str(file).get_file().get_basename()
		var doc = documents[file]
		var label := "%s (%s)" % [str(doc.get("name", id)), id] if doc is Dictionary else id
		out.append([id, label])
		seen[id] = true
	if not current.is_empty() and not seen.has(current):
		out.insert(0, [current, "⚠ 缺失: " + current])
	elif current.is_empty():
		out.insert(0, ["", "(请选择)"])
	return out


func _selection_choices(current: String) -> Array:
	var out: Array = []
	var seen := {}
	var sel_doc = documents.get("selection_modes.json")
	if sel_doc is Dictionary and sel_doc.get("modes") is Array:
		for m in sel_doc.modes:
			if m is Dictionary and m.get("id") is String:
				out.append([m.id, "%s (%s)" % [str(m.get("name", m.id)), m.id]])
				seen[m.id] = true
	if not current.is_empty() and not seen.has(current):
		out.insert(0, [current, "⚠ 缺失: " + current])
	elif current.is_empty():
		out.insert(0, ["", "(请选择)"])
	return out


func _rebuild_panels() -> void:
	ui.widgets.clear(deps_col)
	form.title(deps_col, "内容依赖与人数")
	form.choice(deps_col, "ModeMap", "地图", _collect_choices("maps/", str(data.get("map", ""))), str(data.get("map", "")), func(v): data.map = v; _changed())
	form.choice(deps_col, "ModeRuleset", "规则集", _collect_choices("rulesets/", str(data.get("ruleset", ""))), str(data.get("ruleset", "")), func(v): data.ruleset = v; _changed())
	form.choice(deps_col, "ModeSelection", "选人方式", _selection_choices(str(data.get("selection", ""))), str(data.get("selection", "")), func(v): data.selection = v; _changed())
	form.choice(deps_col, "ModeCardPool", "卡池", _collect_choices("card_pools/", str(data.get("card_pool", "all")), [["all", "全量卡池 (all)"]]), str(data.get("card_pool", "all")), func(v): data.card_pool = v; _changed())
	var players: Dictionary = data.players
	form.number(deps_col, "PlayersMin", "最少人数", int(players.get("min", 1)), func(v): players.min = v; _changed(), 1)
	form.number(deps_col, "PlayersMax", "最多人数", int(players.get("max", 4)), func(v): players.max = v; _changed(), 1)
	_rebuild_roles_and_diag()


func _rebuild_roles_and_diag() -> void:
	ui.widgets.clear(roles_col)
	form.title(roles_col, "战区角色绑定 (area_roles)")
	var map_doc = documents.get("maps/%s.json" % str(data.get("map", "")))
	var area_choices: Array = [["", "(请选择战区)"]]
	var area_ids := {}
	if map_doc is Dictionary and map_doc.get("areas") is Array:
		for a in map_doc.areas:
			if a is Dictionary and a.get("id") is String:
				area_choices.append([a.id, "%s (%s)" % [str(a.get("name", a.id)), a.id]])
				area_ids[a.id] = true
	var roles: Dictionary = data.area_roles
	for role_key in roles.keys():
		var rk := str(role_key)
		var cur_area := str(roles[rk])
		var items := area_choices.duplicate(true)
		if not cur_area.is_empty() and not area_ids.has(cur_area):
			items.insert(0, [cur_area, "⚠ 缺失战区: " + cur_area])
		var box := form.row(roles_col, 6)
		var key_edit := LineEdit.new()
		key_edit.name = "RoleKey_" + rk
		key_edit.text = rk
		key_edit.custom_minimum_size.x = 100
		key_edit.text_submitted.connect(func(nk: String):
			nk = nk.strip_edges()
			if nk.is_empty() or nk == rk or roles.has(nk): return
			var val = roles[rk]; roles.erase(rk); roles[nk] = val; _changed())
		box.add_child(key_edit)
		var area_opt := OptionButton.new()
		area_opt.name = "RoleArea_" + rk
		area_opt.size_flags_horizontal = SIZE_EXPAND_FILL
		var picked := 0
		for i in items.size():
			area_opt.add_item(str(items[i][1]))
			area_opt.set_item_metadata(i, str(items[i][0]))
			if str(items[i][0]) == cur_area: picked = i
		area_opt.select(picked)
		area_opt.item_selected.connect(func(idx: int): roles[rk] = str(area_opt.get_item_metadata(idx)); _changed())
		box.add_child(area_opt)
		form.button(box, "DelRole_" + rk, "删", func(): roles.erase(rk); _changed())
	var add_row := form.row(roles_col, 6)
	var first_area := str(area_choices[1][0]) if area_choices.size() > 1 else ""
	form.button(add_row, "AddTiebreakRole", "＋ 绑定决胜战区 (tiebreak)", func():
		roles["tiebreak"] = first_area; _changed()).disabled = roles.has("tiebreak")
	form.button(add_row, "AddCustomRole", "＋ 自定义角色", func():
		var i := 1
		while roles.has("role_" + str(i)): i += 1
		roles["role_" + str(i)] = first_area; _changed())
	_rebuild_diagnostics(map_doc)


func _rebuild_diagnostics(map_doc) -> void:
	ui.widgets.clear(diag_col)
	form.title(diag_col, "依赖与容量核验")
	var pmax := int(data.players.get("max", 0))
	_diag_line("地图", "maps/%s.json" % str(data.get("map", "")), documents.has("maps/%s.json" % str(data.get("map", ""))))
	_diag_line("规则集", "rulesets/%s.json" % str(data.get("ruleset", "")), documents.has("rulesets/%s.json" % str(data.get("ruleset", ""))))
	var sel_ok := false
	var sel_doc = documents.get("selection_modes.json")
	if sel_doc is Dictionary and sel_doc.get("modes") is Array:
		sel_ok = sel_doc.modes.any(func(m): return m is Dictionary and m.get("id") == data.get("selection"))
	_diag_line("选人模式", str(data.get("selection", "")), sel_ok)
	var pool := str(data.get("card_pool", ""))
	_diag_line("卡池", pool, pool == "all" or documents.has("card_pools/%s.json" % pool))
	if map_doc is Dictionary:
		var parsed := MapDef.validate(map_doc, "地图")
		if parsed.ok:
			var cap := 0
			for a in parsed.data.areas:
				if not a.can_deploy: continue
				for s in a.locations:
					if s.can_deploy: cap += pmax if int(s.capacity) == -1 else int(s.capacity)
			_diag_line("部署容量", "%d / 最大人数 %d" % [cap, pmax], cap >= pmax)
	var resolved := _resolve_current()
	var summary: Label = ui.widgets.label("预检结论：" + ("全部通过" if resolved.ok else str(resolved.error)), 14, ui.C_OK if resolved.ok else ui.C_WARN)
	summary.name = "DiagSummary"
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	diag_col.add_child(summary)


func _diag_line(title_text: String, detail: String, ok: bool) -> void:
	var lbl: Label = ui.widgets.label("%s  %s：%s" % ["✓" if ok else "✗", title_text, detail], 14, ui.C_OK if ok else ui.C_WARN)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	diag_col.add_child(lbl)
