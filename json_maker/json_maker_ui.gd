extends Control

## 卡牌编辑器门面，具体功能见 json_maker/ui/。

const Maker := preload("res://json_maker/json_maker.gd")
const Codec := preload("res://json_maker/json_codec.gd")
const AiPromptPanel := preload("res://json_maker/ui/ai_prompt_panel.gd")

const FIELD_EDITORS := {
	"dict": preload("res://json_maker/fields/dict_field.gd"),
	"faces": preload("res://json_maker/fields/faces_field.gd"),
	"range": preload("res://json_maker/fields/range_field.gd"),
	"requirements": preload("res://json_maker/fields/requirements_field.gd"),
	"select_cards": preload("res://json_maker/fields/select_cards_field.gd"),
	"select_location": preload("res://json_maker/fields/select_location_field.gd"),
	"select_players": preload("res://json_maker/fields/select_players_field.gd"),
	"zoom_kind": preload("res://json_maker/fields/zoom_kind_field.gd"),
	"requires": preload("res://json_maker/fields/requires_field.gd"),
	"keywords": preload("res://json_maker/fields/keywords_field.gd"),
}

const C_BG := Color("#161513")
const C_PANEL := Color("#23211E")
const C_CARD := Color("#2E2B26")
const C_GOLD := Color("#C9A45C")
const C_GOLD2 := Color("#F0D99B")
const C_GOLD3 := Color("#5A4929")
const C_TEXT := Color("#F2EADF")
const C_DIM := Color("#C2B8A6")
const C_DIM2 := Color("#A89E8E")
const C_OK := Color("#5CB874")
const C_WARN := Color("#E5B45B")
const C_BLOOD := Color("#8B2635")
const C_BLOOD2 := Color("#D94858")
const SLOT_FILL := Color(0.06, 0.06, 0.08, 0.72)
const SLOT_FILL_SOFT := Color(0.06, 0.06, 0.08, 0.32)
const VAR_COLOR := Color("#77602C")
const LOOP_ITEM_COLOR := Color("#2C7752")
const HINT := C_DIM
const LAYOUT_PATH := "user://json_maker_layout.cfg"
const PENDING_IMAGES := "user://json_maker_images"
const HISTORY_LIMIT := 200
const HISTORY_MERGE_MSEC := 1000
const IMAGE_PICKER_SIZE := Vector2i(1040, 740)
const IMAGE_TILE_SIZE := 152
const IMAGE_PICKER_COLUMNS := 5

var maker:Maker
var codec:Codec
var catalog_sig := ""
var kind_id := ""
var card_kind := ""
var card_pack := "origin"
var path := ""
var data = null
var original = null
var style:Dictionary = {}
var dirty := false
var files:Array = []
var effects_view:Array = []
var selected_effect := -1
var focus_path:Array = []
var focus_item := ""
var sub_entries:Array = []
var field_stacks:Array = []
var palette_section := "action"
var palette_cat_id := ""
var clipboard = null
var context_target:Dictionary = {}
var image_target:Dictionary = {}
var image_picker:AcceptDialog = null
var image_dir := ""
var deck_catalog:Array = []
var hover_target:Control = null
var _render_effect = null
var tp_pick:Callable = Callable()
var tp_typed:Callable = Callable()
var tp_groups:Array = []
var tp_allow_text := true
var tp_more:Callable = Callable()
var tp_extra:Array = []
var tp_more_open := false
var gen_view:Dictionary = {}
var history:Array = []
var history_index := -1
var history_restoring := false
var _key_names:Dictionary = {}
var export_kind := ""
var dir_target:LineEdit = null
var tutorials:Array = []
var tutorial:Dictionary = {}
var tutorial_index := 0
var tutorial_blink:Tween = null
var tutorial_blink_targets:Array = []
var tutorial_drag := false
var tutorial_practice := false
var tutorial_previous:Dictionary = {}

var widgets:JsonMakerUiWidgets
var history_layout:JsonMakerHistoryAndLayout
var subpage:JsonMakerSubpageStack
var card_form:JsonMakerCardFormPanel
var effect_panel:JsonMakerEffectEditorPanel
var block_canvas:JsonMakerBlockCanvas
var slot_editors:JsonMakerSlotEditors
var slot_menus:JsonMakerSlotMenus
var palette_dnd:JsonMakerPaletteDnd
var issues_export:JsonMakerIssuesAndExport
var image_picker_ui:JsonMakerImagePicker
var card_wizard:JsonMakerCardWizard
var tutorial_runner:JsonMakerTutorialRunner
var ai_prompt_panel:AiPromptPanel
var ai_prompt_host:Window

@onready var help_title:Label = %HelpTitle
@onready var help_body:RichTextLabel = %HelpBody
@onready var issue_list:VBoxContainer = %IssueList
@onready var json_view:TextEdit = %JsonView
@onready var status:Label = %Status
@onready var kind_button:OptionButton = %KindButton
@onready var file_list:ItemList = %FileList
@onready var palette_box:VBoxContainer = %PaletteBox
@onready var palette_scroll:ScrollContainer = %PaletteScroll
@onready var category_bar:VBoxContainer = %CategoryBar
@onready var search:LineEdit = %Search
@onready var action_tab:Button = %ActionTab
@onready var value_tab:Button = %ValueTab
@onready var palette_hint:Label = %PaletteHint
@onready var card_box:VBoxContainer = %CardBox
@onready var script_box:VBoxContainer = %ScriptBox
@onready var script_scroll:ScrollContainer = %ScriptScroll
@onready var save_dialog:FileDialog = %SaveDialog
@onready var zip_dialog:FileDialog = %ZipDialog
@onready var export_window:AcceptDialog = %ExportWindow
@onready var export_kind_menu:OptionButton = %ExportKindMenu
@onready var export_form:VBoxContainer = %ExportForm
@onready var export_preview:Label = %ExportPreview
@onready var dir_dialog:FileDialog = %DirDialog
@onready var context_menu:PopupMenu = %ContextMenu
@onready var sub_list:ItemList = %SubList
@onready var tutorial_panel:PanelContainer = %TutorialPanel
@onready var tutorial_title:Label = %TutorialTitle
@onready var tutorial_step_label:Label = %TutorialStep
@onready var tutorial_image:TextureRect = %TutorialImage
@onready var tutorial_body:RichTextLabel = %TutorialBody
@onready var tutorial_checks:VBoxContainer = %TutorialChecks
@onready var tutorial_prev_button:Button = %TutorialPrev
@onready var tutorial_next_button:Button = %TutorialNext
@onready var tutorial_menu:PopupMenu = %TutorialMenu
@onready var splits:Array = get_tree().get_nodes_in_group("layout_split").filter(func(n): return is_ancestor_of(n))
@onready var drop_marker:ColorRect = %DropMarker
@onready var tp_popup:PopupPanel = %TimePointPopup
@onready var tp_search:LineEdit = %TimePointSearch
@onready var tp_tree:Tree = %TimePointTree
@onready var gen_window:AcceptDialog = %GenerateWindow
@onready var gen_type:OptionButton = %GenType
@onready var gen_search:LineEdit = %GenSearch
@onready var gen_list:ItemList = %GenerateList
@onready var gen_name:LineEdit = %GenerateName
@onready var gen_zone:OptionButton = %GenZone
@onready var gen_count:SpinBox = %GenCount
@onready var gen_mode:OptionButton = %GenerateMode
@onready var gen_library:VBoxContainer = %GenLibrary
@onready var gen_custom:VBoxContainer = %GenCustom
@onready var gen_custom_type:OptionButton = %GenerateCustomType
@onready var gen_register:CheckBox = %GenerateRegister
@onready var history_view:ItemList = %HistoryList
@onready var undo_button:Button = %UndoButton
@onready var redo_button:Button = %RedoButton


func _ready() -> void:
	maker = Maker.new()
	codec = Codec.new(maker.container_params(), maker.option_params())
	catalog_sig = maker.catalog_signature()
	widgets = JsonMakerUiWidgets.new(self)
	history_layout = JsonMakerHistoryAndLayout.new(self)
	subpage = JsonMakerSubpageStack.new(self)
	card_form = JsonMakerCardFormPanel.new(self)
	effect_panel = JsonMakerEffectEditorPanel.new(self)
	block_canvas = JsonMakerBlockCanvas.new(self)
	slot_editors = JsonMakerSlotEditors.new(self)
	slot_menus = JsonMakerSlotMenus.new(self)
	palette_dnd = JsonMakerPaletteDnd.new(self)
	issues_export = JsonMakerIssuesAndExport.new(self)
	image_picker_ui = JsonMakerImagePicker.new(self)
	card_wizard = JsonMakerCardWizard.new(self)
	tutorial_runner = JsonMakerTutorialRunner.new(self)
	ai_prompt_host = AiPromptPanel.attach(self)
	preload("res://json_maker/ui/ai_mcp_guide_panel.gd").attach(self)
	_setup_scene()
	preload("res://json_maker/ui/map_editor.gd").attach(self)
	preload("res://json_maker/ui/ruleset_editor.gd").attach(self)
	preload("res://json_maker/ui/mode_editor.gd").attach(self)
	var bar := %TutorialButton.get_parent()
	bar.move_child(bar.get_node("MainMenuButton"), -1)
	history_layout.load_layout()
	if kind_button.item_count > 0:
		kind_button.select(0)
		_select_kind(0)
	_paint_card()
	_paint_scripts()
	issues_export.settings_panel.show_welcome()


func _setup_scene() -> void:
	tp_popup.popup_hide.connect(func():
		tp_pick = Callable(); tp_typed = Callable(); tp_more = Callable()
		tp_extra = []; tp_more_open = false)
	set_drag_forwarding(Callable(), func(_at, d):
		palette_dnd.clear_drop_hint()
		return d is Dictionary and (d.has("new") or d.has("node")), func(_at, _d): pass)
	%PalettePanel.set_drag_forwarding(Callable(), palette_dnd.palette_can_drop, palette_dnd.palette_drop)
	for split in splits:
		split.dragged.connect(func(_o): history_layout.remember_ratio(split))
		split.resized.connect(func(): history_layout.on_split_resized(split))
	widgets.init_menus()
	palette_dnd.set_palette_section(palette_section)


func _input(event:InputEvent) -> void:
	if not $VBoxContainer.visible: return
	if ai_prompt_host != null and ai_prompt_host.visible: return
	if has_node("AiMcpGuideHost") and $AiMcpGuideHost.visible: return
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo: return
	if not (event.ctrl_pressed or event.meta_pressed) or save_dialog.visible or is_instance_valid(image_picker) or zip_dialog.visible: return
	match event.keycode:
		KEY_S: _save()
		KEY_Z:
			if event.shift_pressed: redo()
			else: undo()
		KEY_Y: redo()
		_: return
	get_viewport().set_input_as_handled()


# =============== 场景信号（100% 匹配 json_maker.tscn 40 条连接） ===============

func _check_catalog() -> void:
	if maker.catalog_signature() != catalog_sig: rescan_catalog()
func rescan_catalog() -> void:
	if data != null: _commit()
	maker.reload_catalog()
	codec.container_params = maker.container_params()
	codec.option_params = maker.option_params()
	catalog_sig = maker.catalog_signature()
	palette_dnd.rebuild_categories()
	palette_dnd.fill_palette()
	if data != null: _load_effects(); _refresh_all()
	_set_status("已重新扫描积木：" + str(maker.operations.size()) + " 块")

func _on_search_changed(_t:String) -> void: palette_dnd.fill_palette()
func _on_action_tab_pressed() -> void: palette_dnd.set_palette_section("action")
func _on_value_tab_pressed() -> void: palette_dnd.set_palette_section("value")
func _open_index(i:int) -> void: open_path(str(file_list.get_item_metadata(i)))
func _on_sub_selected(i:int) -> void: subpage.focus_entry(i)
func _on_dir_selected(d:String) -> void:
	if is_instance_valid(dir_target):
		dir_target.text = ProjectSettings.localize_path(d)
		dir_target.text_submitted.emit(dir_target.text)
func _on_tp_search_changed(_t:String) -> void: widgets.fill_time_point_tree()
func _on_tp_search_submitted(_t:String) -> void: widgets.pick_first_time_point()
func _on_tp_item_selected() -> void: widgets.on_tp_item_selected()
func _on_gen_mode_selected(_i:int) -> void: card_wizard.show_generate_mode()
func _on_gen_type_selected(_i:int) -> void: card_wizard.fill_generate_list()
func _on_gen_search_changed(_t:String) -> void: card_wizard.fill_generate_list()
func _on_gen_list_selected(i:int) -> void: gen_name.text = str(gen_list.get_item_metadata(i))
func _on_export_kind_selected(i:int) -> void: issues_export.settings_panel.paint_export_form(str(export_kind_menu.get_item_metadata(i)))
func _on_export_reset() -> void: maker.reset_export(export_kind); issues_export.settings_panel.export_changed(); issues_export.settings_panel.paint_export_form(export_kind)
func _on_zip_dir_submitted(text:String) -> void: var t := text.strip_edges(); maker.set_export("_global", "zip_dir", t if t != "" else null); issues_export.settings_panel.export_changed()
func _on_zip_dir_focus_exited() -> void: _on_zip_dir_submitted(%ZipDirEdit.text)
func _on_zip_dir_pick() -> void: issues_export.settings_panel.pick_dir(%ZipDirEdit)
func _on_tutorial_menu_pressed(id:int) -> void: tutorial_runner.start_tutorial(id)
func _on_tutorial_header_input(ev:InputEvent) -> void: tutorial_runner.on_tutorial_header_input(ev)
func _select_kind(i:int) -> void: kind_id = str(kind_button.get_item_metadata(i)); files = maker.list_files(kind_id); widgets.fill_file_list()

func open_path(p:String) -> void: issues_export.request_open_path(p)
func _new_card() -> void: issues_export.request_new_card()
func _save() -> void: issues_export.save()
func _save_as() -> void: issues_export.save_as()
func _save_to(t:String) -> void: issues_export.save_to(t)
func _zip_card() -> void: issues_export.zip_card()
func _zip_to(t:String) -> void: issues_export.zip_to(t)
func open_export_settings() -> void: issues_export.settings_panel.open_export_settings()
func return_to_main_menu() -> void:
	var go := func(): get_tree().change_scene_to_file(GameStart.MAIN_MENU_SCENE)
	if dirty or $MapEditor.dirty: _confirm("返回主菜单", "卡牌或地图有未保存的修改，返回主菜单会丢失这些修改。\n\n仍要返回吗？", "不保存并返回", go)
	else: go.call()
func undo() -> void:
	if history_index > 0: history_layout.restore_history(history_index - 1)
func redo() -> void:
	if history_index < history.size() - 1: history_layout.restore_history(history_index + 1)
func _restore_history(i:int) -> void: history_layout.restore_history(i)
func open_generate(v:Dictionary) -> void: card_wizard.open_generate(v)
func _apply_generate() -> void: card_wizard.apply_generate()
func blank_custom_card(k:String) -> Dictionary: return card_wizard.blank_custom_card(k)
func focus_to(p:Array, item_id:String) -> void: subpage.focus_to(p, item_id)
func focus_custom_card(c:Dictionary, k:String) -> void: subpage.focus_custom_card(c, k)
func enter_face(o:Dictionary, fk:String, fi:int) -> void: subpage.enter_face(o, fk, fi)
func open_tutorial_menu() -> void: tutorial_runner.open_tutorial_menu()
func start_tutorial(i:int) -> void: tutorial_runner.start_tutorial(i)
func close_tutorial() -> void: tutorial_runner.close_tutorial()
func tutorial_prev() -> void: tutorial_runner.tutorial_prev()
func tutorial_next() -> void: tutorial_runner.tutorial_next()
func tutorial_state() -> Dictionary: return tutorial_runner.tutorial_state()
func tutorial_results() -> Array: return tutorial_runner.tutorial_results()
func restore_tutorial_previous() -> void: tutorial_runner.restore_tutorial_previous()
func field_stack(h:Dictionary, k:String, drop_empty := false) -> Array: return effect_panel.field_stack(h, k, drop_empty)

# =============== 模块间委托 ===============

func _load_effects() -> void: effect_panel.load_effects()
func _commit() -> void: effect_panel.commit()
func _paint_card() -> void: card_form.paint_card()
func _paint_fields(p:Node, o:Dictionary, s:Dictionary) -> void: card_form.paint_fields(p, o, s)
func _paint_scripts() -> void: effect_panel.paint_scripts()
func _stack_view(l:Array, ctx:String) -> Control: return block_canvas.stack_view(l, ctx)
func _slot_widget(h, k, l:String, t:String, kk:String, r:bool, w:Dictionary = {}) -> Control: return slot_editors.slot_widget(h, k, l, t, kk, r, w)
func _new_number_slot(v, e = null) -> Dictionary: return slot_editors.new_number_slot(v, e)
func _number_ref_count(e:Dictionary, i:int) -> int: return slot_editors.number_ref_count(e, i)
func _find_item(gs:Array, v) -> Dictionary: return slot_menus.find_item(gs, v)
func _new_op(f:String) -> Dictionary: return palette_dnd.new_op(f)
func _omit_for(o:Dictionary, i:int) -> Dictionary: return palette_dnd.omit_for(o, i)
func _fresh_copy(n:Dictionary) -> Dictionary: return palette_dnd.fresh_copy(n)
func _begin_drag(p:Dictionary, s:Control) -> Variant: return palette_dnd.begin_drag(p, s)
func _accepts(d:Dictionary, n:Dictionary, p:Dictionary) -> bool: return palette_dnd.accepts(d, n, p)
func _can_drop_on(a:Vector2, p, t:Control) -> bool: return palette_dnd.can_drop_on(a, p, t)
func _drop_on(a:Vector2, p, t:Control) -> void: palette_dnd.drop_on(a, p, t)
func _detach(n:Dictionary, f:Dictionary, _t:Dictionary = {}) -> void: palette_dnd.detach(n, f)
func _collect_issues() -> Array: return issues_export.collect_issues()
func _show_help_for(n:Dictionary) -> void: issues_export.settings_panel.show_help_for(n)
func _show_help(t:String, b:String) -> void: help_title.text = t; help_body.text = b
func _all_nodes_of_current() -> Array: return effect_panel.all_nodes_of_current()
func _focus_obj(): return subpage.focus_obj()
func _focus_spec() -> Dictionary: return subpage.focus_spec()
func _open_context(n:Dictionary, w:Dictionary, a:Vector2) -> void: widgets.open_context(n, w, a)
func _open_slot_menu(h, k, e, a:Vector2) -> void: widgets.open_slot_menu(h, k, e, a)
func _context_pressed(id:int) -> void: widgets.context_pressed(id)
func _toggle_more_groups() -> void: widgets.toggle_more_groups()
func _open_search_popup(a:Control, gs:Array, op:Callable, at:bool, ot := Callable(), m := Callable()) -> void: widgets.open_search_popup(a, gs, op, at, ot, m)
func _search_button(t:String, gf:Callable, op:Callable, at:bool, tip:String, m := Callable()) -> Button: return widgets.search_button(t, gf, op, at, tip, m)
func _time_point_button(t:String, op:Callable) -> Button: return widgets.time_point_button(t, op)
func _time_point_groups() -> Array: return widgets.time_point_groups()
func _color_of(n:Dictionary) -> Color: return widgets.color_of(n)
func _shape_of(n:Dictionary, w:Dictionary) -> String: return widgets.shape_of(n, w)
func _split_say(s:String) -> Array: return widgets.split_say(s)
func _param_index(o:Dictionary, pn:String) -> int: return widgets.param_index(o, pn)
func _add_block_help_icon(r:Container, n:Dictionary) -> void: widgets.add_block_help_icon(r, n)
func _block_label(t:String) -> Label: return widgets.block_label(t)
func _label(t:String, sz := 14, c = null) -> Label: return widgets.label(t, sz, c)
func _hint(t:String) -> Label: return widgets.hint(t)
func _welcome_card() -> Control: return widgets.welcome_card()
func _fold_box(p:Node, t:String, o:bool) -> VBoxContainer: return widgets.fold_box(p, t, o)
func _spin(v:float, f:bool) -> SpinBox: return widgets.spin(v, f)
func _spacer(w:int) -> Control: return widgets.spacer(w)
func _flat(c:Color, r:int, m:int, b := Color(0, 0, 0, 0)) -> StyleBoxFlat: return widgets.flat(c, r, m, b)
func _titled_row(t:String) -> HBoxContainer: return widgets.titled_row(t)
func _clear(n:Node) -> void: widgets.clear(n)
func _confirm(t:String, b:String, ok:String, a:Callable, dn := "") -> void: widgets.confirm(t, b, ok, a, dn)
func _set_status(t:String) -> void: widgets.set_status(t)
func _reset_history(l:String, s:bool) -> void: history_layout.reset_history(l, s)
func _mark_saved() -> void: history_layout.mark_saved()
func _practice_save_blocked() -> bool: return tutorial_runner.practice_save_blocked()
func _leave_practice() -> void: tutorial_runner.leave_practice()
func _refresh_tutorial() -> void: tutorial_runner.refresh_tutorial()
func _type_shown(tn:String) -> String: return str(maker.types.get("type_names", {}).get(tn, tn if tn != "" else "任意"))
func _empty_slot() -> Dictionary: return {"s": "lit", "v": null}
func _spec_without(spec:Dictionary, skip:Array) -> Dictionary: return widgets.spec_without(spec, skip)
func _owner_name(node, fallback:String) -> String: return widgets.owner_name(node, fallback)
func _all_effects(node, owner:String, out:Array) -> void: widgets.all_effects(node, owner, out)

func _apply_all_ratios() -> void:
	for _i in 2:
		for split in splits: history_layout.apply_ratio(split)
		await get_tree().process_frame

func _changed() -> void:
	dirty = true; _commit(); _update_json(); _set_status(""); history_layout.record_history(); tutorial_runner.refresh_tutorial()

func _refresh_scripts() -> void:
	dirty = true; _commit(); _paint_scripts(); subpage.rebuild_sub_list(); _update_json(); _set_status(""); history_layout.record_history(); tutorial_runner.refresh_tutorial()

func _refresh_all() -> void:
	subpage.rebuild_sub_list(); _paint_card(); _paint_scripts(); _update_json(); tutorial_runner.refresh_tutorial()

func _update_json() -> void:
	if data == null:
		json_view.text = ""; issues_export.paint_issues({"errors": [], "warnings": []}); return
	issues_export.paint_issues(issues_export.collect_report())
	json_view.text = maker.format_json(data, style)
