extends HBoxContainer

const Images = preload("res://scripts/system/map_images.gd")
const LAYERS := {"background_img":"全屏背景", "board_img":"版图"}
var editor
var picker := FileDialog.new()
var selected := ""
var pending := {}
var views := {}

func setup(page) -> void:
	editor = page
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 16)
	for key in LAYERS:
		var panel = page.form.panel(self)
		var bar = page.form.row(panel)
		page.form.title(bar, LAYERS[key]).size_flags_horizontal = SIZE_EXPAND_FILL
		page.form.button(bar, "Pick_" + key, "选择图片…", _pick.bind(key), true)
		var clear_button = page.form.button(bar, "Clear_" + key, "清除", _clear.bind(key))
		var preview := TextureRect.new()
		preview.name = "Preview_" + key
		preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview.size_flags_vertical = SIZE_EXPAND_FILL
		panel.add_child(preview)
		var caption = page.ui.widgets.hint("")
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		panel.add_child(caption)
		views[key] = {"preview":preview, "caption":caption, "clear_button":clear_button}
	picker.name = "MapImagePicker"
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.filters = PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp ; 图片"])
	picker.file_selected.connect(_choose)
	add_child(picker)

func reset() -> void:
	pending.clear()
	for view in views.values(): view.preview.texture = null
	if visible: display()

func display() -> void:
	for key in LAYERS:
		var relative: String = editor.data.get(key, "")
		var view: Dictionary = views[key]
		view.clear_button.disabled = relative.is_empty() and not pending.has(key)
		if pending.has(key):
			view.preview.texture = pending[key].texture
			view.caption.text = pending[key].file.get_file() + "  ·  保存地图时复制图片"
			continue
		view.preview.texture = null
		view.caption.text = "使用默认" + LAYERS[key]
		if relative.is_empty(): continue
		var file := Images.resolve_from(editor.path.get_base_dir(), relative)
		if not file.is_empty():
			view.preview.texture = _texture(file)
		view.caption.text = relative if view.preview.texture else "图片不可用，将使用默认图  ·  " + relative

func _pick(key: String) -> void:
	selected = key
	picker.title = "选择" + LAYERS[key]
	if not editor.path.is_empty(): picker.current_dir = ProjectSettings.globalize_path(editor.path.get_base_dir())
	picker.popup_centered_ratio(0.76)

func _clear(key: String) -> void:
	pending.erase(key)
	editor.data.erase(key)
	editor._changed()
	display()

func _texture(file: String) -> Texture2D:
	var image := Image.new()
	if image.load(ProjectSettings.globalize_path(file)) != OK: return null
	return ImageTexture.create_from_image(image)

func _image_error(file: String) -> String:
	var handle := FileAccess.open(file, FileAccess.READ)
	if not handle or handle.get_length() == 0: return "图片不存在或无法读取，请重新选择。"
	var limit := MatchContentCache.new().max_file_bytes
	if handle.get_length() > limit: return "图片超过联机同步上限（%d MiB），请压缩后重试。" % (limit >> 20)
	return ""

func _choose(file: String) -> void:
	var issue := _image_error(file)
	if not issue.is_empty():
		editor._message(issue, true)
		return
	var texture := _texture(file)
	if not texture or not Images.valid_path("images/" + file.get_file()):
		editor._message("无法使用该图片，请检查格式和文件名。", true)
		return
	pending[selected] = {"file":file, "texture":texture}
	editor._changed()
	display()

# 另存至其他目录时也携带原图。复制成功前保留当前编辑内容。
func prepare(target: String) -> Dictionary:
	var payload: Dictionary = editor.data.duplicate()
	var folder := ProjectSettings.globalize_path(target.get_base_dir())
	var original := ProjectSettings.globalize_path(editor.path.get_base_dir())
	for key in LAYERS:
		var relative: String = payload.get(key, "")
		var source: String
		if pending.has(key): source = pending[key].file
		elif folder != original and not relative.is_empty(): source = Images.resolve_from(original, relative)
		else: continue
		var issue := _image_error(source)
		if not issue.is_empty(): return {"ok":false, "error":LAYERS[key] + " · " + issue}
		if source.begins_with(folder + "/") and not Images.resolve_from(folder, source.trim_prefix(folder + "/")).is_empty():
			payload[key] = source.trim_prefix(folder + "/")
			continue
		var directory := DirAccess.open(folder)
		if directory and directory.is_link("images"):
			return {"ok":false, "error":"图片目录不能是符号链接。"}
		var copied: Dictionary = editor.ui.maker.copy_image(source, folder.path_join("images"))
		if not copied.ok: return copied
		payload[key] = "images/" + copied.file_name
	return {"ok":true, "data":payload}
