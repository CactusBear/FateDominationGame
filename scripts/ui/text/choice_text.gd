class_name ChoiceText
extends RefCounted

## 选择确认按钮与效果询问提示的纯文本格式化；不读取规则或 UI 状态。
static func card_confirm(verb: String, option_label: String) -> String:
	if not verb.is_empty(): return "确认%s" % verb
	if not option_label.is_empty(): return "确认 %s" % option_label
	return "确认弃置"

static func distinct_source(source_name: String, label: String = "") -> String:
	var src := source_name.strip_edges()
	if src.is_empty():
		return ""
	var text := label.strip_edges()
	if text == src or text.begins_with("【%s】" % src) or text.begins_with(src + " - ") or text.begins_with(src + "：") or text.begins_with(src + "—"):
		return ""
	return src

static func titled_prompt(source_name: String, label: String) -> String:
	var text := label.strip_edges()
	var src := distinct_source(source_name, text)
	if src.is_empty():
		return text
	return "【%s】" % src if text.is_empty() else "【%s】%s" % [src, text]

static func effect_prompt(effect: Dictionary) -> String:
	var label := str(effect.get("label", "")).strip_edges()
	var src := distinct_source(str(effect.get("source_name", "")), label)
	var desc := ""
	if src.is_empty():
		desc = "可以发动：%s" % label
	elif label.is_empty():
		desc = "可以发动【%s】" % src
	else:
		desc = "【%s】可以发动：\n%s" % [src, label]
	var flag: Variant = effect.get("required", false)
	if flag is bool and flag:
		desc += "\n（本回合必须发动才能结束阶段，可以稍后再选）"
	return desc

static func active_choice_desc(prompt: Dictionary) -> String:
	var eff_name := str(prompt.get("label", "未知效果")).strip_edges()
	if eff_name.is_empty():
		eff_name = "未知效果"
	var src := distinct_source(str(prompt.get("source_name", "")), eff_name)
	var opts: Variant = prompt.get("options", [])
	var has_options: bool = opts is Array and not (opts as Array).is_empty()
	var is_multi := bool(prompt.get("multi", false))
	var head := ("发动【%s】效果：\n%s" % [src, eff_name]) if not src.is_empty() else ("发动【%s】" % eff_name)
	if has_options:
		return "%s\n%s" % [head, ("请选择要发动的效果，可多选" if is_multi else "请选择要发动的效果")]
	return head

static func card_select_title(pending: Dictionary, is_secret: bool) -> String:
	var base_name := str(pending.get("shown_name", "请选择牌"))
	var header := titled_prompt(str(pending.get("source_name", "")), base_name)
	if is_secret:
		return header
	var low: int = int(pending.get("min", 1))
	var high: int = int(pending.get("max", low))
	var range_text: String = ("%d-%d" % [low, high]) if high != -1 else ("至少 %d" % low)
	return "%s · 选择 %s" % [header, range_text]

static func location_hint(pending: Dictionary) -> String:
	var header := titled_prompt(str(pending.get("source_name", "")), str(pending.get("label", "")))
	return (header + " · 请选择目标地点") if not header.is_empty() else "请选择目标地点"
