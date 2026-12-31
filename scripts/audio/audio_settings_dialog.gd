class_name AudioSettingsDialog
extends CanvasLayer

## 可复用音频设置弹窗（高优先级独立 CanvasLayer，主菜单 SETTINGS 与战板暂停菜单共用）。
## 直接驱动 SfxManager 持久化 AudioSettings 与 AudioServer 总线，不耦合具体业务场景。

signal closed()

const LAYER_ORDER := 130
const LATIN_FONT_PATH := "res://assets/fonts/BodoniModa-Variable.ttf"
const CN_FONT_PATH := "res://assets/fonts/JiangChengJianRenHei.ttf"

const C_BG := Color(0.06, 0.07, 0.10, 0.96)
const C_SHADE := Color(0.02, 0.03, 0.05, 0.72)
const C_BORDER := Color(0.84, 0.70, 0.42, 0.85)
const C_TEXT := Color(0.98, 0.96, 0.90, 1.0)
const C_GOLD := Color(0.95, 0.83, 0.56, 1.0)
const C_DIM := Color(0.76, 0.74, 0.69, 0.85)
const C_BTN_BG := Color(0.14, 0.16, 0.22, 0.95)
const C_BTN_HOVER := Color(0.22, 0.24, 0.31, 0.98)
const C_BTN_PRIMARY := Color(0.42, 0.31, 0.15, 0.96)
const C_BTN_PRIMARY_HOVER := Color(0.54, 0.40, 0.19, 1.0)

var _root: Control
var _panel: PanelContainer
var _master_slider: HSlider
var _master_value: Label
var _bgm_slider: HSlider
var _bgm_value: Label
var _sfx_slider: HSlider
var _sfx_value: Label
var _mute_toggle: CheckButton
var _replay_sfx_toggle: CheckButton
var _syncing := false
var _closing := false
var _closed_emitted := false
var _host_ref: WeakRef = null
var _cn_font: Font
var _latin_font: Font
var _shade_close_sfx: String = SfxIds.UI_BACK_SFX


static func open(host: Node, shade_close_sfx: String = SfxIds.UI_BACK_SFX) -> AudioSettingsDialog:
	if host == null or not is_instance_valid(host):
		return null
	var tree := host.get_tree()
	if tree == null or tree.root == null:
		return null
	for child in tree.root.get_children():
		if child is AudioSettingsDialog and not child._closing:
			child._host_ref = weakref(host)
			child._shade_close_sfx = shade_close_sfx
			return child as AudioSettingsDialog
	var dialog := AudioSettingsDialog.new()
	dialog._host_ref = weakref(host)
	dialog._shade_close_sfx = shade_close_sfx
	tree.root.add_child(dialog)
	return dialog


## 在战板暂停菜单插入设置入口并适配面板高度。
static func attach_to_pause_menu(pause_menu: Control) -> Button:
	if pause_menu == null or not is_instance_valid(pause_menu):
		return null
	var box := pause_menu.get_node_or_null("Box") as VBoxContainer
	if box == null:
		return null
	var existing := box.get_node_or_null("BtnAudioSettings") as Button
	if existing != null:
		return existing
	var btn := Button.new()
	btn.name = "BtnAudioSettings"
	btn.text = "设置"
	btn.custom_minimum_size = Vector2(0, 44)
	btn.theme_type_variation = &"GhostButton"
	var ref_btn := box.get_node_or_null("BtnMainMenu") as Button
	if ref_btn != null:
		var ref_font := ref_btn.get_theme_font("font")
		if ref_font != null:
			btn.add_theme_font_override("font", ref_font)
		var ref_size := ref_btn.get_theme_font_size("font_size")
		if ref_size > 0:
			btn.add_theme_font_size_override("font_size", ref_size)
	box.add_child(btn)
	_place_and_resize_pause_menu(pause_menu, box, btn)
	btn.pressed.connect(func() -> void:
		AudioSettingsDialog.open(pause_menu)
	)
	pause_menu.visibility_changed.connect(_on_pause_menu_visibility_changed.bind(pause_menu))
	box.minimum_size_changed.connect(_on_pause_menu_visibility_changed.bind(pause_menu))
	return btn


static func _on_pause_menu_visibility_changed(pause_menu: Control) -> void:
	if not is_instance_valid(pause_menu) or not pause_menu.visible:
		return
	var box := pause_menu.get_node_or_null("Box") as VBoxContainer
	var btn := box.get_node_or_null("BtnAudioSettings") as Button if box != null else null
	if box != null and btn != null:
		_place_and_resize_pause_menu(pause_menu, box, btn)


static func _place_and_resize_pause_menu(pause_menu: Control, box: VBoxContainer, btn: Button) -> void:
	# 永远放在 BtnResume 正下方，不打乱 battle_save_exit 对后续按钮的排序。
	var resume_btn := box.get_node_or_null("BtnResume")
	if resume_btn != null:
		var target_idx := mini(resume_btn.get_index() + 1, box.get_child_count() - 1)
		if btn.get_index() != target_idx:
			box.move_child(btn, target_idx)
	var needed_h := box.get_combined_minimum_size().y + 48.0
	if not is_equal_approx(needed_h, pause_menu.size.y):
		var center_y := pause_menu.position.y + pause_menu.size.y * 0.5
		pause_menu.size.y = needed_h
		var vp := pause_menu.get_viewport_rect().size
		if vp.y > 0.0:
			pause_menu.position.y = clampf(center_y - needed_h * 0.5, 40.0, maxf(40.0, vp.y - needed_h - 40.0))


func _ready() -> void:
	name = "AudioSettingsDialog"
	layer = LAYER_ORDER
	process_mode = Node.PROCESS_MODE_ALWAYS
	if get_parent() != null:
		get_parent().move_child(self, -1)
	_load_fonts()
	_build_ui()
	_sync_from_manager()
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
	_emit_closed_once()
	if DisplayServer.get_name() == "headless" or _root == null:
		queue_free()
		return
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.14)
	tw.tween_callback(queue_free)


func _load_fonts() -> void:
	if ResourceLoader.exists(CN_FONT_PATH):
		_cn_font = load(CN_FONT_PATH) as Font
	if ResourceLoader.exists(LATIN_FONT_PATH):
		_latin_font = load(LATIN_FONT_PATH) as Font


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var shade := ColorRect.new()
	shade.name = "Shade"
	shade.color = C_SHADE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.gui_input.connect(_on_shade_gui_input)
	_root.add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(620, 440)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = C_BG
	panel_style.border_color = C_BORDER
	panel_style.set_border_width_all(2)
	panel_style.set_corner_radius_all(8)
	panel_style.shadow_color = Color(0.0, 0.0, 0.0, 0.65)
	panel_style.shadow_size = 24
	_panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 34)
	margin.add_theme_constant_override("margin_right", 34)
	margin.add_theme_constant_override("margin_top", 28)
	margin.add_theme_constant_override("margin_bottom", 26)
	_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 16)
	margin.add_child(vbox)

	# 头部标题
	var top := HBoxContainer.new()
	vbox.add_child(top)
	var header := VBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", 2)
	top.add_child(header)
	header.add_child(_make_label("AUDIO SETTINGS", 13, C_GOLD, _latin_font))
	header.add_child(_make_label("音频设置", 28, C_TEXT, _cn_font))
	var close_btn := _make_button("完成", true)
	close_btn.name = "BtnCloseAudio"
	close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_btn.set_meta(&"sfx_id", SfxIds.UI_CONFIRM_SFX)
	close_btn.pressed.connect(dismiss)
	top.add_child(close_btn)

	var sep := ColorRect.new()
	sep.color = Color(C_GOLD, 0.45)
	sep.custom_minimum_size = Vector2(0, 1)
	vbox.add_child(sep)

	# 三条主音量滑条
	var m_row := _build_slider_row("总音量", "MASTER", false)
	_master_slider = m_row["slider"]
	_master_value = m_row["value"]
	_master_slider.value_changed.connect(_on_master_changed)
	vbox.add_child(m_row["row"])

	var b_row := _build_slider_row("背景音乐", "BGM", false)
	_bgm_slider = b_row["slider"]
	_bgm_value = b_row["value"]
	_bgm_slider.value_changed.connect(_on_bgm_changed)
	vbox.add_child(b_row["row"])

	var s_row := _build_slider_row("游戏音效", "SFX", true)
	_sfx_slider = s_row["slider"]
	_sfx_value = s_row["value"]
	_sfx_slider.value_changed.connect(_on_sfx_changed)
	_sfx_slider.drag_ended.connect(_on_sfx_drag_ended)
	vbox.add_child(s_row["row"])

	var sep2 := ColorRect.new()
	sep2.color = Color(C_GOLD, 0.25)
	sep2.custom_minimum_size = Vector2(0, 1)
	vbox.add_child(sep2)

	# 开关项
	_mute_toggle = _build_toggle_row(vbox, "全部静音", "临时关闭所有背景音乐与音效")
	_mute_toggle.toggled.connect(_on_mute_toggled)

	_replay_sfx_toggle = _build_toggle_row(vbox, "回放音效", "在对局回看模式（1x 常规倍速）中播放音效")
	_replay_sfx_toggle.toggled.connect(_on_replay_sfx_toggled)

	# 底部按钮栏
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size = Vector2(0, 8)
	vbox.add_child(spacer)

	var btn_bar := HBoxContainer.new()
	btn_bar.alignment = BoxContainer.ALIGNMENT_END
	btn_bar.add_theme_constant_override("separation", 14)
	vbox.add_child(btn_bar)

	var reset_btn := _make_button("恢复默认", false)
	reset_btn.name = "BtnResetAudio"
	reset_btn.set_meta(&"sfx_id", SfxIds.UI_CONFIRM_SFX)
	reset_btn.pressed.connect(_on_reset_pressed)
	btn_bar.add_child(reset_btn)


func _build_slider_row(cn_title: String, en_tag: String, with_preview: bool) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)

	var title_box := VBoxContainer.new()
	title_box.custom_minimum_size = Vector2(118, 0)
	title_box.add_theme_constant_override("separation", 0)
	title_box.add_child(_make_label(cn_title, 18, C_TEXT, _cn_font))
	title_box.add_child(_make_label(en_tag, 11, C_DIM, _latin_font))
	row.add_child(title_box)

	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(220, 28)
	row.add_child(slider)

	var val_lbl := _make_label("100%", 17, C_GOLD, _latin_font)
	val_lbl.custom_minimum_size = Vector2(56, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(val_lbl)

	if with_preview:
		var preview_btn := _make_button("试听", false)
		preview_btn.name = "BtnPreviewSfx"
		preview_btn.custom_minimum_size = Vector2(74, 34)
		preview_btn.set_meta(&"sfx_id", "none")
		preview_btn.pressed.connect(_on_preview_sfx_pressed)
		row.add_child(preview_btn)
	else:
		var pad := Control.new()
		pad.custom_minimum_size = Vector2(74, 0)
		row.add_child(pad)

	return {"row": row, "slider": slider, "value": val_lbl}


func _build_toggle_row(parent: VBoxContainer, title: String, subtitle: String) -> CheckButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 1)
	text_col.add_child(_make_label(title, 17, C_TEXT, _cn_font))
	text_col.add_child(_make_label(subtitle, 13, C_DIM, _cn_font))
	row.add_child(text_col)

	var toggle := CheckButton.new()
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.set_meta(&"sfx_id", SfxIds.UI_CONFIRM_SFX)
	row.add_child(toggle)
	return toggle


func _make_label(text: String, font_size: int, color: Color, font: Font) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	if font != null:
		lbl.add_theme_font_override("font", font)
	return lbl


func _make_button(text: String, primary: bool) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(118, 40)
	btn.focus_mode = Control.FOCUS_NONE
	if _cn_font != null:
		btn.add_theme_font_override("font", _cn_font)
	btn.add_theme_font_size_override("font_size", 16)
	btn.add_theme_color_override("font_color", C_TEXT)
	btn.add_theme_color_override("font_hover_color", C_GOLD)
	btn.add_theme_stylebox_override("normal", _btn_style(C_BTN_PRIMARY if primary else C_BTN_BG, C_GOLD if primary else Color(C_BORDER, 0.55)))
	btn.add_theme_stylebox_override("hover", _btn_style(C_BTN_PRIMARY_HOVER if primary else C_BTN_HOVER, C_GOLD))
	btn.add_theme_stylebox_override("pressed", _btn_style(C_BTN_PRIMARY if primary else C_BTN_BG, C_TEXT))
	return btn


func _btn_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


func _sync_from_manager() -> void:
	var mgr := _sfx_manager()
	if mgr == null:
		return
	var s: AudioSettings = mgr.get_audio_settings()
	if s == null:
		return
	_syncing = true
	_master_slider.value = roundf(s.master_volume * 100.0)
	_bgm_slider.value = roundf(s.bgm_volume * 100.0)
	_sfx_slider.value = roundf(s.sfx_volume * 100.0)
	_mute_toggle.button_pressed = s.muted
	_replay_sfx_toggle.button_pressed = s.replay_sfx_enabled
	_update_value_labels()
	_syncing = false


func _update_value_labels() -> void:
	_master_value.text = "%d%%" % int(round(_master_slider.value))
	_bgm_value.text = "%d%%" % int(round(_bgm_slider.value))
	_sfx_value.text = "%d%%" % int(round(_sfx_slider.value))


func _on_master_changed(val: float) -> void:
	_update_value_labels()
	if _syncing:
		return
	var mgr := _sfx_manager()
	if mgr != null:
		mgr.set_master_volume(val / 100.0)


func _on_bgm_changed(val: float) -> void:
	_update_value_labels()
	if _syncing:
		return
	var mgr := _sfx_manager()
	if mgr != null:
		mgr.set_bgm_volume(val / 100.0)


func _on_sfx_changed(val: float) -> void:
	_update_value_labels()
	if _syncing:
		return
	var mgr := _sfx_manager()
	if mgr != null:
		mgr.set_sfx_volume(val / 100.0)


func _on_sfx_drag_ended(value_changed: bool) -> void:
	if value_changed and not _syncing:
		_play_sfx(SfxIds.UI_CLICK)


func _on_preview_sfx_pressed() -> void:
	_play_sfx(SfxIds.UI_NOTIFY, {"ignore_cooldown": true})


func _on_mute_toggled(pressed: bool) -> void:
	if _syncing:
		return
	var mgr := _sfx_manager()
	if mgr != null:
		mgr.set_muted(pressed)


func _on_replay_sfx_toggled(pressed: bool) -> void:
	if _syncing:
		return
	var mgr := _sfx_manager()
	if mgr != null:
		mgr.set_replay_sfx_enabled(pressed)


func _on_reset_pressed() -> void:
	var mgr := _sfx_manager()
	if mgr == null:
		return
	mgr.set_muted(false)
	mgr.set_master_volume(AudioSettings.DEFAULT_MASTER)
	mgr.set_bgm_volume(AudioSettings.DEFAULT_BGM)
	mgr.set_sfx_volume(AudioSettings.DEFAULT_SFX)
	mgr.set_replay_sfx_enabled(true)
	_sync_from_manager()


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
	tw.tween_property(_root, "modulate:a", 1.0, 0.16)


func _sfx_manager() -> Node:
	if not is_inside_tree():
		return null
	return get_tree().root.get_node_or_null("SfxManager")


func _play_sfx(sfx_id: String, overrides: Dictionary = {}) -> void:
	var mgr := _sfx_manager()
	if mgr != null and mgr.has_method("play"):
		mgr.call("play", sfx_id, overrides)
