class_name JsonMakerAiPromptPanel
extends VBoxContainer

const Authoring = preload("res://scripts/ai_card/authoring.gd")
const Review = preload("res://scripts/ai_card/review.gd")
const PromptContext = preload("res://scripts/ai_card/prompt_context.gd")
const Templates = preload("res://json_maker/ai_prompt_templates.gd")
var _api:Authoring
var _review:Review
var _builder:PromptContext
var _editor
var _dialog:Window
var _base := {}
var _source_path := ""
var _revisions := {}
var _result := {}
var _before := {}
var _applied = null
var _mode := OptionButton.new()
var _kind := OptionButton.new()
var _source := OptionButton.new()
var _request := TextEdit.new()
var _prompt := TextEdit.new()
var _response := TextEdit.new()
var _report := TextEdit.new()
var _clarify := preload("res://json_maker/ui/ai_prompt_clarification.gd").new()
var _id := LineEdit.new()
var _apply_button:Button
var _undo_button:Button
var _review_button:Button
var _publish_button:Button
var _accept_button:Button
var _decline_button:Button
var _review_request_id := ""
var _review_busy := false
var _discard_review := false
var _published_page

static func attach(editor) -> Window:
	Authoring.Catalog.configure_library(editor.maker)
	var recovery := Review.Transaction.new().recover()
	var toggle := Button.new()
	toggle.name = "AiPromptButton"
	toggle.text = "AI 提示词制卡"
	toggle.tooltip_text = "用 AI 制作卡牌、地图、规则集或对局模式"
	editor.get_node("%TutorialButton").get_parent().add_child(toggle)
	var dialog := Window.new()
	dialog.name = "AiPromptHost"
	dialog.title = toggle.text
	dialog.transient = true
	dialog.exclusive = true
	dialog.visible = false
	editor.add_child(dialog)
	dialog.close_requested.connect(dialog.hide)
	var scroll := ScrollContainer.new()
	dialog.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for edge in ["left", "right", "top", "bottom"]: margin.add_theme_constant_override("margin_" + edge, 16)
	scroll.add_child(margin)
	toggle.pressed.connect(func():
		if not recovery.ok:
			recovery.merge(Review.Transaction.new().recover(), true)
			if recovery.ok:
				editor.files = editor.maker.list_files(editor.kind_id)
				editor.widgets.fill_file_list()
		if editor.ai_prompt_panel == null:
			editor.ai_prompt_panel = JsonMakerAiPromptPanel.new()
			margin.add_child(editor.ai_prompt_panel)
			editor.ai_prompt_panel.setup(editor, dialog)
		editor.ai_prompt_panel.open_panel()
		if not recovery.ok:
			editor.ai_prompt_panel._report.text = "仍可生成提示词。发布前需解决以下问题。\n" + recovery.message)
	return dialog

func setup(editor, dialog:Window) -> void:
	_editor = editor
	_dialog = dialog
	dialog.visibility_changed.connect(func():
		if not dialog.visible: _invalidate_review())
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)
	var bar := HFlowContainer.new()
	add_child(bar)
	for label in ["新建", "修改", "另存"]: _mode.add_item(label)
	bar.add_child(_mode)
	bar.add_child(_kind)
	_source.name = "DefinitionSource"
	_source.fit_to_longest_item = false
	_source.custom_minimum_size.x = 240
	bar.add_child(_source)
	_id.placeholder_text = "草稿标识"
	_id.custom_minimum_size.x = 190
	bar.add_child(_id)
	_button(bar, "新草稿", _new_draft)
	_button(bar, "恢复草稿", _resume)
	_add_text(_request, "制作需求", "一句想法就行，例如「做个越打越强的从者」。AI 会补齐细节，有关键歧义时再问你。", 74)
	add_child(_clarify)
	var actions := HFlowContainer.new()
	add_child(actions)
	_button(actions, "生成提示词", _generate)
	_button(actions, "复制提示词", func(): DisplayServer.clipboard_set(_prompt.text))
	_button(actions, "刷新资料与原件", _refresh)
	_add_text(_prompt, "给网页 AI 的资料 · 复制前请检查内容", "这里显示模板、规则和必要示例。", 118, false)
	_add_text(_response, "AI 返回的草稿 JSON", "粘贴完整草稿。导入只保存到草稿区，可修正后再次导入。", 125)
	var buttons := HFlowContainer.new()
	add_child(buttons)
	_button(buttons, "导入并诊断", _submit)
	_button(buttons, "复制修复资料", _repair)
	_review_button = _button(buttons, "请求人工确认", _begin_review)
	_publish_button = _button(buttons, "审阅并发布", _begin_review.bind(true))
	_publish_button.visible = Authoring.Catalog.isolated() or not OS.get_cmdline_user_args().has("--ai-card-baseline")
	_accept_button = _button(buttons, "同意本次差异", _respond_review.bind(true))
	_decline_button = _button(buttons, "拒绝本次差异", _respond_review.bind(false))
	_apply_button = _button(buttons, "应用到积木区", _apply)
	_undo_button = _button(buttons, "撤销应用", _undo)
	_undo_button.disabled = true
	_add_text(_report, "校验结果与原生差异", "尚未检查。应用到编辑器不会写入正式卡库。", 245, false)
	_response.text_changed.connect(func(): _invalidate(); _clarify.reset())
	_request.text_changed.connect(func(): _invalidate(); _prompt.clear())
	_id.text_changed.connect(func(_value): _reset_prompt())
	_kind.item_selected.connect(func(_i): _target_changed())
	_mode.item_selected.connect(func(_i): _target_changed(_selected_base().get("id", "")))
	_source.item_selected.connect(func(_i): _reset_prompt())
	_new_draft()

func _is_definition() -> bool:
	return _kind.selected >= 0 and Authoring.Catalog.Definitions.KINDS.has(_kind.get_selected_metadata())

func _selected_base() -> Dictionary:
	if not _source.visible or _source.selected <= 0: return {}
	return _source.get_selected_metadata()

func _reset_prompt() -> void:
	_invalidate()
	_clarify.reset()
	_prompt.clear()

func _target_changed(source_id := "") -> void:
	_reset_prompt()
	_source.clear()
	_source.visible = _is_definition() and _mode.selected > 0
	_apply_button.visible = not _is_definition()
	_undo_button.visible = _apply_button.visible
	if not _source.visible: return
	_source.add_item("选择原件")
	for row in _api.patch.list_cards(_kind.get_selected_metadata()):
		_source.add_item(row.name)
		_source.set_item_metadata(_source.item_count - 1, {"id":row.id, "version":row.version, "path":[]})
		if row.id == source_id: _source.select(_source.item_count - 1)

func _add_text(box:TextEdit, title:String, hint:String, height:int, editable := true) -> void:
	var label := Label.new()
	label.text = title
	add_child(label)
	box.placeholder_text = hint
	box.editable = editable
	box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.custom_minimum_size.y = height
	add_child(box)

func _button(parent:Control, title:String, callback:Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _invalidate() -> void:
	_result = {}
	_invalidate_review()
	_apply_button.disabled = true
	_report.text = ""

func _invalidate_review() -> void:
	if _review_busy:
		_discard_review = true
		_report.text = ""
	if not _review_request_id.is_empty():
		_review.respond(_review_request_id, false)
	_review = null
	_review_request_id = ""
	_update_review_buttons()

func _update_review_buttons() -> void:
	_review_button.disabled = _review_busy or _result.is_empty() or not _result.ok or _result.preview.is_empty()
	_publish_button.disabled = _review_button.disabled
	_accept_button.text = "同意本次差异"
	_accept_button.disabled = true
	_decline_button.disabled = true

func _new_draft() -> void:
	_id.text = "ai-" + Crypto.new().generate_random_bytes(8).hex_encode()
	_request.text = ""
	_response.text = ""
	_prompt.text = ""
	_refresh()

func _refresh() -> void:
	var previous_kind: String = _kind.get_selected_metadata() if _is_definition() else ""
	var previous_id: String = _selected_base().get("id", "")
	_invalidate()
	_api = Authoring.new()
	_builder = PromptContext.new(_api)
	_base.clear()
	_source_path = _editor.path
	_kind.clear()
	for root in _api.catalog.file_kinds():
		_kind.add_item(root.shown)
		_kind.set_item_metadata(_kind.item_count - 1, root.id)
		if root.id == (_editor.card_kind if previous_kind.is_empty() else previous_kind): _kind.select(_kind.item_count - 1)
	for root in _api.catalog.maker.file_kinds():
		for child in _api.catalog.slots(root.id):
			_kind.add_item(str(root.shown) + " · " + str(_api.catalog.maker.kind_spec(child).shown))
			_kind.set_item_metadata(_kind.item_count - 1, root.id + "/" + child)
	if _editor.path != "":
		var snapshot := _api.patch.library_snapshot()
		if snapshot.ok:
			for row in snapshot.cards:
				if snapshot.paths[row.id] == _editor.path:
					_base = {"id":row.id,"version":row.version,"path":_editor.focus_path.duplicate()}
					break
	if not _is_definition(): _mode.select(0 if _base.is_empty() else 1)
	_target_changed(previous_id)
	_kind.disabled = false
	_prompt.text = ""
	if _editor.dirty: _report.text = "当前编辑尚未保存。修改提示词使用磁盘版，应用前请先处理手工改动。"

func open_panel() -> void:
	if _response.text.is_empty(): _refresh()
	_dialog.popup_centered_clamped(Vector2i(850, 870), 0.94)

func resume_draft(draft_id:String) -> void:
	if _api == null: _refresh()
	_id.text = draft_id.strip_edges()
	_resume()

static func open_with_draft(editor, draft_id:String) -> void:
	var btn := editor.get_node("%TutorialButton").get_parent().get_node_or_null("AiPromptButton") as Button
	if btn != null: btn.pressed.emit()
	if editor.ai_prompt_panel != null:
		editor.ai_prompt_panel.resume_draft(draft_id)

func _input_template() -> Dictionary:
	var mode:String = ["create", "modify", "save_as"][_mode.selected]
	var kind:String = _kind.get_item_metadata(_kind.selected)
	var input := {"draft_id":_id.text.strip_edges(), "card_kind":kind, "host":"", "mode":mode, "request":_request.text}
	if _is_definition():
		if mode != "create":
			input.base = _selected_base()
			if input.base.is_empty():
				_report.text = "请先选择原件。"
				return {}
		return input
	if mode == "create" and kind.contains("/"):
		input.host = kind.get_slice("/", 0)
		input.card_kind = kind.get_slice("/", 1)
	if mode != "create":
		if _base.is_empty() or _editor.path == "" or _editor.path != _source_path or not JsonCodecEncoder.same(_editor.focus_path, _base.path):
			_report.text = "请先打开目标文件和子牌，再刷新资料与原件。"
			return {}
		input.base = _base.duplicate(true)
		input.card_kind = _editor.card_kind
		if not _base.path.is_empty() and _api.catalog.slots(_editor.card_kind).has(_editor.focus_item):
			input.host = _editor.card_kind
			input.card_kind = _editor.focus_item
	return input

func _generate() -> void:
	_invalidate_review()
	var input := _input_template()
	_prompt.text = ""
	if input.is_empty(): return
	if _clarify.visible:
		if _clarify.answer.text.strip_edges().is_empty() and _result.get("code") == "clarification":
			_report.text = "请补充回答，或直接写「按建议来」。"
			_clarify.answer.grab_focus()
			return
		input.request = _clarify.merged_request(_request.text)
	var text:String = _builder.build(input)
	if text.begins_with("unknown："):
		_report.text = text
		return
	if _clarify.visible:
		_reset_prompt()
		_request.text = input.request
		_response.text = ""
		_report.text = "请复制新提示词发给网页 AI，再把返回的 JSON 粘回来导入。"
	_prompt.text = text

func _submit() -> void:
	_invalidate()
	var input := _input_template()
	if input.is_empty(): return
	var parsed := Templates.parse_reply(_response.text, input)
	if not parsed.ok:
		_report.text = parsed.message
		return
	var reply:Dictionary = parsed.input
	var result := _api.submit(reply, _revisions.get(reply.draft_id))
	if result.code == "stale_environment" and reply.kind == "material_request":
		# 只用当前目标重新查询，不保存旧版本的回复，也不沿用其中的资源和假设。
		_supplement(input, reply.content, "版本不符，未保存旧回复。已按当前资料重新查询。")
		return
	if result.draft.has("revision"): _revisions[reply.draft_id] = result.draft.revision
	_present(result)

func _resume() -> void:
	_invalidate()
	var saved := _api.store.load_draft(_id.text.strip_edges())
	if not saved.ok:
		_report.text = saved.message
		return
	var meta:Dictionary = saved.draft.metadata
	if meta.mode != "create" and not Authoring.Catalog.Definitions.KINDS.has(meta.card_kind):
		var snapshot := _api.patch.library_snapshot()
		if not snapshot.ok or snapshot.paths.get(meta.base.id) != _editor.path or not JsonCodecEncoder.same(meta.base.path, _editor.focus_path):
			_report.text = "请先打开草稿对应的原卡和子牌，再恢复。"
			return
		_base = meta.base.duplicate(true)
		_source_path = _editor.path
	_revisions[meta.draft_id] = saved.draft.revision
	_request.text = meta.request
	_response.text = JSON.stringify(meta.merged({"content":saved.draft.content}), "\t", false, true)
	_mode.select(["create", "modify", "save_as"].find(meta.mode))
	for i in _kind.item_count:
		if _kind.get_item_metadata(i) == (meta.card_kind if meta.host == "" else meta.host + "/" + meta.card_kind): _kind.select(i)
	_target_changed("" if meta.mode == "create" else meta.base.id)
	_present(_api.evaluate(saved.draft))

func _present(result:Dictionary) -> void:
	_result = result
	_invalidate_review()
	_apply_button.disabled = not result.ok or result.preview.is_empty()
	_report.text = Templates.describe(result)
	_clarify.reset()
	if result.code == "clarification":
		_prompt.text = ""
		_clarify.present(result.draft.content)
	if result.code == "material_request":
		_supplement(result.draft.metadata, result.draft.content, _report.text)

func _supplement(input:Dictionary, content:Dictionary, message:String) -> void:
	var text := _builder.build(input, content)
	var failed := text.begins_with("unknown：")
	_prompt.text = "" if failed else text
	_report.text = text if failed else message + "\n请将更新后的提示词发给 AI，继续生成草稿。"

func _begin_review(publish := false) -> void:
	if publish and not _publish_button.visible: return
	if _review_button.disabled or not _dialog.visible or not _same_target(): return
	_invalidate_review()
	_published_page = _target_page() if publish else null
	if publish and ((_published_page != null and _published_page.dirty) or _editor.tutorial_practice):
		_report.text = "请先处理未保存的编辑或退出教程，再发布。"
		return
	_start_review(null, "", _result.draft.duplicate(true), publish)

func _target_page():
	if not _is_definition(): return _editor
	var page = _editor.get_node({"map":"MapEditor", "ruleset":"RulesetEditor", "game_mode":"ModeEditor"}[_kind.get_selected_metadata()])
	var file := Authoring.Catalog.Definitions.target(Authoring.Catalog.data_root(), _kind.get_selected_metadata(), _result.preview.card.id)
	return page if page.form.matches(file) else null

func _respond_review(accepted:bool) -> void:
	if _review_busy or _review == null or _review_request_id.is_empty(): return
	if accepted:
		if _dialog.visible and _same_target(): _start_review(_review, _review_request_id, {})
		return
	_report.text = _review.respond(_review_request_id, false).message
	_review_request_id = ""
	_invalidate_review()

func _start_review(review:Review, request_id:String, draft:Dictionary, publish := false) -> void:
	_review = null
	_review_request_id = ""
	_review_busy = true
	_discard_review = false
	_update_review_buttons()
	_report.text = "正在生成审阅差异…" if request_id.is_empty() else "正在复核草稿和资源…"
	_report.scroll_vertical = 0
	_run_review(get_tree(), review, request_id, draft, _finish_review.bind(publish), publish)

# 只把独占的审阅会话和草稿快照交给工作线程。面板销毁后仍由主循环回收任务。
static func _run_review(tree:SceneTree, review:Review, request_id:String, draft:Dictionary, done:Callable, publish:bool) -> void:
	var output := {}
	var task := WorkerThreadPool.add_task(func():
		if request_id.is_empty():
			var session := Review.new(Authoring.new(), publish)
			output.result = session.begin(draft.metadata.draft_id, draft)
			output.session = session
		else:
			output.result = review.respond(request_id, true)
	, false, "AI card review")
	if task >= 0:
		# 仅整个引擎退出时等待，避免脚本资源先于后台审阅释放。
		var join := func(): WorkerThreadPool.wait_for_task_completion(task)
		tree.root.tree_exiting.connect(join, CONNECT_ONE_SHOT)
		while not WorkerThreadPool.is_task_completed(task): await tree.process_frame
		tree.root.tree_exiting.disconnect(join)
		join.call()
	if done.is_valid(): done.call(output.get("session"), output.get("result", {}))

func _finish_review(session:Review, result:Dictionary, publish:bool) -> void:
	_review_busy = false
	_update_review_buttons()
	if result.get("code") == "published" and is_inside_tree():
		var message := "发布成功。请重新打开目标文件查看磁盘版本。"
		if _published_page != null and _published_page != _editor and not _published_page.dirty:
			_published_page.open_path(_published_page.path)
			message = "发布成功，已刷新对应编辑页。"
		_editor.files = _editor.maker.list_files(_editor.kind_id)
		_editor.widgets.fill_file_list()
		_refresh()
		_report.text = message + "请求号 " + result.request_id
		return
	if _discard_review or not is_inside_tree() or not _dialog.visible or not _same_target(): return
	_report.text = result.get("message", "审阅失败，请重试。")
	_report.scroll_vertical = 0
	if session != null and result.get("ok", false):
		_review = session
		_review_request_id = result.request_id
		if publish: _accept_button.text = "同意并写入内容库"
		_accept_button.disabled = false
		_decline_button.disabled = false

func _same_target() -> bool:
	var meta:Dictionary = _result.draft.metadata
	if meta.mode == "create": return true
	if _is_definition(): return JsonCodecEncoder.same(_selected_base(), meta.base)
	if _editor.path == _source_path and JsonCodecEncoder.same(_editor.focus_path, meta.base.path): return true
	_invalidate()
	_report.text = "目标已切换，请重新选择原卡和子牌。"
	return false

func _repair() -> void:
	if _result.is_empty(): return
	DisplayServer.clipboard_set(_builder.repair(_request.text, _result.diagnostics))

func _apply() -> void:
	if _result.is_empty() or _apply_button.disabled or not _same_target(): return
	_invalidate_review()
	if _editor.dirty or _editor.tutorial_practice:
		_report.text = "请先处理当前未保存的改动或退出教程。草稿仍保留在本地。"
		return
	var draft:Dictionary = _result.draft
	var current := Authoring.new()
	var saved := current.store.load_draft(draft.metadata.draft_id)
	if not saved.ok or saved.draft.revision != draft.revision:
		_apply_button.disabled = true
		_report.text = "草稿已变化，请先恢复并重新审阅。"
		return
	var check := current.evaluate(saved.draft)
	if not check.ok or check.preview.text != _result.preview.text:
		_present(check)
		_apply_button.disabled = true
		_report.text += "\n预览有变化，请重新导入。"
		return
	_before = Templates.snapshot(_editor)
	Templates.install(_editor, check.preview)
	_applied = _editor.data
	_undo_button.disabled = false
	_dialog.hide()

func _undo() -> void:
	_invalidate_review()
	if _before.is_empty(): return
	if not is_same(_editor.data, _applied) or _editor.history_index != 0 or not _editor.dirty:
		_report.text = "应用后已编辑或切换文件，不能覆盖后续工作。"
		return
	Templates.restore(_editor, _before)
	_before = {}
	_applied = null
	_undo_button.disabled = true
	_dialog.hide()
