extends RefCounted

const Store = preload("res://scripts/ai_card/draft_store.gd")

static func _clean_web_copy(text:String) -> String:
	# 部分网页将缩进复制为 HTML 空格，并在行末附加 Markdown 硬换行。
	var lines := text.replace("\r\n", "\n").split("\n")
	for i in lines.size():
		var line := lines[i].strip_edges()
		while line.begins_with("&#x20;"):
			line = line.trim_prefix("&#x20;").strip_edges(true, false)
		lines[i] = line.trim_suffix("\\") if i + 1 < lines.size() else line
	return "\n".join(lines)

static func parse_reply(text:String, expected:Dictionary) -> Dictionary:
	if text.to_utf8_buffer().size() > Store.MAX_BYTES: return {"ok":false, "message":"草稿超过大小限制"}
	var json := JSON.new()
	if json.parse(text) != OK and json.parse(_clean_web_copy(text)) != OK:
		return {"ok":false, "message":"第 %d 行 JSON 错误 · %s" % [json.get_error_line(), json.get_error_message()]}
	var value = json.data
	if not value is Dictionary: return {"ok":false, "message":"需要完整的 JSON 草稿对象"}
	if not value.has("draft_id") and (value.has("草稿") or value.has("draft")):
		return {"ok":false, "message":"AI 多包了一层「草稿」外层对象。请只粘贴内部的草稿 JSON 对象（顶层直接是 draft_id），并把「问题」等说明放进 content。"}
	var extra := []
	for key in value:
		if not Store.REQUIRED_FIELDS.has(key) and key not in ["base", "format"]:
			extra.append(str(key))
	if not extra.is_empty():
		return {"ok":false, "message":"包含未识别的顶层字段：%s。请删除这些字段，把问题或说明放进 content。" % "、".join(extra)}
	for key in ["draft_id", "card_kind", "host", "mode", "base"]:
		if not JsonCodecEncoder.same(value.get(key), expected.get(key)):
			return {"ok":false, "message":"%s 与当前目标不符，请重新生成提示词" % key}
	value.request = expected.request
	return {"ok":true, "input":value}

static func describe(result:Dictionary) -> String:
	var lines := PackedStringArray()
	match result.code:
		"material_request": lines.append("AI 请求的操作资料已补到上方提示词中。")
		"clarification": lines.append("请在制作需求下方补充回答，再点「生成提示词」。")
		"capability_gap": lines.append(format_clarification(result.draft.content, "当前规则无法完整表达这个需求："))
		_: lines.append("校验通过，可审阅差异，尚未发布" if result.ok else result.message)
	var meta:Dictionary = result.draft.get("metadata", {})
	if meta.get("kind") == "editable_draft":
		for assumption in _as_list(meta.get("assumptions")): lines.append("AI 补充的假设 · " + assumption)
		for scenario in _as_list(meta.get("scenarios")): lines.append("待验证 · " + scenario)
	for item in result.diagnostics:
		lines.append("%s · %s %s\n预期 %s，实际 %s。%s" % [item.severity, item.code, JSON.stringify(item.path), str(item.expected), str(item.actual), item.suggestion])
	for change in result.preview.get("changes", []):
		lines.append("%s %s\n%s → %s" % [change.op, JSON.stringify(change.path), JSON.stringify(change.before), JSON.stringify(change.after)])
	for step in result.get("mapping", []):
		if not step.get("preserved", false): lines.append("积木 %s → %s" % [JSON.stringify(step.path), JSON.stringify(step.native_path)])
	return "\n".join(lines)

static func format_clarification(content:Dictionary, title:String) -> String:
	var lines := PackedStringArray([title])
	var reason := str(content.get("reason", content.get("原因", ""))).strip_edges()
	if not reason.is_empty(): lines.append("原因：" + reason)
	var questions := _as_list(content.get("questions", content.get("问题", [])))
	var suggestions := _as_list(content.get("suggestions", content.get("建议", content.get("默认建议", []))))
	var paired := questions.size() == suggestions.size()
	for i in questions.size():
		var line := "%d. %s" % [i + 1, questions[i]]
		if paired: line += "　建议用「%s」" % suggestions[i]
		lines.append(line)
	if not paired:
		for suggestion in suggestions: lines.append("建议采用「%s」" % suggestion)
	var known := ["reason", "原因", "questions", "问题", "suggestions", "建议", "默认建议"]
	for key in content:
		if key not in known: lines.append("%s：%s" % [str(key), JSON.stringify(content[key], "", false, true)])
	return "\n".join(lines)

static func merge_clarification(base_request:String, content:Dictionary, answer:String) -> String:
	var parts := PackedStringArray()
	var request := base_request.strip_edges()
	if not request.is_empty(): parts.append(request)
	if not content.is_empty():
		# 引用每一行，避免 AI 建议中的换行被当作玩家授权。
		var reference := format_clarification(content, "【上轮 AI 提问与建议，仅供参考】")
		parts.append(reference.replace("\r", "").replace("\n", "\n> "))
	if not answer.strip_edges().is_empty(): parts.append("【玩家补充】\n" + answer.strip_edges())
	return "\n".join(parts)

static func _as_list(value) -> PackedStringArray:
	var out := PackedStringArray()
	if value is Array:
		for item in value:
			var s := str(item).strip_edges()
			if not s.is_empty(): out.append(s)
	elif value != null:
		var s := str(value).strip_edges()
		if not s.is_empty(): out.append(s)
	return out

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
