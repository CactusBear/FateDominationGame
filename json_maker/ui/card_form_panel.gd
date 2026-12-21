class_name JsonMakerCardFormPanel
extends RefCounted

## 中间卡面表单面板：
## - 4 区块分组（S4）：基础卡面区 + 「程序用的名字」（兼容教程）+ 「扩展属性」+ 「联机依赖」；
## - 卡面 number 展开属性（is_pure_number/can_change/is_float，覆盖美狄亚）；
## - event/situation 可选卡包目录（pack）；
## - choice 清空与未知值高亮；彻底消灭只读 JSON 提示。

var ui
var sublists:JsonMakerSublistPanel


func _init(owner_ui) -> void:
	ui = owner_ui
	sublists = JsonMakerSublistPanel.new(owner_ui)


func paint_card() -> void:
	ui._clear(ui.card_box)
	if ui.tutorial_practice:
		ui.card_box.add_child(ui._hint("教程练习副本 · 只在内存中，不能保存 JSON 或打包。"))
		var restore := Button.new()
		restore.text = "恢复教程前原稿（包括未保存修改）"
		restore.pressed.connect(ui.restore_tutorial_previous)
		ui.card_box.add_child(restore)
	if not ui.data is Dictionary:
		ui.card_box.add_child(ui._hint("先在上面选一张卡，或者点「新建一张」。"))
		return
	var obj = ui._focus_obj()
	if not obj is Dictionary:
		ui.subpage.reset_to_root()
		obj = ui.data
	var spec = ui._focus_spec()
	ui.subpage.paint_breadcrumb(ui.card_box)
	var mode:String = ui.subpage.current_mode()
	if mode == "effect":
		ui.card_box.add_child(ui._hint("正在编辑积木内的内嵌效果（build_effect.effect_data）。所有字段与积木都在右侧效果脚本区编辑，改完点上方「返回上一级」或「本体」。"))
		return
	if ui.focus_path.is_empty() and bool(spec.get("pack_editable", false)):
		_paint_pack_row(ui.card_box)
	paint_fields(ui.card_box, obj, spec)
	if mode == "face":
		return
	for group in spec.get("groups", []):
		if not obj.get(group.key) is Dictionary:
			obj[group.key] = {}
		for item in group.get("lists", []):
			sublists.paint_sub_list(ui.card_box, obj[group.key], item, ui.focus_path + [str(group.key)])
	for item in spec.get("lists", []):
		if str(item.key) == "effects":
			continue
		sublists.paint_sub_list(ui.card_box, obj, item, ui.focus_path.duplicate())


func _paint_pack_row(parent:Node) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl:Label = ui._label("所属卡包目录", 14, ui.C_TEXT)
	lbl.custom_minimum_size = Vector2(118, 0)
	lbl.tooltip_text = "仅决定保存目录（如 data/events/<卡包>/…），不会写入卡牌 JSON。"
	row.add_child(lbl)
	var edit := LineEdit.new()
	edit.name = "PackDirEdit"
	edit.placeholder_text = "origin"
	edit.text = ui.card_pack if ui.card_pack != "" else "origin"
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(func(t):
		ui.card_pack = t.strip_edges() if t.strip_edges() != "" else "origin"
		ui._set_status("卡包目录：" + ui.card_pack))
	row.add_child(edit)
	var presets := OptionButton.new()
	presets.add_item("已有卡包…")
	var seen := {"origin": true}
	var packs:Array = ["origin"]
	for f in ui.maker.list_files(ui.card_kind):
		var pk:String = ui.maker.infer_pack(ui.card_kind, str(f.path))
		if pk != "" and not seen.has(pk):
			seen[pk] = true
			packs.append(pk)
	for pk in packs:
		presets.add_item(str(pk))
		presets.set_item_metadata(presets.item_count - 1, str(pk))
	presets.item_selected.connect(func(i):
		if i <= 0:
			return
		var picked = str(presets.get_item_metadata(i))
		edit.text = picked
		ui.card_pack = picked
		presets.selected = 0)
	row.add_child(presets)


func paint_fields(parent:Node, obj:Dictionary, spec:Dictionary) -> void:
	var inner:Array = []
	var extra_fields:Array = []
	var online_fields:Array = []
	for field in spec.get("fields", []):
		var sec = str(field.get("section", ""))
		if bool(field.get("advanced", false)):
			inner.append(field)
		elif sec == "extra":
			extra_fields.append(field)
		elif sec == "online":
			online_fields.append(field)
		else:
			field_row(parent, obj, field, str(spec.get("identity", "")) == str(field.key))
	if not inner.is_empty():
		var fold:VBoxContainer = ui._fold_box(parent, "程序用的名字", false)
		var guide:Array = ui.maker.types.get("naming_guide", [])
		if not guide.is_empty():
			fold.add_child(ui._hint(str(guide[0]) + " 完整的命名规范见右边「怎么用」。"))
		for field in inner:
			field_row(fold, obj, field, str(spec.get("identity", "")) == str(field.key))
	if not extra_fields.is_empty():
		var has_any := extra_fields.any(func(f): return obj.has(str(f.key)))
		var fold_extra:VBoxContainer = ui._fold_box(parent, "扩展属性", has_any)
		for field in extra_fields:
			field_row(fold_extra, obj, field, false)
	if not online_fields.is_empty():
		var has_req := online_fields.any(func(f): return obj.has(str(f.key)))
		var fold_online:VBoxContainer = ui._fold_box(parent, "联机依赖", has_req)
		for field in online_fields:
			field_row(fold_online, obj, field, false)


func field_row(parent:Node, obj:Dictionary, field:Dictionary, is_identity := false) -> void:
	var key := str(field.key)
	var control = str(field.get("control", "text"))
	var row := HBoxContainer.new()
	parent.add_child(row)
	var name_text = str(field.get("shown", key)) + (" *" if bool(field.get("required", false)) else "")
	var nm:Label = ui._label(name_text, 14, ui.C_TEXT)
	nm.custom_minimum_size = Vector2(118, 0)
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(nm)
	var help = str(field.get("help", ""))
	if help != "":
		nm.tooltip_text = help
		nm.mouse_filter = Control.MOUSE_FILTER_STOP
		nm.text += " ⓘ"
	if control == "search_choice":
		nm.custom_minimum_size = Vector2(76, 0)
		row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var present:bool = obj.has(key)
	match control:
		"text":
			var edit := LineEdit.new()
			edit.text = str(obj.get(key, ""))
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.text_changed.connect(func(v):
				if v == "" and not bool(field.get("required", false)) and not is_identity:
					obj.erase(key)
				else:
					obj[key] = v
				ui._changed())
			row.add_child(edit)
			if is_identity:
				_attach_identity_warning(parent, obj, key, edit)
		"int", "float":
			var s:SpinBox = ui._spin(float(obj.get(key, field.get("default", 0))) if present or field.has("default") else 0.0, control == "float")
			if field.has("min"):
				s.min_value = float(field.min)
				s.allow_lesser = false
			s.value_changed.connect(func(v): obj[key] = int(v) if control == "int" else v; ui._changed())
			row.add_child(s)
		"bool":
			var box := CheckBox.new()
			var on = obj.get(key, field.get("default", false))
			box.button_pressed = on if on is bool else false
			if not present and str(field.get("default", "")) == "!is_pure_passive":
				box.button_pressed = not bool(obj.get("is_pure_passive", false))
				box.text = "（跟随自动发动）"
			box.toggled.connect(func(v): obj[key] = v; box.text = ""; ui._changed())
			row.add_child(box)
		"number":
			_number_field(row, obj, key, field)
		"choice", "search_choice":
			_choice_field(row, obj, key, field, control)
		"image":
			_image_field(row, obj, key, field)
		"attributes":
			var flow := HFlowContainer.new()
			flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(flow)
			for attr in ui.maker.attributes:
				var cb := CheckBox.new()
				cb.text = attr.shown
				cb.button_pressed = obj.get(key, []) is Array and obj[key].has(attr.id)
				cb.toggled.connect(func(on, id = attr.id):
					if not obj.get(key) is Array:
						obj[key] = []
					if on and not obj[key].has(id):
						obj[key].append(id)
					elif not on:
						obj[key].erase(id)
					ui._changed())
				flow.add_child(cb)
		"lines":
			var edit := TextEdit.new()
			edit.custom_minimum_size = Vector2(0, 56)
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.text = "\n".join(PackedStringArray(obj.get(key, []) if obj.get(key) is Array else []))
			edit.text_changed.connect(func():
				var lines := Array(edit.text.split("\n", false))
				if lines.is_empty() and not bool(field.get("required", false)):
					obj.erase(key)
				else:
					obj[key] = lines
				ui._changed())
			row.add_child(edit)
		"time_points":
			_time_points_editor(row, obj, key)
		"cost":
			ui.effect_panel.opts_panel.cost_editor(row, obj, key)
		_:
			if ui.FIELD_EDITORS.has(control):
				var editor = ui.FIELD_EDITORS[control].new()
				row.set_meta("field_editor", editor)
				editor.build(ui, row, obj, key, field)
			else:
				var ed := LineEdit.new()
				ed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				ed.text = str(obj.get(key, "")) if not (obj.get(key) is Dictionary or obj.get(key) is Array) else JSON.stringify(obj.get(key))
				ed.text_changed.connect(func(t):
					var p := JSON.new()
					obj[key] = p.data if p.parse(t) == OK else t
					ui._changed())
				row.add_child(ed)


func _attach_identity_warning(parent:Node, obj:Dictionary, key:String, edit:LineEdit) -> void:
	var warning:Label = ui._hint("")
	warning.name = "IdentityWarning"
	warning.add_theme_color_override("font_color", ui.C_WARN)
	parent.add_child(warning)
	var refresh := func(_text:String):
		var at = ui.subpage.path_to(ui.data, obj, [])
		var found:Array = ui.maker.identity_conflicts(key, str(obj.get(key, "")), ui.path, at if at is Array else [])
		var sources:PackedStringArray = []
		for hit in found:
			sources.append(str(hit.file) + " → " + JSON.stringify(hit.path))
		warning.text = "内部名与 data 中已有同类对象重复：\n" + "\n".join(sources)
		warning.visible = not found.is_empty()
	edit.text_changed.connect(refresh)
	refresh.call(edit.text)


func _number_field(row:HBoxContainer, obj:Dictionary, key:String, field:Dictionary) -> void:
	if not obj.get(key) is Dictionary:
		obj[key] = ui.maker.schema.default_of(field)
	var nd:Dictionary = obj[key]
	var wrap := VBoxContainer.new()
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(wrap)
	var top := HBoxContainer.new()
	wrap.add_child(top)
	var is_fl = bool(nd.get("is_float", false))
	var s:SpinBox = ui._spin(float(nd.get("number", 0)), is_fl)
	s.value_changed.connect(func(v):
		nd["number"] = float(v) if bool(nd.get("is_float", false)) else int(v)
		ui._changed())
	top.add_child(s)
	var props_row := HBoxContainer.new()
	props_row.visible = (not bool(nd.get("is_pure_number", true))) or (not bool(nd.get("can_change", true))) or is_fl
	var toggle := Button.new()
	toggle.text = "⚙ 属性"
	toggle.flat = true
	toggle.tooltip_text = "展开/收起：纯数值(is_pure_number)、可变(can_change)、小数(is_float)"
	toggle.pressed.connect(func(): props_row.visible = not props_row.visible)
	top.add_child(toggle)
	var cb_pn := CheckBox.new()
	cb_pn.name = "NumberIsPure"
	cb_pn.text = "纯数值"
	cb_pn.tooltip_text = "关掉表示此数字非纯数值（如美狄亚特殊费用 is_pure_number: false）"
	cb_pn.button_pressed = bool(nd.get("is_pure_number", true))
	cb_pn.toggled.connect(func(on): nd["is_pure_number"] = on; ui._changed())
	props_row.add_child(cb_pn)
	var cb_cc := CheckBox.new()
	cb_cc.name = "NumberCanChange"
	cb_cc.text = "可被更改"
	cb_cc.button_pressed = bool(nd.get("can_change", true))
	cb_cc.toggled.connect(func(on): nd["can_change"] = on; ui._changed())
	props_row.add_child(cb_cc)
	var cb_fl := CheckBox.new()
	cb_fl.name = "NumberIsFloat"
	cb_fl.text = "小数"
	cb_fl.button_pressed = is_fl
	cb_fl.toggled.connect(func(on):
		nd["is_float"] = on
		s.step = 0.01 if on else 1.0
		nd["number"] = float(s.value) if on else int(s.value)
		ui._changed())
	props_row.add_child(cb_fl)
	wrap.add_child(props_row)


func _choice_field(row:HBoxContainer, obj:Dictionary, key:String, field:Dictionary, control:String) -> void:
	var choice_kind = str(field.get("choice_kind", ""))
	if control == "search_choice":
		var edit := LineEdit.new()
		edit.name = "FieldChoiceEdit"
		edit.custom_minimum_size = Vector2(90, 0)
		edit.text = str(obj.get(key, ""))
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.text_changed.connect(func(v):
			if v == "" and not bool(field.get("required", false)):
				obj.erase(key)
			else:
				obj[key] = v
			ui._changed())
		row.add_child(edit)
		var choose:Button = ui._search_button("▾", func(): return ui.slot_menus.kind_groups(choice_kind, ""),
			func(v):
				var sv := str(v)
				edit.text = sv
				if sv == "" and not bool(field.get("required", false)):
					obj.erase(key)
				else:
					obj[key] = sv
				ui._changed(), true, "选择常用值，也可以直接输入")
		choose.name = "FieldChoiceButton"
		choose.custom_minimum_size = Vector2(36, 0)
		row.add_child(choose)
		return
	var menu := OptionButton.new()
	var req = bool(field.get("required", false))
	var items:Array = []
	if choice_kind != "":
		for g in ui.slot_menus.kind_groups(choice_kind, ""):
			for it in g.items:
				items.append({"v": str(it.get("value", it.id)), "shown": str(it.shown) if str(it.shown) != "" else str(it.id)})
	else:
		for c in field.get("choices", []):
			items.append({"v": str(c), "shown": field.get("choice_labels", {}).get(str(c), _choice_shown(str(c)))})
	if not req:
		menu.add_item(str(field.get("unset_label", "未设")))
		menu.set_item_metadata(0, "")
	var cur = str(obj.get(key, ""))
	var matched := (cur == "" and not req)
	for it in items:
		menu.add_item(str(it.shown))
		menu.set_item_metadata(menu.item_count - 1, str(it.v))
		if str(it.v) == cur:
			menu.selected = menu.item_count - 1
			matched = true
	if not matched and cur != "":
		menu.add_item("⚠ " + cur + "（未知值）")
		menu.set_item_metadata(menu.item_count - 1, cur)
		menu.selected = menu.item_count - 1
		menu.add_theme_color_override("font_color", ui.C_WARN)
	menu.item_selected.connect(func(i):
		var v = str(menu.get_item_metadata(i))
		if v == "" and not req:
			obj.erase(key)
		else:
			obj[key] = v
		menu.remove_theme_color_override("font_color")
		ui._changed())
	row.add_child(menu)


func _image_field(row:HBoxContainer, obj:Dictionary, key:String, field:Dictionary) -> void:
	var shown = str(obj.get(key, ""))
	var preview = card_thumbnail(shown, ui.path.get_base_dir())
	if preview.texture != null:
		row.add_child(preview)
	else:
		preview.free()
	var lab:Label = ui._label(shown if shown != "" else "还没选图", 13, ui.C_TEXT if shown != "" else ui.HINT)
	lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lab.clip_text = true
	row.add_child(lab)
	var pick := Button.new()
	pick.text = "选图"
	pick.pressed.connect(ui.image_picker_ui.pick_image.bind(obj, key, str(field.get("zoom", "")), field))
	row.add_child(pick)
	if shown != "" and not bool(field.get("required", false)):
		var clear := Button.new()
		clear.text = "清除"
		clear.pressed.connect(func():
			obj.erase(key)
			var zoom_key = str(field.get("zoom", ""))
			if zoom_key != "":
				obj.erase(zoom_key)
			ui._changed()
			ui.call_deferred("_paint_card"))
		row.add_child(clear)


func _choice_shown(value:String) -> String:
	for item in ui.maker.kind_choices("card_category"):
		if str(item.v) == value:
			return str(item.shown) + "  " + value
	return value


func card_thumbnail(image:String, folder:String) -> TextureRect:
	var preview := TextureRect.new()
	preview.name = "CardThumbnail"
	preview.custom_minimum_size = Vector2(48, 64)
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	if image != "":
		var source := image if image.begins_with("res://") or image.is_absolute_path() else folder.path_join(image)
		if LoadHelper.texture_exists(source):
			preview.texture = LoadHelper.load_texture(source)
		preview.tooltip_text = source
	return preview


func _time_points_editor(parent:Node, obj:Dictionary, key:String) -> void:
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(flow)
	var list:Array = obj.get(key, []) if obj.get(key) is Array else []
	for i in list.size():
		var idx := i
		var chip := Button.new()
		chip.text = ui.maker.time_point_shown(str(list[i])) + "  ✕"
		chip.tooltip_text = "点一下去掉"
		chip.pressed.connect(func():
			list.remove_at(idx)
			obj[key] = list
			ui._changed()
			ui.call_deferred("_paint_card"))
		flow.add_child(chip)
	flow.add_child(ui._time_point_button("＋ 加一个时机", func(point_id):
		list.append(point_id)
		obj[key] = list
		ui._changed()
		ui.call_deferred("_paint_card")))
