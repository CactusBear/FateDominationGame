class_name JsonMakerExportSettingsPanel
extends RefCounted

## 导出设置弹窗与帮助说明文本。

var ui
const ZIP_LAYOUT_SHOWN := {"project": "相对项目根目录（data/masters/00002_x/…）", "root": "相对这种卡的根目录（00002_x/…）", "folder": "只放卡文件夹（00002_x/…，不含上层）", "flat": "所有文件直接放在 zip 根"}


func _init(owner_ui) -> void:
	ui = owner_ui


func open_export_settings() -> void:
	var want = ui.card_kind if ui.card_kind != "" else ui.kind_id
	var index := 0
	for i in ui.export_kind_menu.item_count:
		if str(ui.export_kind_menu.get_item_metadata(i)) == want:
			index = i
	ui.export_kind_menu.select(index)
	paint_export_form(str(ui.export_kind_menu.get_item_metadata(index)))
	ui.export_window.size = Vector2i(920, 760)
	ui.export_window.popup_centered(Vector2i(920, 760))


func paint_export_form(item_id:String) -> void:
	ui.export_kind = item_id
	ui._clear(ui.export_form)
	var fields = ui.maker.export_fields(item_id)
	var base = ui.maker.item_spec(item_id)
	var own:Dictionary = ui.maker.export_overrides.get(item_id, {})
	if fields.root != "":
		var row := _export_row("保存根目录")
		var root_edit = _export_line(str(own.get("root", "")), str(base.get("root", "")), func(t): ui.maker.set_export(item_id, "root", t if t != "" else null))
		row.add_child(root_edit)
		row.add_child(_dir_button(root_edit))
		if fields.file == "folder":
			_export_row("文件夹命名").add_child(_export_line(str(own.get("folder_name", "")), str(base.get("folder_name", "{identity}")), func(t): ui.maker.set_export(item_id, "folder_name", t if t != "" else null)))
			_export_row("编号位数").add_child(_export_line(str(own.get("serial_digits", "")), str(int(base.get("serial_digits", 5))), func(t): ui.maker.set_export(item_id, "serial_digits", int(t) if t.is_valid_int() else null)))
			var defaults = JSON.stringify(own.get("pattern_defaults")) if own.has("pattern_defaults") else ""
			var line = _export_line(defaults, JSON.stringify(base.get("pattern_defaults", {})), func(t):
				var parsed = JSON.parse_string(t) if t != "" else null
				ui.maker.set_export(item_id, "pattern_defaults", parsed if parsed is Dictionary else null))
			line.tooltip_text = "命名里的字段卡上没填时用的值，按 JSON 写，如 {\"pack\": \"origin\"}"
			_export_row("缺值时用").add_child(line)
		var zip_menu := OptionButton.new()
		zip_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		zip_menu.fit_to_longest_item = true
		var current = str(own.get("zip_layout", base.get("zip_layout", "project")))
		for layout in JsonMaker.ZIP_LAYOUTS:
			zip_menu.add_item(str(ZIP_LAYOUT_SHOWN.get(layout, layout)))
			zip_menu.set_item_metadata(zip_menu.item_count - 1, layout)
			if layout == current:
				zip_menu.select(zip_menu.item_count - 1)
		zip_menu.item_selected.connect(func(i):
			ui.maker.set_export(item_id, "zip_layout", zip_menu.get_item_metadata(i))
			export_changed())
		_export_row("zip 里的目录").add_child(zip_menu)
		_export_row("子牌图片前缀").add_child(_export_line(str(own.get("sub_image_prefix", "")), str(base.get("sub_image_prefix", "")), func(t): ui.maker.set_export(item_id, "sub_image_prefix", t if t != "" else null)))
	if not fields.images.is_empty():
		ui.export_form.add_child(ui._label("图片命名（不含扩展名）", 15, ui.C_GOLD))
		var images:Dictionary = own.get("images", {})
		for img in fields.images:
			var key := str(img.key)
			_export_row(str(img.shown)).add_child(_export_line(str(images.get(key, "")), str(img.default), func(t): ui.maker.set_export_image(item_id, key, t if t != "" else null)))
	paint_export_preview()


func _export_row(title:String) -> HBoxContainer:
	var row:HBoxContainer = ui._titled_row(title)
	ui.export_form.add_child(row)
	return row


func _export_line(value:String, fallback:String, apply:Callable) -> LineEdit:
	var edit := LineEdit.new()
	edit.text = value
	edit.placeholder_text = fallback
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var commit := func(t:String): apply.call(t.strip_edges()); export_changed()
	edit.text_submitted.connect(commit)
	edit.focus_exited.connect(func(): commit.call(edit.text))
	return edit


func _dir_button(target:LineEdit) -> Button:
	var b := Button.new()
	b.text = "选目录"
	b.pressed.connect(pick_dir.bind(target))
	return b


func pick_dir(target:LineEdit) -> void:
	ui.dir_target = target
	var cur := target.text if target.text != "" else target.placeholder_text
	ui.dir_dialog.current_dir = ProjectSettings.globalize_path(ui.maker.exporter.res_path(cur))
	ui.dir_dialog.popup_centered_ratio(0.6)


func export_changed() -> void:
	if not ui.maker.save_export_settings():
		ui._set_status("导出设置存不进去")
	paint_export_preview()
	if ui.kind_button != null and ui.kind_button.selected >= 0:
		ui._select_kind(ui.kind_button.selected)


func paint_export_preview() -> void:
	if ui.export_preview == null:
		return
	var sample:Dictionary = ui.data if ui.data is Dictionary and ui.card_kind == ui.export_kind else {}
	var spec = ui.maker.export_spec(ui.export_kind)
	if sample.is_empty() and str(spec.get("identity", "")) != "":
		sample = {str(spec.identity): "example"}
	var target = ui.maker.suggest_path(ui.export_kind, sample, ui.card_pack)
	if target == "":
		ui.export_preview.text = "预览：" + ("子牌不单独存文件，图片名跟随本体的文件夹" if str(spec.get("root", "")) == "" else "填好内部名等命名用到的字段后才能算出位置")
		return
	var lines := ["预览：" + target]
	var folder = target.get_base_dir().get_file()
	for field in spec.get("fields", []):
		if str(field.get("control", "")) == "image":
			var base = ui.maker.fill_pattern(str(field.get("file_name", "{identity}")), {"folder": folder, "identity": str(sample.get(spec.get("identity", ""), ""))})
			lines.append("　" + str(field.get("shown", field.key)) + " → " + (base if base != "" else "（原名）") + ".png")
	ui.export_preview.text = "\n".join(PackedStringArray(lines))


func show_welcome() -> void:
	ui._show_help("怎么用", "[color=#c9a45c]像搭积木一样写卡牌效果[/color]\n\n1. 上面选卡牌种类，在左中「选一张卡」里双击打开，或点「新建一张」。\n2. 在「卡面信息」里填牌名、选图；扩展属性与联机依赖收在下方折叠盒里。\n3. 在「效果积木」里，每条效果先选[color=#c9a45c]当……时[/color]，再从最左边的积木区把积木拖到下面。\n4. 深色的圆角格子是[color=#c9a45c]空位[/color]：可以直接填，也可以把圆角积木拖进去；所有结构（含双面卡、内嵌效果、日志筛选、字典与列表）都能纯界面编辑。\n5. 右下「还要修的地方」显示阻断错误与建议警告，还可点击「联机大厅预检」。\n\n" + _naming_help())


func _naming_help() -> String:
	var lines:Array = ["[color=#c9a45c]命名规范[/color]"]
	for line in ui.maker.types.get("naming_guide", []):
		lines.append("• " + str(line))
	lines.append("")
	lines.append("[color=#c9a45c]各种卡的内部名、文件夹与图片[/color]")
	for kind_id in ui.maker.types.get("kinds", {}):
		var spec = ui.maker.export_spec(str(kind_id))
		var parts:Array = []
		var identity = str(spec.get("identity", ""))
		if identity != "":
			parts.append("内部名字段 " + identity)
		if str(spec.get("root", "")) != "":
			var folder = str(spec.get("folder_name", "{identity}"))
			parts.append("存到 " + str(spec.root) + "/" + folder + "/" + folder.get_file() + ".json")
		if not parts.is_empty():
			lines.append("• " + str(spec.get("shown", kind_id)) + "：" + "；".join(PackedStringArray(parts)))
	return "\n".join(PackedStringArray(lines))


func show_help_for(node:Dictionary) -> void:
	match str(node.t):
		"if":
			ui._show_help("如果……那么", "只有当条件成立时，才做嘴里的积木。")
			return
		"slot_only":
			var s:Dictionary = node.slot
			if s.s == "var":
				ui._show_help("结果", "「结果」相当于变量：记住前面步骤算出的值，供后面的步骤引用。")
			elif s.s == "qty":
				ui._show_help("选项选的数量", "效果做成多选一、并且选项设了数量范围时，玩家选的那个数量。")
			else:
				ui._show_help("↻ 当前这一项", "放在循环积木的嘴里，代表正在处理的那一个。")
			return
		"raw":
			ui._show_help("旧格式/未知积木", ui.widgets.block_help_text(node))
			return
	var nm = str(node.get("func", ""))
	var op = ui.maker.operation_of(nm)
	var say = ui.maker.say_of(nm).replace("{", "【").replace("}", "】")
	var lines:Array = []
	var help = ui.maker.help_of(nm)
	if not op.is_empty() and not bool(op.get("registered", true)):
		lines.append("[color=#a79e8b]这是新加的操作，还没登记到 all_operations.gd。[/color]")
	if help != "":
		lines.append(help)
	if not op.is_empty():
		var ps:Array = []
		for p in op.params:
			ps.append("• " + ui.maker.param_shown(str(p.name)) + "：" + ui._type_shown(str(p.type)) + ("" if p.required else "，可以不填"))
		if not ps.is_empty():
			lines.append("[color=#c9a45c]空位[/color]\n" + "\n".join(PackedStringArray(ps)))
	if op.is_empty():
		lines.append("[color=#ff4d57]找不到这个积木对应的程序：" + nm + "[/color]")
	lines.append("[color=#6d665a]程序名：" + nm + "[/color]")
	ui._show_help(say, "\n\n".join(PackedStringArray(lines)))
