extends RefCounted

const Store = preload("res://scripts/ai_card/draft_store.gd")

static func parse_reply(text:String, expected:Dictionary) -> Dictionary:
	if text.to_utf8_buffer().size() > Store.MAX_BYTES: return {"ok":false, "message":"草稿超过大小限制"}
	var json := JSON.new()
	if json.parse(text) != OK:
		return {"ok":false, "message":"第 %d 行 JSON 错误 · %s" % [json.get_error_line(), json.get_error_message()]}
	var value = json.data
	if not value is Dictionary: return {"ok":false, "message":"需要完整的 JSON 草稿对象"}
	for key in ["draft_id", "card_kind", "host", "mode", "base"]:
		if not JsonCodecEncoder.same(value.get(key), expected.get(key)):
			return {"ok":false, "message":"%s 与当前目标不符，请重新生成提示词" % key}
	value.request = expected.request
	return {"ok":true, "input":value}

static func describe(result:Dictionary) -> String:
	var lines := PackedStringArray()
	match result.code:
		"material_request": lines.append("需要更多资料。请检查上方补充提示词后复制。")
		"clarification": lines.append("需求待澄清 · " + JSON.stringify(result.draft.content))
		"capability_gap": lines.append("当前规则无法表达 · " + JSON.stringify(result.draft.content))
		_: lines.append("校验通过，可审阅差异，尚未发布" if result.ok else result.message)
	for item in result.diagnostics:
		lines.append("%s · %s %s\n预期 %s，实际 %s。%s" % [item.severity, item.code, JSON.stringify(item.path), str(item.expected), str(item.actual), item.suggestion])
	for change in result.preview.get("changes", []):
		lines.append("%s %s\n%s → %s" % [change.op, JSON.stringify(change.path), JSON.stringify(change.before), JSON.stringify(change.after)])
	for step in result.get("mapping", []):
		if not step.get("preserved", false): lines.append("积木 %s → %s" % [JSON.stringify(step.path), JSON.stringify(step.native_path)])
	return "\n".join(lines)

static func snapshot(ui) -> Dictionary:
	var state := {}
	for key in ["data", "path", "original", "style", "dirty", "card_kind", "kind_id", "card_pack", "history", "history_index", "focus_path", "focus_item", "selected_effect"]:
		state[key] = ui.get(key)
	state.stack = ui.subpage.stack
	return state.duplicate(true)

static func _select(ui, kind:String) -> void:
	for i in ui.kind_button.item_count:
		if ui.kind_button.get_item_metadata(i) == kind:
			ui.kind_button.select(i)
			ui._select_kind(i)
			return

static func install(ui, preview:Dictionary) -> void:
	_select(ui, preview.kind)
	ui.card_kind = preview.kind
	ui.path = ""
	ui.style = {}
	ui.original = null
	ui.data = preview.card.duplicate(true)
	ui.subpage.reset_to_root()
	ui._load_effects()
	ui._refresh_all()
	ui.dirty = true
	ui._reset_history("应用 AI 草稿", false)
	ui._set_status("已应用到积木区，尚未写入正式 JSON。可在 AI 制卡中撤销应用。")

static func restore(ui, state:Dictionary) -> void:
	_select(ui, state.kind_id)
	for key in state:
		if key != "stack": ui.set(key, state[key])
	ui.subpage.stack = state.stack
	ui._load_effects()
	ui._refresh_all()
	ui.history_layout.paint_history()
	ui._set_status("已撤销 AI 应用，恢复原编辑内容。")
