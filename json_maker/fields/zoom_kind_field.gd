extends RefCounted

# 图片放大方式 zoom_kind：可选值来自 types.json 顶层 zoom_kinds；第 0 项「未设」= 删键。

const LABELS := {
	"card": "card（卡面）",
	"avatar": "avatar（头像）",
	"token": "token（指示物/状态）"
}


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var kinds:Array = ui.maker.types.get("zoom_kinds", ["card", "avatar", "token"])
	var cur = str(obj.get(key, ""))
	var menu := OptionButton.new()
	menu.name = "ZoomKindMenu"
	menu.add_item("未设（随图位自动推导）")
	menu.set_item_metadata(0, "")
	for k in kinds:
		var ks := str(k)
		menu.add_item(str(LABELS.get(ks, ks)))
		menu.set_item_metadata(menu.item_count - 1, ks)
	if cur != "" and not kinds.has(cur):
		menu.add_item(cur + "（未知值）")
		menu.set_item_metadata(menu.item_count - 1, cur)
	for i in menu.item_count:
		if str(menu.get_item_metadata(i)) == cur:
			menu.selected = i
	menu.item_selected.connect(func(i):
		var v = str(menu.get_item_metadata(i))
		if v == "":
			obj.erase(key)
		else:
			obj[key] = v
		ui._changed())
	row.add_child(menu)
