extends PanelContainer

const Form = preload("res://json_maker/ui/definition_form.gd")
const Rules = preload("res://scripts/system/global/initial_match_resources.gd")
const PhasesPanel = preload("res://json_maker/ui/ruleset_phases_panel.gd")
const ParamsPanel = preload("res://json_maker/ui/ruleset_params_panel.gd")
const FlowPanel = preload("res://json_maker/ui/ruleset_flow_panel.gd")

var ui
var form: Form
var data: Dictionary
var dirty := false
var path := ""
var style := {}
var status: Label
var heading: Label
var rule_info: HBoxContainer
var save_button: Button
var dialog: FileDialog
var phases_panel: PhasesPanel
var params_panel: ParamsPanel
var flow_panel: FlowPanel
var tabs: Array[Button] = []


static func attach(host) -> void:
	var page = new()
	page.name = "RulesetEditor"
	page.ui = host
	page.form = Form.new(host.widgets)
	host.add_child(page)
	page.hide()
	var bar = host.kind_button.get_parent()
	var entry = page.form.button(bar, "RulesetEditorButton", "规则编辑", page.enter, true)
	bar.move_child(entry, 2)


func enter() -> void:
	ui.get_node("VBoxContainer").hide()
	var map_editor = ui.get_node_or_null("MapEditor")
	if map_editor != null:
		map_editor.hide()
	show()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_theme_stylebox_override("panel", ui.widgets.flat(ui.C_BG, 0, 20))
	var stack := form.column(self, 16)
	var bar := form.row(stack)
	form.button(bar, "BackToCards", "‹  卡牌编辑", func(): hide(); ui.get_node("VBoxContainer").show())
	heading = form.title(bar, "规则编辑", 22)
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	form.button(bar, "NewRuleset", "新建", func(): _replace(_blank))
	form.button(bar, "OpenRuleset", "打开…", func(): _replace(_browse.bind(false)))
	form.button(bar, "ValidateRuleset", "检查规则", validate_ruleset)
	form.button(bar, "SaveRulesetAs", "另存为…", _browse.bind(true))
	save_button = form.button(bar, "SaveRuleset", "保存规则", save, true)
	rule_info = form.row(stack, 24)
	var nav := form.row(stack)
	for tab in [["PhasesTab", "阶段与操作"], ["ParamsTab", "参数与日程"], ["FlowTab", "流程编排"]]:
		var item := form.button(nav, tab[0], tab[1], _switch.bind(tabs.size()))
		item.toggle_mode = true
		tabs.append(item)
	phases_panel = PhasesPanel.new()
	phases_panel.name = "PhasesPanel"
	phases_panel.setup(self)
	stack.add_child(phases_panel)
	params_panel = ParamsPanel.new()
	params_panel.name = "ParamsPanel"
	params_panel.setup(self)
	stack.add_child(params_panel)
	flow_panel = FlowPanel.new()
	flow_panel.name = "FlowPanel"
	flow_panel.setup(self)
	stack.add_child(flow_panel)
	status = ui.widgets.hint("")
	status.name = "RulesetStatus"
	stack.add_child(status)
	dialog = FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; 规则集 JSON"])
	dialog.file_selected.connect(func(file):
		if dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
			save_to(file)
		else:
			open_path(file))
	add_child(dialog)
	_blank()


func _switch(index: int) -> void:
	_commit_numbers()
	for i in tabs.size():
		tabs[i].set_pressed_no_signal(i == index)
	phases_panel.visible = index == 0
	params_panel.visible = index == 1
	flow_panel.visible = index == 2
	if index == 0:
		phases_panel.load_data()
	elif index == 1:
		params_panel.load_data()
	elif index == 2:
		flow_panel.load_data()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or dialog.visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and event.keycode == KEY_S:
		get_viewport().set_input_as_handled()
		save()


func _replace(action: Callable) -> void:
	_commit_numbers()
	if dirty:
		ui.widgets.confirm("放弃规则修改？", "当前规则集还没有保存。", "放弃修改", action)
	else:
		action.call()


func _blank() -> void:
	_load(ui.maker.blank("ruleset"), "", {})
	status.text = "填写规则标识和名称，添加阶段并配置操作动作。标识用于对局模式引用。"


func _load(value: Dictionary, file: String, format: Dictionary) -> void:
	form.remember(file)
	data = value
	path = file
	style = format
	dirty = false
	ui.widgets.clear(rule_info)
	form.text(rule_info, "RulesetId", "规则标识", str(data.get("id", "")), func(v): data.id = v; mark_changed(), "例如 short_match")
	form.text(rule_info, "RulesetName", "规则名称", str(data.get("name", "")), func(v): data.name = v; mark_changed(), "游戏内显示名")
	for child in rule_info.get_children():
		child.size_flags_horizontal = SIZE_EXPAND_FILL
	flow_panel.reset()
	phases_panel.load_data()
	params_panel.load_data()
	flow_panel.load_data()
	_switch(0)
	_update_heading()


func _browse(saving: bool) -> void:
	if saving and not validate_ruleset():
		return
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE if saving else FileDialog.FILE_MODE_OPEN_FILE
	dialog.title = "另存规则集" if saving else "打开规则集"
	var directory := LoadHelper.get_data_dir().path_join("rulesets") if path.is_empty() else path.get_base_dir()
	dialog.current_dir = ProjectSettings.globalize_path(directory)
	dialog.current_file = str(data.get("id", "")) + ".json" if saving else ""
	dialog.popup_centered_ratio(0.76)


func open_path(file: String) -> void:
	var result: Dictionary = ui.maker.load_file(file)
	if not result.ok:
		show_message(result.error, true)
		return
	var check := Rules.validate_definition(result.data, "规则集")
	if not check.ok:
		if result.data is Dictionary and str(check.get("error", "")).contains(".phase_flow:") and FlowPanel.can_edit(result.data.get("phase_flow")):
			var base: Dictionary = result.data.duplicate(false)
			base.erase("phase_flow")
			if Rules.validate_definition(base, "规则集").ok:
				_load(result.data, file, result.style)
				_switch(2)
				flow_panel.locate(str(check.get("node_id", "")))
				show_message(check.error, true)
				return
		show_message(check.error, true)
		return
	_load(result.data, file, result.style)
	show_message("已打开  " + file)


func validate_ruleset() -> bool:
	_commit_numbers()
	if phases_panel.has_pending_phase_id():
		show_message("阶段标识为空或重复，请改为唯一值。", true)
		phases_panel.phase_id_field.grab_focus()
		return false
	if flow_panel.has_pending_node_id():
		show_message("流程节点标识为空或重复，请改为唯一值。", true)
		flow_panel.id_field.grab_focus()
		return false
	var check := Rules.validate_definition(data, "规则集")
	if not check.ok:
		if str(check.get("error", "")).contains(".phase_flow:"):
			_switch(2)
			flow_panel.locate(str(check.get("node_id", "")))
		show_message(check.error, true)
		return false
	flow_panel.locate("")
	show_message("检查通过 · %d 个阶段，%d 个操作动作" % [data.phases.size(), phases_panel.operation_count()])
	return true


func save() -> void:
	if path.is_empty() or path.get_file() != str(data.get("id", "")) + ".json":
		_browse(true)
	else:
		save_to(path)


func save_to(file: String) -> void:
	if not validate_ruleset():
		return
	if file.get_file() != str(data.get("id", "")) + ".json":
		show_message("请将文件命名为 %s.json，方便对局模式按标识引用。" % str(data.get("id", "")), true)
		return
	var issue := form.save_error(file)
	if not issue.is_empty():
		show_message(issue, true)
		return
	var result: Dictionary = ui.maker.save_file(file, data, "ruleset", style)
	if not result.ok:
		show_message(result.error, true)
		return
	path = file
	dirty = false
	form.remember(file)
	_update_heading()
	show_message("已保存  " + path)


func show_message(text: String, failed := false) -> void:
	status.text = text
	status.add_theme_color_override("font_color", ui.C_WARN if failed else ui.C_OK)


func mark_changed() -> void:
	dirty = true
	status.text = "修改尚未保存   ·   Ctrl+S 保存规则"
	status.add_theme_color_override("font_color", ui.C_DIM)
	_update_heading()
	phases_panel.refresh_summary()


func _update_heading() -> void:
	var ops := 0
	var has_flow: bool = data.has("phase_flow") and data.phase_flow is Dictionary and data.phase_flow.get("nodes") is Dictionary
	if has_flow:
		for n in data.phase_flow.nodes.values():
			if n is Dictionary and n.get("type") == "operation":
				ops += 1
	else:
		ops = phases_panel.operation_count()
	var flow_tag := "  ·  自定义流程" if has_flow else ""
	heading.text = "规则编辑   ·   %d 阶段   %d 动作%s%s" % [data.phases.size(), ops, flow_tag, "  *" if dirty else ""]


func _commit_numbers() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit and is_ancestor_of(focus) and focus.get_parent() is SpinBox:
		focus.get_parent().apply()
