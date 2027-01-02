extends RefCounted

## 联机和旧回放只保留公开文本。仅在显示时着色，不解析玩家输入的 BBCode。
const TITLE := Color("f6d38a")
const NORMAL := Color("e2e5ef")

static func render(entries: RichTextLabel, lines: PackedStringArray) -> void:
	entries.bbcode_enabled = false
	entries.clear()
	for i in lines.size():
		if i > 0:
			entries.add_text("\n\n")
		var text := lines[i]
		var split := text.find("] ") if text.begins_with("[第") else -1
		if split >= 0:
			entries.push_color(Color("acb4c9"))
			entries.add_text(text.left(split + 2))
			entries.pop()
			text = text.substr(split + 2)
		entries.push_color(_color(text))
		entries.add_text(text)
		entries.pop()
	entries.scroll_to_line(0)

static func _color(text: String) -> Color:
	if text.begins_with("══"):
		return TITLE
	if "发动【" in text or "发动效果：" in text or " 选择【" in text:
		return Color("dcb4ff")
	if "被淘汰" in text or "战果 -" in text or "失去魔力" in text:
		return Color("ff9896")
	if "战果 +" in text or "完成战斗结算" in text or "对局结束" in text:
		return TITLE
	if "魔力 +" in text or "支付魔力" in text:
		return Color("7ce5cd")
	if " 部署至【" in text or " 移动至【" in text:
		return Color("8dcaff")
	if "使用令咒" in text or "解放真名" in text or "隐藏真名" in text:
		return Color("ffabc8")
	if " 打出" in text or " 完成常规出牌" in text:
		return Color("ffbc85")
	return NORMAL
