class_name AboutDialog
extends CanvasLayer

## 主菜单「关于」界面：与主菜单一脉相承的冷调深蓝全屏通透叠加层。
## 除「检查更新」功能条保持左文右按钮外，其余内容全部居中并严格对齐中轴线。
## 元数据来自 AboutInfo，样式工厂在 about_dialog_style.gd，更新检测委托给 UpdateChecker。

signal closed()

const LAYER_ORDER := 130
const CONTENT_WIDTH := 760.0
const AboutInfoScript := preload("res://scripts/main_menu/about_info.gd")
const Style := preload("res://scripts/main_menu/about_dialog_style.gd")
const UpdateCheckerScript := preload("res://scripts/main_menu/update_checker.gd")

var _root: Control
var _panel: Control
var _checker: Node
var _check_btn: Button
var _open_link_btn: Button
var _copy_btn: Button
var _update_status_lbl: Label
var _update_notes_lbl: Label
var _target_url: String = AboutInfoScript.GITHUB_RELEASES_PAGE
var _closing := false
var _closed_emitted := false
var _host_ref: WeakRef = null
var _cn_font: Font
var _latin_font: Font
var _shade_close_sfx: String = SfxIds.UI_BACK_SFX


static func open(host: Node, shade_close_sfx: String = SfxIds.UI_BACK_SFX) -> CanvasLayer:
	if host == null or not is_instance_valid(host):
		return null
	var tree := host.get_tree()
	if tree == null or tree.root == null:
		return null
	var self_script: Script = load("res://scripts/main_menu/about_dialog.gd") as Script
	for child in tree.root.get_children():
		if child.get_script() == self_script and not child._closing:
			child._host_ref = weakref(host)
			child._shade_close_sfx = shade_close_sfx
			return child as CanvasLayer
	var dialog: CanvasLayer = self_script.new()
	dialog._host_ref = weakref(host)
	dialog._shade_close_sfx = shade_close_sfx
	tree.root.add_child(dialog)
	return dialog


func _ready() -> void:
	name = "AboutDialog"
	layer = LAYER_ORDER
	process_mode = Node.PROCESS_MODE_ALWAYS
	if get_parent() != null:
		get_parent().move_child(self, -1)
	_checker = UpdateCheckerScript.new()
	_checker.name = "UpdateChecker"
	_checker.check_finished.connect(_on_update_check_finished)
	add_child(_checker)
	var fonts: Dictionary = Style.load_fonts()
	_cn_font = fonts["cn"]
	_latin_font = fonts["latin"]
	_build_ui()
	_play_open_anim()


func _process(_delta: float) -> void:
	if _closing or _host_ref == null:
		return
	var host := _host_ref.get_ref() as Node
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		_closing = true
		_emit_closed_once()
		queue_free()


func _exit_tree() -> void:
	if _checker != null:
		_checker.cancel()
	_emit_closed_once()


func _emit_closed_once() -> void:
	if _closed_emitted:
		return
	_closed_emitted = true
	closed.emit()


func _input(event: InputEvent) -> void:
	if _closing:
		return
	if event is InputEventKey and event.is_pressed() and not event.is_echo():
		if event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_play_sfx(SfxIds.UI_BACK_SFX)
			dismiss()


func _unhandled_input(event: InputEvent) -> void:
	if _closing:
		return
	if event is InputEventKey:
		get_viewport().set_input_as_handled()


func dismiss() -> void:
	if _closing:
		return
	_closing = true
	if _checker != null:
		_checker.cancel()
	_emit_closed_once()
	if DisplayServer.get_name() == "headless" or _root == null:
		queue_free()
		return
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.18)
	tw.tween_callback(queue_free)


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var shade := TextureRect.new()
	shade.name = "Shade"
	var bg_grad := Gradient.new()
	bg_grad.offsets = PackedFloat32Array([0.0, 1.0])
	bg_grad.colors = PackedColorArray([Style.C_SHADE_TOP, Style.C_SHADE_BOTTOM])
	var bg_tex := GradientTexture2D.new()
	bg_tex.gradient = bg_grad
	bg_tex.fill_from = Vector2(0.5, 0.0)
	bg_tex.fill_to = Vector2(0.5, 1.0)
	shade.texture = bg_tex
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	shade.gui_input.connect(_on_shade_gui_input)
	_root.add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(CONTENT_WIDTH, 0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty_style := StyleBoxEmpty.new()
	empty_style.content_margin_left = 24
	empty_style.content_margin_right = 24
	empty_style.content_margin_top = 20
	empty_style.content_margin_bottom = 20
	_panel.add_theme_stylebox_override("panel", empty_style)
	center.add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 28)
	_panel.add_child(vbox)

	_build_header(vbox)
	_build_update_bar(vbox)
	_build_credits_section(vbox)
	_build_contact_section(vbox)
	_build_legal_section(vbox)
	_build_footer(vbox)


func _build_header(parent: VBoxContainer) -> void:
	var header := VBoxContainer.new()
	header.alignment = BoxContainer.ALIGNMENT_CENTER
	header.add_theme_constant_override("separation", 10)
	parent.add_child(header)

	var cn_lbl := Style.make_centered_spaced_text("关于", 46, Style.C_TEXT, _cn_font, 16)
	cn_lbl.name = "AboutTitle"
	header.add_child(cn_lbl)

	var en_lbl := Style.make_centered_spaced_label("FATE  DOMINATION", 15, Style.C_GOLD, _latin_font, 8, 2)
	en_lbl.name = "AboutSubtitle"
	header.add_child(en_lbl)

	var rule_wrap := CenterContainer.new()
	header.add_child(rule_wrap)
	var rule := Style.make_gold_rule(0.65, 1.0)
	rule.custom_minimum_size = Vector2(360, 1)
	rule_wrap.add_child(rule)

	var ver_wrap := Style.make_centered_spaced_label(AboutInfoScript.get_version_label(), 15, Style.C_DIM, _cn_font, 3)
	ver_wrap.name = "VersionRow"
	(ver_wrap.get_child(0) as Label).name = "VersionLabel"
	header.add_child(ver_wrap)


## 检查更新条：保持左文右按钮，不居中；仅上下细线与极淡底色
func _build_update_bar(parent: VBoxContainer) -> void:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Style.C_UPDATE_BAR
	sb.border_color = Color(Style.C_GOLD, 0.28)
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	card.add_theme_stylebox_override("panel", sb)
	parent.add_child(card)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)

	var row := HBoxContainer.new()
	row.name = "UpdateRow"
	row.add_theme_constant_override("separation", 16)
	box.add_child(row)

	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 3)
	row.add_child(text_col)

	text_col.add_child(Style.make_label("版本更新", 15, Style.C_TEXT, _cn_font, 3))

	_update_status_lbl = Style.make_label("查询 GitHub Releases 是否有新版本", 13, Style.C_DIM, _cn_font, 1)
	_update_status_lbl.name = "UpdateStatusLabel"
	_update_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_col.add_child(_update_status_lbl)

	_open_link_btn = Style.make_ghost_button("打开发布页", false, _cn_font)
	_open_link_btn.name = "BtnOpenRelease"
	_open_link_btn.custom_minimum_size = Vector2(104, 34)
	_open_link_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_open_link_btn.add_theme_font_size_override("font_size", 14)
	_open_link_btn.set_meta(&"sfx_id", SfxIds.UI_CONFIRM_SFX)
	_open_link_btn.visible = false
	_open_link_btn.pressed.connect(_on_open_release_pressed)
	row.add_child(_open_link_btn)

	_check_btn = Style.make_ghost_button("检查更新", true, _cn_font)
	_check_btn.name = "BtnCheckUpdate"
	_check_btn.custom_minimum_size = Vector2(112, 36)
	_check_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_check_btn.set_meta(&"sfx_id", SfxIds.UI_CONFIRM_SFX)
	_check_btn.pressed.connect(_on_check_update_pressed)
	row.add_child(_check_btn)

	_update_notes_lbl = Style.make_label("", 13, Style.C_DIM, _cn_font, 1)
	_update_notes_lbl.name = "UpdateNotesLabel"
	_update_notes_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_update_notes_lbl.visible = false
	box.add_child(_update_notes_lbl)


func _build_credits_section(parent: VBoxContainer) -> void:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 12)
	parent.add_child(section)

	section.add_child(Style.make_section_heading("制作团队", _cn_font))

	var wrap := CenterContainer.new()
	section.add_child(wrap)

	var grid := GridContainer.new()
	grid.name = "CreditsGrid"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 10)
	wrap.add_child(grid)

	for entry in AboutInfoScript.CREDITS:
		var role_row := Style.make_spaced_text(str(entry["role"]), 15, Style.C_MUTED, _cn_font, 3, BoxContainer.ALIGNMENT_END)
		role_row.custom_minimum_size = Vector2(220, 0)
		grid.add_child(role_row)
		var name_row := Style.make_spaced_text(str(entry["name"]), 18, Style.C_TEXT, _cn_font, 3, BoxContainer.ALIGNMENT_BEGIN)
		name_row.custom_minimum_size = Vector2(220, 0)
		grid.add_child(name_row)


func _build_contact_section(parent: VBoxContainer) -> void:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 10)
	parent.add_child(section)

	section.add_child(Style.make_section_heading("联系信息", _cn_font))

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	section.add_child(row)

	row.add_child(Style.make_label("QQ 邮箱", 15, Style.C_MUTED, _cn_font, 2))
	row.add_child(Style.make_label(AboutInfoScript.CONTACT_EMAIL, 16, Style.C_TEXT, _cn_font, 1))

	_copy_btn = Style.make_ghost_button("复制", false, _cn_font)
	_copy_btn.name = "BtnCopyEmail"
	_copy_btn.custom_minimum_size = Vector2(68, 28)
	_copy_btn.add_theme_font_size_override("font_size", 13)
	_copy_btn.set_meta(&"sfx_id", SfxIds.UI_CLICK)
	_copy_btn.pressed.connect(_on_copy_email_pressed)
	row.add_child(_copy_btn)


func _build_legal_section(parent: VBoxContainer) -> void:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 10)
	parent.add_child(section)

	var rule_wrap := CenterContainer.new()
	section.add_child(rule_wrap)
	var sep := Style.make_gold_rule(0.32, 1.0)
	sep.custom_minimum_size = Vector2(460, 1)
	rule_wrap.add_child(sep)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 2)
	section.add_child(spacer)

	section.add_child(Style.make_section_heading("声明与许可", _cn_font))

	var disclaimer := Style.make_label(AboutInfoScript.DISCLAIMER, 13, Style.C_DIM, _cn_font, 1, HORIZONTAL_ALIGNMENT_CENTER)
	disclaimer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(disclaimer)

	var lic_box := VBoxContainer.new()
	lic_box.add_theme_constant_override("separation", 4)
	section.add_child(lic_box)
	var half := int(ceil(AboutInfoScript.LICENSES.size() / 2.0))
	for row_idx in [0, half]:
		var parts: PackedStringArray = []
		for i in range(row_idx, mini(row_idx + half, AboutInfoScript.LICENSES.size())):
			var item: Dictionary = AboutInfoScript.LICENSES[i]
			parts.append("%s · %s" % [item["name"], item["license"]])
		lic_box.add_child(Style.make_label("    /    ".join(parts), 12, Style.C_MUTED, _cn_font, 1, HORIZONTAL_ALIGNMENT_CENTER))


func _build_footer(parent: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(row)

	var close_btn := Style.make_text_button("返回", _cn_font)
	close_btn.name = "BtnCloseAbout"
	close_btn.custom_minimum_size = Vector2(140, 44)
	close_btn.set_meta(&"sfx_id", SfxIds.UI_CONFIRM_SFX)
	close_btn.pressed.connect(dismiss)
	row.add_child(close_btn)


func _on_check_update_pressed() -> void:
	if _checker == null or _checker.is_checking():
		return
	_check_btn.disabled = true
	_check_btn.text = "检查中…"
	_open_link_btn.visible = false
	_update_notes_lbl.visible = false
	_update_status_lbl.add_theme_color_override("font_color", Style.C_GOLD)
	_update_status_lbl.text = "正在连接 GitHub Releases…"
	_checker.check_latest()


func _on_update_check_finished(result: Dictionary) -> void:
	if _closing:
		return
	_check_btn.disabled = false
	_check_btn.text = "检查更新"
	_target_url = str(result.get("url", AboutInfoScript.GITHUB_RELEASES_PAGE))
	var status := str(result.get("status", "error"))
	match status:
		"update_available":
			_update_status_lbl.add_theme_color_override("font_color", Style.C_GOLD)
			var pub := str(result.get("published_at", ""))
			var pub_suffix := ("（%s）" % pub) if not pub.is_empty() else ""
			_update_status_lbl.text = "发现新版本 %s%s，当前为 v%s" % [
				result.get("latest_version", ""), pub_suffix, result.get("current_version", "")
			]
			var notes := str(result.get("notes", ""))
			if not notes.is_empty():
				_update_notes_lbl.text = notes
				_update_notes_lbl.visible = true
			_open_link_btn.text = "前往下载"
			_open_link_btn.visible = true
		"up_to_date":
			_update_status_lbl.add_theme_color_override("font_color", Style.C_OK)
			_update_status_lbl.text = "当前已是最新版本（%s）" % result.get("latest_version", "")
			_open_link_btn.text = "打开发布页"
			_open_link_btn.visible = true
		"no_release":
			_update_status_lbl.add_theme_color_override("font_color", Style.C_DIM)
			_update_status_lbl.text = str(result.get("message", "仓库暂无正式发布的版本"))
			_open_link_btn.text = "打开仓库"
			_open_link_btn.visible = true
		_:
			_update_status_lbl.add_theme_color_override("font_color", Style.C_WARN)
			_update_status_lbl.text = str(result.get("message", "检查更新失败"))
			_open_link_btn.text = "打开发布页"
			_open_link_btn.visible = true


func _on_open_release_pressed() -> void:
	if not _target_url.is_empty():
		OS.shell_open(_target_url)


func _on_copy_email_pressed() -> void:
	DisplayServer.clipboard_set(AboutInfoScript.CONTACT_EMAIL)
	_copy_btn.text = "已复制"
	var timer := get_tree().create_timer(1.5)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(_copy_btn):
			_copy_btn.text = "复制"
	)


func _on_shade_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		_play_sfx(_shade_close_sfx)
		dismiss()


func _play_open_anim() -> void:
	if DisplayServer.get_name() == "headless" or _root == null:
		return
	_root.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 1.0, 0.22)


func _play_sfx(sfx_id: String) -> void:
	var mgr := get_tree().root.get_node_or_null("SfxManager") if is_inside_tree() else null
	if mgr != null and mgr.has_method("play"):
		mgr.call("play", sfx_id)
