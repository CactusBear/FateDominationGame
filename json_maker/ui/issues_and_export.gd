class_name JsonMakerIssuesAndExport
extends RefCounted

## 校验面板（阻断级错误 vs 规范级警告分层 + 一键「联机大厅预检」）、
## 文件打开/新建 dirty 保护、保存与打包 zip（导出设置与帮助文档委托给 JsonMakerExportSettingsPanel）。

var ui
var settings_panel:JsonMakerExportSettingsPanel
var _last_precheck:Dictionary = {}


func _init(owner_ui) -> void:
	ui = owner_ui
	settings_panel = JsonMakerExportSettingsPanel.new(owner_ui)


func collect_report() -> Dictionary:
	var errors:Array = []
	var warnings:Array = []
	if ui.data == null:
		return {"errors": errors, "warnings": warnings}
	var report:Dictionary = ui.maker.validate_detailed(ui.data, ui.card_kind, ui.path)
	for e in report.get("errors", []):
		errors.append(str(e))
	for w in report.get("warnings", []):
		warnings.append(str(w))
	for issue in ui.maker.identity_issues(ui.data, ui.path):
		var s := str(issue)
		if not errors.has(s):
			errors.append(s)
	var all:Array = []
	ui._all_effects(ui.data, "", all)
	for entry in all:
		var effect:Dictionary = entry.effect
		var in_view := false
		for view in ui.effects_view:
			if is_same(view.effect, effect):
				in_view = true
		if in_view:
			continue
		var lbl = ("【" + str(entry.owner) + "】" if str(entry.owner) != "" else "") + "效果「" + str(effect.get("shown_effect_name", effect.get("effect_name", ""))) + "」"
		for key in ["funcs", "power_query"]:
			if effect.get(key) is Array:
				_empty_issues(ui.codec.decode_list(effect[key]), lbl, errors)
		if effect.get("options") is Array:
			for option in effect.options:
				if not option is Dictionary: continue
				if option.get("funcs") is Array:
					_empty_issues(ui.codec.decode_list(option.funcs), lbl, errors)
				if option.get("activation_requirements") is Array:
					for req in option.activation_requirements:
						if req is Dictionary and req.get("funcs") is Array:
							_empty_issues(ui.codec.decode_list(req.funcs), lbl, errors)
	for i in ui.effects_view.size():
		var view:Dictionary = ui.effects_view[i]
		var lbl = "效果「" + str(view.effect.get("shown_effect_name", view.effect.get("effect_name", i + 1))) + "」"
		if (view.effect.get("time_points", []) as Array).is_empty() and not (view.lists.get("funcs", []) as Array).is_empty():
			errors.append(lbl + "还没选时机")
		for key in view.lists:
			_empty_issues(view.lists[key], lbl, errors)
		for ov in view.options:
			_empty_issues(ov.nodes, lbl, errors)
			for req_nodes in ov.reqs:
				_empty_issues(req_nodes, lbl, errors)
	for entry in ui.field_stacks:
		_empty_issues(entry.nodes, "候选积木（%s）" % str(entry.key), errors)
	return {"errors": errors, "warnings": warnings}


func collect_issues() -> Array:
	return collect_report().errors


func _empty_issues(nodes:Array, lbl:String, out:Array, loop_fill:int = -1) -> void:
	for node in nodes:
		if not node is Dictionary:
			continue
		if node.t == "if":
			if node.cond is Dictionary and node.cond.s == "lit" and node.cond.get("v") == null:
				out.append(lbl + "里有一块「如果」还没放条件")
			_empty_issues(node.body, lbl, out, loop_fill)
			if node.cond is Dictionary and node.cond.s == "block":
				_empty_issues([node.cond.b], lbl, out, loop_fill)
			continue
		if node.t == "raw" and bool(node.get("deprecated_sub_func", false)):
			out.append(lbl + "包含已废弃的 sub_func 积木，请删除并改用常规操作")
			continue
		if node.t != "op":
			continue
		var fn := str(node.func)
		var op = ui.maker.operation_of(fn)
		var next_fill := _loop_fill_index(node, fn, op)
		for pi in node.params.size():
			var slot = node.params[pi]
			if not slot is Dictionary:
				continue
			match str(slot.get("s", "")):
				"block", "desc":
					_empty_issues([slot.b], lbl, out, loop_fill)
				"script":
					_empty_issues(slot.body, lbl, out, next_fill)
				"options":
					for item in slot.items:
						_empty_issues(item.body, lbl, out, -1)
						for req in item.get("reqs", []):
							_empty_issues(req, lbl, out)
				"list":
					for it in slot.items:
						if it is Dictionary and str(it.get("s", "")) in ["block", "desc"]:
							_empty_issues([it.b], lbl, out, loop_fill)
				"dict":
					for k in slot.entries:
						var es = slot.entries[k]
						if es is Dictionary and str(es.get("s", "")) in ["block", "desc"]:
							_empty_issues([es.b], lbl, out, loop_fill)
				"qty":
					if int(slot.get("i", 0)) < 0:
						out.append(lbl + "有一处选项数量引用了已删除的选项")
				"lit":
					var is_loop_slot:bool = pi == loop_fill
					if slot.get("v") == null and not is_loop_slot and pi < op.get("params", []).size() and bool(op.params[pi].required) and not op.params[pi].has("null_label"):
						out.append(lbl + "：「" + ui.maker.say_of(fn).replace("{", "").replace("}", "") + "」的「" + ui.maker.param_shown(str(op.params[pi].name)) + "」还空着")


func _loop_fill_index(node:Dictionary, fn:String, op:Dictionary) -> int:
	var fill_name := str(ui.maker.block_spec(fn).get("fill", ""))
	if fill_name == "":
		return -1
	var fi:int = ui._param_index(op, fill_name)
	if fi >= 0 and fi < node.params.size():
		var slot = node.params[fi]
		if slot is Dictionary and str(slot.get("s", "")) == "lit" and (slot.v is int or slot.v is float):
			return int(slot.v)
	return 0


func paint_issues(report:Dictionary) -> void:
	ui._clear(ui.issue_list)
	if ui.data == null:
		return
	var bar := HBoxContainer.new()
	var pre_btn := Button.new()
	pre_btn.name = "LobbyPrecheckButton"
	pre_btn.text = "联机大厅预检"
	pre_btn.tooltip_text = "运行 RoomDataValidator + RuleLoopAnalysis + requires 依赖检查"
	pre_btn.pressed.connect(run_lobby_precheck)
	bar.add_child(pre_btn)
	ui.issue_list.add_child(bar)

	var errors:Array = report.get("errors", [])
	var warnings:Array = report.get("warnings", [])
	if errors.is_empty():
		ui.issue_list.add_child(ui._label("✔ 没有阻断错误，可以保存" + ("（另有 %d 条建议警告）" % warnings.size() if not warnings.is_empty() else ""), 14, ui.C_OK))
	else:
		ui.issue_list.add_child(ui._label("阻断错误（%d，需修后保存）：" % errors.size(), 13, ui.C_BLOOD2))
		for err in errors.slice(0, 40):
			var lab:Label = ui._label("✖ " + str(err), 13, ui.C_BLOOD2)
			lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ui.issue_list.add_child(lab)
	if not warnings.is_empty():
		ui.issue_list.add_child(ui._label("规范提示 / 警告（%d，不阻断保存）：" % warnings.size(), 13, ui.C_WARN))
		for w in warnings.slice(0, 30):
			var lab:Label = ui._label("⚠ " + str(w), 12, ui.C_WARN)
			lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ui.issue_list.add_child(lab)
	if not _last_precheck.is_empty():
		var ok = bool(_last_precheck.get("ok", false))
		ui.issue_list.add_child(ui._label("── 联机大厅预检结果：" + ("通过 ✔" if ok else "未通过 ✖"), 13, ui.C_OK if ok else ui.C_BLOOD2))
		for e in _last_precheck.get("errors", []):
			var l:Label = ui._label("✖ [联机] " + str(e), 12, ui.C_BLOOD2)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ui.issue_list.add_child(l)
		for w in _last_precheck.get("warnings", []):
			var l:Label = ui._label("⚠ [联机] " + str(w), 12, ui.C_WARN)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ui.issue_list.add_child(l)


func run_lobby_precheck() -> void:
	if ui.data == null:
		return
	ui._commit()
	_last_precheck = ui.maker.lobby_precheck(ui.data, ui.card_kind, ui.path)
	paint_issues(collect_report())
	ui._set_status("✓ 联机大厅预检通过" if bool(_last_precheck.get("ok", false)) else "联机大厅预检发现 %d 项错误" % (_last_precheck.get("errors", []) as Array).size())


func clear_precheck() -> void:
	_last_precheck = {}


func request_open_path(target_path:String) -> void:
	if ui.dirty and not ui.tutorial_practice and ui.data != null:
		ui._confirm("有未保存修改", "当前卡牌还有未保存的修改，切换打开另一张卡会丢失这些改动。\n\n仍要继续吗？", "放弃改动并打开", func(): _do_open_path(target_path))
		return
	_do_open_path(target_path)


func _do_open_path(target_path:String) -> void:
	ui._leave_practice()
	clear_precheck()
	var loaded = ui.maker.load_file(target_path)
	if not loaded.get("ok", false):
		ui._set_status("打不开：" + str(loaded.get("error", "")))
		return
	ui.path = target_path
	ui.data = loaded.data
	ui.original = loaded.data.duplicate(true)
	ui.style = loaded.style
	ui.card_kind = ui.kind_id
	ui.card_pack = ui.maker.infer_pack(ui.card_kind, target_path)
	ui.subpage.reset_to_root()
	ui._load_effects()
	ui._refresh_all()
	ui.dirty = false
	ui._reset_history("打开 " + target_path.get_file(), true)
	ui._set_status("已打开 " + target_path.get_file())


func request_new_card() -> void:
	if ui.dirty and not ui.tutorial_practice and ui.data != null:
		ui._confirm("有未保存修改", "当前卡牌还有未保存的修改，新建卡牌会丢失这些改动。\n\n仍要新建吗？", "放弃改动并新建", func(): _do_new_card())
		return
	_do_new_card()


func _do_new_card() -> void:
	var in_practice:bool = ui.tutorial_practice and not ui.tutorial.is_empty()
	if not in_practice:
		ui._leave_practice()
	clear_precheck()
	ui.path = ""
	ui.style = {}
	ui.card_kind = ui.kind_id
	ui.card_pack = "origin"
	ui.data = ui.maker.blank(ui.kind_id)
	ui.original = null
	ui.subpage.reset_to_root()
	ui._load_effects()
	ui._refresh_all()
	ui.dirty = true
	ui._reset_history("新建 " + str(ui.maker.kind_spec(ui.kind_id).get("shown", "")), false)
	ui._set_status("练习副本：不会写入 JSON，保存和打包均已禁用。" if in_practice else "已新建，填好内容后点保存")


func save() -> void:
	if ui._practice_save_blocked() or ui.data == null:
		return
	if ui.path != "":
		save_to(ui.path)
		return
	ui._commit()
	var suggested = ui.maker.suggest_path(ui.card_kind, ui.data if ui.data is Dictionary else {}, ui.card_pack)
	if suggested == "":
		ui._set_status("先填好内部名等决定文件夹的字段，才能按规则存到 data 里")
		return
	if FileAccess.file_exists(suggested):
		save_as()
		return
	save_to(suggested)


func save_as() -> void:
	if ui._practice_save_blocked() or ui.data == null:
		return
	ui._commit()
	var suggested = ui.maker.suggest_path(ui.card_kind, ui.data if ui.data is Dictionary else {}, ui.card_pack)
	ui.save_dialog.current_path = ProjectSettings.globalize_path(suggested) if suggested.begins_with("res://") else suggested
	ui.save_dialog.popup_centered_ratio(0.7)


func save_to(target:String) -> void:
	if ui._practice_save_blocked():
		return
	ui._commit()
	var report := collect_report()
	if not (report.errors as Array).is_empty():
		paint_issues(report)
		ui._set_status("还有 " + str(report.errors.size()) + " 处阻断错误要修，先没保存。看右边「还要修的地方」。")
		return
	var local := ProjectSettings.localize_path(target)
	if local == ui.path and ui.original != null and JsonCodec.same(ui.data, ui.original):
		ui.dirty = false
		ui._mark_saved()
		ui._set_status("✓ 没有改动，不用保存")
		return
	var dest := local if local.begins_with("res://") else target
	var from_folder = ui.path.get_base_dir() if ui.path != "" and ui.path.get_base_dir() != dest.get_base_dir() else ""
	var placed = ui.maker.place_images(ui.data, ui.card_kind, dest.get_base_dir(), from_folder, ui.original)
	if not placed.missing.is_empty() or not placed.errors.is_empty():
		ui._set_status("找不到或复制不了新选图片：" + ", ".join(PackedStringArray(placed.missing + placed.errors)) + "，先没保存")
		return
	var saved = ui.maker.save_file(dest, ui.data, ui.card_kind, ui.style)
	if not saved.get("ok", false):
		ui._set_status(str(saved.get("error", "写不进去")))
		return
	ui.path = str(saved.path)
	ui.original = ui.data.duplicate(true)
	ui.dirty = false
	if not ui.history.is_empty():
		ui.history[ui.history_index].data = ui.data.duplicate(true)
	ui._mark_saved()
	if not placed.placed.is_empty():
		ui._paint_card()
		ui._update_json()
	var warn_note = ("（忽略 %d 处未变更旧缺失图）" % (placed.get("warnings", []) as Array).size()) if not (placed.get("warnings", []) as Array).is_empty() else ""
	ui._set_status("✓ 已保存 " + ui.path.get_file() + ("，放入图片 " + str(placed.placed.size()) if not placed.placed.is_empty() else "") + warn_note)
	ui._select_kind(ui.kind_button.selected)
	ui._refresh_tutorial()


func zip_card() -> void:
	if ui._practice_save_blocked() or ui.data == null:
		return
	if ui.dirty or ui.path == "":
		save()
		if ui.dirty or ui.path == "":
			return
	var nm = ui.path.get_base_dir().get_file() if ui.maker.kind_spec(ui.card_kind).get("file", "") == "folder" else ui.path.get_file().get_basename()
	var zip_dir = str(ui.maker.global_export("zip_dir", "exports"))
	ui.zip_dialog.current_path = ProjectSettings.globalize_path(ui.maker.exporter.res_path(zip_dir)).path_join(nm + ".zip")
	ui.zip_dialog.popup_centered_ratio(0.7)


func zip_to(target:String) -> void:
	if ui._practice_save_blocked():
		return
	var files = ui.maker.card_files(ui.data, ui.card_kind, ui.path)
	var zipped = ui.maker.zip_files(files, target, ui.maker.zip_base(ui.card_kind, ui.path))
	if not zipped.get("ok", false):
		ui._set_status(str(zipped.get("error", "打包失败")))
		return
	ui._set_status("✓ 已打包 " + target.get_file() + "：" + str(zipped.count) + " 个文件")
