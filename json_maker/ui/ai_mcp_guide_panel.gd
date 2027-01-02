class_name JsonMakerAiMcpGuidePanel
extends VBoxContainer

## MCP 制卡小白入口与教程面板。与 AI 提示词制卡解耦，仅负责引导、配置生成和草稿跳转审阅。

const Form = preload("res://json_maker/ui/definition_form.gd")
const AiPromptPanel = preload("res://json_maker/ui/ai_prompt_panel.gd")
const DEFAULT_DRAFTS := "user://ai_card_authoring/drafts"
const SANDBOX_DATA := "user://ai_card_authoring/sandbox/data"
const MCP_SERVER_REL := "tools/ai_card/mcp_server.py"
const MCP_DOC_REL := "docs/ai-card-mcp.md"

const MODE_LABELS := {
	"create": "新建",
	"modify": "修改",
	"save_as": "另存",
}

var _editor
var _dialog:Window
var _form:Form
var _status:Label
var _python_edit:LineEdit
var _godot_edit:LineEdit
var _script_edit:LineEdit
var _isolated_check:CheckButton
var _path_hint:Label
var _config_box:TextEdit
var _draft_list:VBoxContainer
var _draft_empty:Label


static func attach(editor) -> Window:
	var bar:Node = editor.get_node("%TutorialButton").get_parent()
	var toggle := Button.new()
	toggle.name = "AiMcpGuideButton"
	toggle.text = "MCP 制卡"
	toggle.tooltip_text = "AI 直连制卡器：小白教程、一键配置与草稿审阅入口"
	bar.add_child(toggle)
	var dialog := Window.new()
	dialog.name = "AiMcpGuideHost"
	dialog.title = "MCP 制卡 · 小白上手与草稿箱"
	dialog.transient = true
	dialog.exclusive = true
	dialog.visible = false
	editor.add_child(dialog)
	dialog.close_requested.connect(dialog.hide)
	var scroll := ScrollContainer.new()
	dialog.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for edge in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 16)
	scroll.add_child(margin)
	toggle.pressed.connect(func():
		if not dialog.has_meta("panel"):
			var panel = new()
			margin.add_child(panel)
			panel.setup(editor, dialog)
			dialog.set_meta("panel", panel)
		dialog.get_meta("panel").open_panel())
	return dialog


func setup(editor, dialog:Window) -> void:
	_editor = editor
	_dialog = dialog
	_form = Form.new(editor.widgets)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 12)
	_build_intro()
	_build_step1_config()
	_build_step2_usage()
	_build_step3_drafts()
	_build_faq()
	_status = _label("提示：这里只生成本机配置和打开草稿，不会直接修改任何正式卡库。", 13, Color("c2b8a6"))
	add_child(_status)
	_refresh_config()


func open_panel() -> void:
	_refresh_config()
	_refresh_drafts()
	_dialog.popup_centered_clamped(Vector2i(900, 860), 0.94)


func _build_intro() -> void:
	var box := _form.panel(self)
	var header := _form.row(box)
	var heading := _form.title(header, "两种 AI 制卡怎么选？", 19)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form.button(header, "OpenPromptFromMcp", "打开 AI 提示词制卡", _open_prompt_panel)
	box.add_child(_label(
		"• AI 提示词制卡：像发邮件。你复制提示词 → 发给网页 AI → 复制 JSON 粘回来 → 点导入。\n"
		+ "• MCP 制卡：像接通热线。支持 MCP 的 AI 客户端（Claude Code / Codex / Cursor / DSH 等）会自己查规则、读原卡、存草稿、跑检查。\n"
		+ "• 安全放心：AI 默认不能直接改动正式卡库！做好草稿后会给你一个「草稿标识」，最终由你在制卡器里亲眼核对并点击同意写入。",
		14, Color("e6dcc8")))


func _build_step1_config() -> void:
	var box := _form.panel(self)
	_form.title(box, "第 1 步：把配置粘到你的 AI 工具", 17)
	box.add_child(_label("只需配置一次。下面路径已按本机自动填好，一般直接点「复制配置 JSON」粘到客户端的 mcpServers 里即可。", 13, Color("c2b8a6")))

	_isolated_check = CheckButton.new()
	_isolated_check.text = "隔离沙盒模式（推荐新手先练手：配置自动加 --isolated，不会碰正式卡库）"
	_isolated_check.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_isolated_check.toggled.connect(func(_on): _refresh_config())
	box.add_child(_isolated_check)

	_python_edit = _path_row(box, "PythonPath", "Python", "python", "python 或本机 python.exe 绝对路径", "自动查找 Python", _detect_python)
	_godot_edit = _path_row(box, "GodotPath", "Godot", _detect_godot_path(), "Godot 控制台版可执行文件路径")
	_script_edit = _path_row(box, "ScriptPath", "服务脚本", _default_script_path(), "项目内 tools/ai_card/mcp_server.py")

	_path_hint = _label("", 13, Color("e5b45b"))
	box.add_child(_path_hint)

	_config_box = TextEdit.new()
	_config_box.editable = false
	_config_box.wrap_mode = TextEdit.LINE_WRAPPING_NONE
	_config_box.custom_minimum_size.y = 190
	box.add_child(_config_box)

	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 6)
	box.add_child(actions)
	_form.button(actions, "CopyMcpConfig", "复制配置 JSON", _copy_config, true)
	_form.button(actions, "CopyStarterPrompt", "复制给 AI 的开场白", _copy_starter_prompt)
	_form.button(actions, "OpenMcpDoc", "打开完整文档", _open_doc)


func _build_step2_usage() -> void:
	var box := _form.panel(self)
	_form.title(box, "第 2 步：直接跟 AI 说人话", 17)
	box.add_child(_label(
		"配置好并重启 AI 客户端后，把「复制给 AI 的开场白」发给它，再说你的需求。例如：\n"
		+ "  “帮我查一下阿尔托莉雅·潘德拉贡，只把她第三张技能的显示名称改成联调技能，其他不动。”\n"
		+ "  “帮我新建一张地图，先告诉我需要准备哪些信息。”\n"
		+ "• AI 会自动调用 capabilities、query_rules、list_cards、read_card、submit_draft 等工具检查草稿。\n"
		+ "• 小白提醒：不要在配置里随便加 --trust-inspector-web，默认回到本编辑器人工审阅最安全。",
		14, Color("e6dcc8")))


func _build_step3_drafts() -> void:
	var box := _form.panel(self)
	var header := _form.row(box)
	var heading := _form.title(header, "第 3 步：本机草稿箱（点这里打开审阅）", 17)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form.button(header, "RefreshMcpDrafts", "刷新列表", _refresh_drafts)
	_form.button(header, "OpenDraftFolder", "打开草稿目录", _open_draft_dir)

	var dir_abs := ProjectSettings.globalize_path(DEFAULT_DRAFTS).replace("\\", "/")
	box.add_child(_label("共用草稿目录：" + dir_abs + "\n修改或另存卡牌草稿前，请先在主编辑器打开对应的原卡和子牌（地图/规则集/模式定义可直接恢复）。", 13, Color("c2b8a6")))

	_draft_empty = _label("", 13, Color("a89e8e"))
	box.add_child(_draft_empty)
	_draft_list = _form.column(box, 6)


func _build_faq() -> void:
	var box := _form.panel(self)
	_form.title(box, "常见提示速查（不是所有红字都是坏了）", 17)
	box.add_child(_label(
		"• review_in_editor：正常！说明 AI 做好草稿了，回到上面「第 3 步」点「打开审阅」核对并写入。\n"
		+ "• stale_environment / stale_base：规则或原卡变了，让 AI 重新查规则、读原卡后再改。\n"
		+ "• stale_revision：草稿已被更新过，让 AI 先调 validate_draft 拿最新版本号再提交。\n"
		+ "• engine_error / timeout：检查 Python 和 Godot 路径。导出包请选择游戏主程序，源码工程请先用 Godot 导入。\n"
		+ "• recovery_conflict：上次发布意外中断，先停止编辑，保留 user://ai_card_authoring/transactions-live 联系维护者。",
		13, Color("d3c8b4")))


func _path_row(parent:Control, key:String, label_text:String, value:String, hint:String, action_text := "", action := Callable()) -> LineEdit:
	var row := _form.row(parent)
	var caption: Label = _editor.widgets.label(label_text, 14, Color("d3c8b4"))
	caption.custom_minimum_size.x = 70
	row.add_child(caption)
	var edit := LineEdit.new()
	edit.name = key
	edit.text = value
	edit.placeholder_text = hint
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(func(_v): _refresh_config())
	row.add_child(edit)
	if not action_text.is_empty():
		_form.button(row, key + "Action", action_text, action)
	return edit


func _detect_godot_path() -> String:
	var exe := OS.get_executable_path().replace("\\", "/")
	if OS.get_name() == "Windows" and exe.to_lower().ends_with(".exe") and not exe.to_lower().ends_with("_console.exe"):
		var console_exe := exe.substr(0, exe.length() - 4) + "_console.exe"
		if FileAccess.file_exists(console_exe):
			return console_exe
	return exe


func _external_path(relative_path:String) -> String:
	var root := ProjectSettings.globalize_path("res://") if OS.has_feature("editor") else OS.get_executable_path().get_base_dir()
	return root.path_join(relative_path).replace("\\", "/")


func _default_script_path() -> String:
	return _external_path(MCP_SERVER_REL)


func _detect_python() -> void:
	var output := []
	var cmd := "where" if OS.get_name() == "Windows" else "which"
	var code := OS.execute(cmd, ["python"], output, true)
	if code == 0 and not output.is_empty():
		var lines := str(output[0]).split("\n", false)
		for raw in lines:
			var candidate := raw.strip_edges().replace("\\", "/")
			if candidate.is_empty(): continue
			if OS.get_name() == "Windows" and candidate.to_lower().contains("windowsapps"): continue
			_python_edit.text = candidate
			_refresh_config()
			_set_status("已自动找到 Python：" + candidate)
			return
	_set_status("未在 PATH 中找到可用 Python，请手动填写 python.exe 完整路径（推荐 Python 3.12）。")


func _refresh_config() -> void:
	if _config_box == null: return
	var python := _python_edit.text.strip_edges().replace("\\", "/")
	if python.is_empty(): python = "python"
	var godot := _godot_edit.text.strip_edges().replace("\\", "/")
	var script := _script_edit.text.strip_edges().replace("\\", "/")
	var args := ["-I", "-B", script, "--godot", godot]
	if _isolated_check.button_pressed:
		args.append("--isolated")
	var payload := {"mcpServers": {"card-authoring": {"command": python, "args": args}}}
	_config_box.text = JSON.stringify(payload, "  ", false, true)

	var warnings := PackedStringArray()
	if not FileAccess.file_exists(script):
		warnings.append("未找到服务脚本，请检查文件是否完整：" + script)
	if godot.is_empty() or not FileAccess.file_exists(godot):
		warnings.append("Godot 路径不存在，请检查。")
	if _isolated_check.button_pressed:
		var sandbox_dir := ProjectSettings.globalize_path(SANDBOX_DATA).replace("\\", "/")
		if not DirAccess.dir_exists_absolute(sandbox_dir):
			warnings.append("沙盒目录还不存在：请先把项目 data 文件夹完整复制到 " + sandbox_dir + "（不要用快捷方式/联接）。")
	_path_hint.text = "\n".join(warnings)
	_path_hint.visible = not warnings.is_empty()


func _copy_config() -> void:
	DisplayServer.clipboard_set(_config_box.text)
	var mode := "隔离沙盒" if _isolated_check.button_pressed else "正式卡库"
	_set_status("已复制【%s】配置 JSON！粘到 AI 客户端的 MCP 设置后重启客户端即可。" % mode)


func _copy_starter_prompt() -> void:
	var mode := "隔离沙盒" if _isolated_check.button_pressed else "正式卡库"
	var text := (
		"你现在已连接本地 card-authoring MCP 服务（期望模式：%s）。\n" % mode
		+ "请先调用 capabilities，告诉我当前实际是正式库还是隔离沙盒、规则和卡库版本是什么。\n"
		+ "然后帮我：<在这里写你的制卡或改卡需求>。\n"
		+ "完成后请先跑 validate_draft / preview_draft 给我看差异；不要尝试直接写入正式库，把草稿标识告诉我，我回制卡器里人工审阅。"
	)
	DisplayServer.clipboard_set(text)
	_set_status("已复制给 AI 的开场白！粘到对话框并替换 <...> 里的需求即可。")


func _open_doc() -> void:
	var doc_path := _external_path(MCP_DOC_REL)
	if FileAccess.file_exists(doc_path):
		OS.shell_open(doc_path)
		_set_status("已打开完整文档：" + doc_path.replace("\\", "/"))
	else:
		_set_status("未找到文档：" + doc_path)


func _open_draft_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(DEFAULT_DRAFTS)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	OS.shell_open(abs_dir)
	_set_status("已打开草稿目录：" + abs_dir.replace("\\", "/"))


func _open_prompt_panel() -> void:
	_dialog.hide()
	var btn := _editor.get_node("%TutorialButton").get_parent().get_node_or_null("AiPromptButton") as Button
	if btn != null: btn.pressed.emit()


func _refresh_drafts() -> void:
	for child in _draft_list.get_children():
		child.queue_free()
	var abs_dir := ProjectSettings.globalize_path(DEFAULT_DRAFTS)
	if not DirAccess.dir_exists_absolute(abs_dir):
		_draft_empty.text = "还没有草稿目录。等 AI 第一次调用 submit_draft（或在提示词制卡里导入草稿）后，点「刷新列表」就会出现在这里。"
		_draft_empty.visible = true
		return
	var rows := []
	for file_name in DirAccess.get_files_at(abs_dir):
		if not file_name.to_lower().ends_with(".json"): continue
		var full := abs_dir.path_join(file_name)
		var f := FileAccess.open(full, FileAccess.READ)
		if f == null: continue
		var length := f.get_length()
		if length <= 0 or length > 520000:
			f.close()
			continue
		var raw := f.get_as_text()
		f.close()
		var parsed = JSON.parse_string(raw)
		if not parsed is Dictionary or not parsed.get("metadata") is Dictionary: continue
		var meta:Dictionary = parsed.metadata
		var draft_id := str(meta.get("draft_id", file_name.get_basename()))
		if draft_id.is_empty(): continue
		rows.append({
			"id": draft_id,
			"mode": str(meta.get("mode", "")),
			"kind": str(meta.get("card_kind", "")),
			"host": str(meta.get("host", "")),
			"request": str(meta.get("request", "")).strip_edges().replace("\n", " "),
			"revision": int(parsed.get("revision", 0)),
			"mtime": FileAccess.get_modified_time(full),
		})
	rows.sort_custom(func(a, b): return a.mtime > b.mtime)
	if rows.is_empty():
		_draft_empty.text = "当前草稿目录为空。让 AI 保存草稿后点「刷新列表」。"
		_draft_empty.visible = true
		return
	_draft_empty.visible = false
	var tz_offset:int = int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	for item in rows.slice(0, 30):
		_draft_list.add_child(_make_draft_row(item, tz_offset))
	if rows.size() > 30:
		_draft_list.add_child(_label("仅显示最近 30 条（共 %d 条），其余可直接点「打开 AI 提示词制卡」填入草稿标识恢复。" % rows.size(), 12, Color("a89e8e")))


func _make_draft_row(item:Dictionary, tz_offset:int) -> Control:
	var shell := PanelContainer.new()
	shell.add_theme_stylebox_override("panel", _editor.widgets.flat(Color("1c1a17"), 5, 10, Color("443b2a")))
	var row := _form.row(shell, 10)
	var info := _form.column(row, 2)
	var kind_text:String = item.kind if item.host.is_empty() else "%s/%s" % [item.host, item.kind]
	var mode_text:String = MODE_LABELS.get(item.mode, item.mode)
	var time_text := Time.get_datetime_string_from_unix_time(int(item.mtime) + tz_offset, true)
	info.add_child(_label("%s  ·  %s %s  ·  r%d  ·  %s" % [item.id, mode_text, kind_text, item.revision, time_text], 14, Color("f0d99b")))
	var req:String = item.request
	if req.length() > 72: req = req.substr(0, 72) + "…"
	if req.is_empty(): req = "（未填写需求描述）"
	if item.mode != "create" and item.kind not in ["map", "ruleset", "game_mode"]:
		req += "\n[提示：修改/另存卡牌草稿需先在主编辑器打开原卡和子牌]"
	info.add_child(_label(req, 13, Color("c2b8a6")))
	_form.button(row, "CopyDraft", "复制标识", func():
		DisplayServer.clipboard_set(item.id)
		_set_status("已复制草稿标识：" + item.id))
	_form.button(row, "ReviewDraft", "打开审阅", func():
		_dialog.hide()
		AiPromptPanel.open_with_draft(_editor, item.id), true)
	return shell


func _label(text:String, size:int, color:Color) -> Label:
	var label: Label = _editor.widgets.label(text, size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _set_status(text:String) -> void:
	_status.text = text
