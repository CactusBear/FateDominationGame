class_name JsonMakerImagePicker
extends RefCounted

## 选图面板 + 按图位自动设默认 zoom_kind + pending_images 按槽位隔离防同名异图冲突（D8）。

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func pick_image(obj:Dictionary, key:String, zoom_key:String, field_spec:Dictionary = {}) -> void:
	ui.image_target = {"obj": obj, "key": key, "zoom": zoom_key, "field": field_spec}
	ui.image_dir = _image_start_dir()
	if is_instance_valid(ui.image_picker):
		ui.image_picker.hide()
		ui.image_picker.queue_free()
	var dialog := AcceptDialog.new()
	dialog.name = "ImagePicker"
	dialog.title = "选卡图"
	dialog.ok_button_text = "关闭"
	dialog.wrap_controls = false
	ui.add_child(dialog)
	ui.image_picker = dialog
	dialog.confirmed.connect(func(): ui.image_picker = null; dialog.queue_free())
	dialog.close_requested.connect(func(): ui.image_picker = null; dialog.queue_free())
	var body := VBoxContainer.new()
	body.name = "ImagePickerBody"
	dialog.add_child(body)
	var where_row := HBoxContainer.new()
	body.add_child(where_row)
	var drives := OptionButton.new()
	drives.name = "ImageDriveMenu"
	for root in _image_roots():
		drives.add_item(str(root).trim_suffix("/"))
		drives.set_item_metadata(drives.item_count - 1, str(root))
	where_row.add_child(drives)
	drives.item_selected.connect(func(i): show_image_dir(str(drives.get_item_metadata(i))))
	var up := Button.new()
	up.name = "ImageUpButton"
	up.text = "↑ 上一级"
	up.pressed.connect(image_dir_up)
	where_row.add_child(up)
	var where := LineEdit.new()
	where.name = "ImagePathEdit"
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	where.tooltip_text = "这里写文件夹路径，回车跳过去"
	where_row.add_child(where)
	where.text_submitted.connect(func(text): show_image_dir(text.strip_edges()))
	var search_box := LineEdit.new()
	search_box.name = "ImageSearch"
	search_box.placeholder_text = "在现在这一层里按名字筛"
	body.add_child(search_box)
	search_box.text_changed.connect(func(_text): fill_image_picker())
	body.add_child(ui._hint("文件夹双击进入；图片以图标列出，单击选中或双击选中并关闭。保存时按命名规则复制进卡的文件夹。"))
	var scroll := ScrollContainer.new()
	scroll.name = "ImageScroll"
	scroll.custom_minimum_size = Vector2(ui.IMAGE_PICKER_SIZE.x - 48, ui.IMAGE_PICKER_SIZE.y - 200)
	body.add_child(scroll)
	var grid := GridContainer.new()
	grid.name = "ImageGrid"
	grid.columns = ui.IMAGE_PICKER_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(grid)
	dialog.popup_centered(ui.IMAGE_PICKER_SIZE)
	dialog.size = ui.IMAGE_PICKER_SIZE
	fill_image_picker()


func _image_start_dir() -> String:
	var remembered := _remembered_image_dir()
	var remembered_dir = str(remembered.get("dir", ""))
	var remembered_ok := remembered_dir != "" and DirAccess.dir_exists_absolute(remembered_dir)
	if remembered_ok and str(remembered.get("card", "")) == str(ui.path):
		return remembered_dir
	var folder = str(ui.path).get_base_dir()
	if folder != "" and DirAccess.dir_exists_absolute(folder):
		return folder
	if remembered_ok:
		return remembered_dir
	var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pictures != "":
		return pictures
	var roots := _image_roots()
	return str(roots[0]) if not roots.is_empty() else ""


func _remembered_image_dir() -> Dictionary:
	var saved = ui.maker.global_export("last_image_dir", {})
	return saved if saved is Dictionary else {}


func _remember_image_dir(folder:String) -> void:
	if folder == "" or not DirAccess.dir_exists_absolute(folder):
		return
	var saved := _remembered_image_dir()
	if str(saved.get("dir", "")) == folder and str(saved.get("card", "")) == str(ui.path):
		return
	ui.maker.set_export("_global", "last_image_dir", {"dir": folder, "card": str(ui.path)})
	ui.maker.save_export_settings()


func _image_roots() -> Array:
	var out:Array = []
	for i in 26:
		var root := char(65 + i) + ":/"
		if DirAccess.dir_exists_absolute(root):
			out.append(root)
	if out.is_empty() and DirAccess.dir_exists_absolute("/"):
		out.append("/")
	return out


func fill_image_picker() -> void:
	if not is_instance_valid(ui.image_picker):
		return
	var grid:GridContainer = ui.image_picker.find_child("ImageGrid", true, false)
	if grid == null:
		return
	ui._clear(grid)
	var where:LineEdit = ui.image_picker.find_child("ImagePathEdit", true, false)
	if where != null:
		where.text = ui.image_dir
	var search_box:LineEdit = ui.image_picker.find_child("ImageSearch", true, false)
	var needle := search_box.text.strip_edges().to_lower() if search_box != null else ""
	var dir = DirAccess.open(ui.image_dir)
	if dir == null:
		grid.add_child(ui._hint("这个位置打不开：" + ui.image_dir + "。换个盘或点「↑ 上一级」。"))
		return
	var folders:Array = []
	var pictures:Array = []
	dir.list_dir_begin()
	var nm := dir.get_next()
	while nm != "":
		if not nm.begins_with("."):
			if dir.current_is_dir():
				folders.append(nm)
			elif ui.maker.IMAGE_EXTS.has(nm.get_extension().to_lower()):
				pictures.append(nm)
		nm = dir.get_next()
	folders.sort()
	pictures.sort()
	for folder_name in folders:
		if needle != "" and needle not in folder_name.to_lower():
			continue
		grid.add_child(_image_tile(ui.image_dir.path_join(folder_name), folder_name, true))
	for file_name in pictures:
		if needle != "" and needle not in file_name.to_lower():
			continue
		grid.add_child(_image_tile(ui.image_dir.path_join(file_name), file_name, false))
	if grid.get_child_count() == 0:
		grid.add_child(ui._hint("这一层没有图片也没有文件夹。"))


func _image_tile(full:String, shown_name:String, is_folder:bool) -> Control:
	var tile := VBoxContainer.new()
	tile.name = "ImageTile"
	tile.custom_minimum_size = Vector2(ui.IMAGE_TILE_SIZE, 0)
	var button := Button.new()
	button.name = "ImageFolderButton" if is_folder else "ImageTileButton"
	button.custom_minimum_size = Vector2(ui.IMAGE_TILE_SIZE, ui.IMAGE_TILE_SIZE)
	button.expand_icon = true
	button.tooltip_text = full + ("\n双击进入这个文件夹" if is_folder else "\n点一下就用这张图")
	if is_folder:
		button.text = "📁"
		button.add_theme_font_size_override("font_size", 48)
		button.gui_input.connect(func(event:InputEvent):
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
				show_image_dir.call_deferred(full))
	else:
		button.icon = _thumb_texture(full, Vector2i(ui.IMAGE_TILE_SIZE, ui.IMAGE_TILE_SIZE))
		button.pressed.connect(use_picked_image.bind(full), CONNECT_DEFERRED)
		button.gui_input.connect(func(event:InputEvent):
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
				use_picked_image_and_close.call_deferred(full))
	tile.add_child(button)
	var label:Label = ui._label(shown_name, 14, ui.C_TEXT)
	label.name = "ImageTileName"
	label.custom_minimum_size = Vector2(ui.IMAGE_TILE_SIZE, 0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	label.max_lines_visible = 2
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	tile.add_child(label)
	return tile


func show_image_dir(target:String) -> void:
	var folder := target.strip_edges()
	if folder == "" or not DirAccess.dir_exists_absolute(folder):
		ui._set_status("没有这个位置：" + target)
		return
	ui.image_dir = folder
	_remember_image_dir(folder)
	fill_image_picker()


func image_dir_up() -> void:
	var folder = ui.image_dir.trim_suffix("/")
	var parent = folder.get_base_dir()
	if parent == "" or parent == folder:
		return
	show_image_dir(parent)


func use_picked_image(source:String) -> void:
	image_chosen(source)
	fill_image_picker()


func use_picked_image_and_close(source:String) -> void:
	if not is_instance_valid(ui.image_picker):
		return
	image_chosen(source)
	var dialog = ui.image_picker
	ui.image_picker = null
	dialog.hide()
	dialog.queue_free()


func _thumb_texture(image:String, sz:Vector2i) -> Texture2D:
	var img := Image.new()
	if img.load(image) != OK:
		return null
	if img.get_width() > sz.x or img.get_height() > sz.y:
		var scale := minf(float(sz.x) / float(img.get_width()), float(sz.y) / float(img.get_height()))
		img.resize(maxi(1, int(img.get_width() * scale)), maxi(1, int(img.get_height() * scale)), Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(img)


func image_chosen(source:String) -> void:
	var at = ui.subpage.path_to(ui.data, ui.image_target.obj, [])
	var slot_parts:Array = [ui.card_kind]
	if at is Array:
		for p in at:
			slot_parts.append(str(p))
	slot_parts.append(str(ui.image_target.key))
	var slot_tag := "_".join(PackedStringArray(slot_parts))
	var copied = ui.maker.copy_image(source, ui.PENDING_IMAGES, slot_tag)
	if not copied.get("ok", false):
		ui._set_status(str(copied.get("error", "选图失败")))
		return
	_remember_image_dir(source.get_base_dir())
	ui.image_target.obj[ui.image_target.key] = str(copied.path)
	var zoom = str(ui.image_target.get("zoom", ""))
	if zoom != "" and str(ui.image_target.obj.get(zoom, "")) == "":
		var def_zoom:String = ui.maker.default_zoom_for(str(ui.image_target.key), ui.subpage.effective_card_kind())
		ui.image_target.obj[zoom] = def_zoom
		ui._set_status("已选图，放大方式默认按「" + def_zoom + "」处理")
	else:
		ui._set_status("已选图")
	ui._changed()
	ui.call_deferred("_paint_card")
