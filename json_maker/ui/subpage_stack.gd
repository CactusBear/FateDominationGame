class_name JsonMakerSubpageStack
extends RefCounted

## 通用多级面包屑子页栈（S2 + B-03 + B-05）：
## 统一承接：本体卡、子牌、build_card.card_data、servant.specials.ATTACKS 内联攻击牌、
## 双面卡 faces[i]（mode="face"）与 build_effect.effect_data（mode="effect"）。
## 同时保持 focus_path / focus_item / sub_entries 与现有教程和左侧子牌栏 100% 兼容。

var ui
# 每一帧：{path: Array, item: String, mode: "card"|"face"|"effect", label: String, base_kind: String}
var stack:Array = []


func _init(owner_ui) -> void:
	ui = owner_ui


func reset_to_root() -> void:
	stack.clear()
	ui.focus_path = []
	ui.focus_item = ""


func current_frame() -> Dictionary:
	if stack.is_empty():
		return {"path": ui.focus_path, "item": ui.focus_item, "mode": "card", "label": "本体", "base_kind": ui.card_kind}
	return stack.back()


func current_mode() -> String:
	return str(current_frame().get("mode", "card"))


func focus_obj():
	var node = ui.data
	for part in ui.focus_path:
		if node is Dictionary and node.has(part):
			node = node[part]
		elif node is Array and part is int and part < node.size():
			node = node[part]
		else:
			return null
	return node


func focus_spec() -> Dictionary:
	var frame := current_frame()
	var mode = str(frame.get("mode", "card"))
	if mode == "effect":
		return ui.maker.item_spec("effect")
	if mode == "face":
		var base_id = str(frame.get("base_kind", ui.card_kind))
		var base_spec:Dictionary = (ui.maker.kind_spec(base_id) if ui.maker.types.get("kinds", {}).has(base_id) else ui.maker.item_spec(base_id)).duplicate(true)
		base_spec.erase("identity")
		base_spec["fields"] = base_spec.get("fields", []).filter(func(f): return str(f.get("key", "")) != "faces")
		return base_spec
	return ui.maker.kind_spec(ui.card_kind) if ui.focus_path.is_empty() else ui.maker.item_spec(ui.focus_item)


func effective_card_kind() -> String:
	var frame := current_frame()
	if str(frame.get("mode", "card")) == "face":
		return str(frame.get("base_kind", ui.card_kind))
	return ui.card_kind if ui.focus_path.is_empty() else ui.focus_item


func focus_to(target_path:Array, item_id:String, mode := "card", label := "", push := false, base_kind := "") -> void:
	if ui.data != null:
		ui._commit()
	if target_path.is_empty():
		stack.clear()
	else:
		var frame := {
			"path": target_path.duplicate(),
			"item": item_id,
			"mode": mode,
			"label": label,
			"base_kind": base_kind if base_kind != "" else (ui.card_kind if item_id == "" else item_id)
		}
		if push:
			stack.append(frame)
		else:
			stack = [frame]
	ui.focus_path = target_path.duplicate()
	ui.focus_item = item_id
	ui._load_effects()
	ui._refresh_all()
	ui._set_status("正在编辑：" + _frame_title(current_frame()))


func pop_to(depth:int) -> void:
	if ui.data != null:
		ui._commit()
	if depth <= 0:
		reset_to_root()
	else:
		stack = stack.slice(0, depth)
		var top:Dictionary = stack.back()
		ui.focus_path = (top.path as Array).duplicate()
		ui.focus_item = str(top.item)
	ui._load_effects()
	ui._refresh_all()
	ui._set_status("正在编辑：" + _frame_title(current_frame()))


func pop_one() -> void:
	pop_to(maxi(0, stack.size() - 1))


func enter_face(owner_obj:Dictionary, faces_key:String, face_index:int) -> void:
	ui._commit()
	var at = path_to(ui.data, owner_obj, [])
	if at == null:
		ui._set_status("没找到这张卡的翻面位置")
		return
	var target:Array = (at as Array) + [faces_key, face_index]
	var base_kind := effective_card_kind()
	focus_to(target, base_kind, "face", "第 %d 面" % (face_index + 1), true, base_kind)


func enter_embedded_effect(effect_dict:Dictionary) -> void:
	ui._commit()
	var at = path_to(ui.data, effect_dict, [])
	if at == null:
		ui._set_status("没找到这条内嵌效果的位置")
		return
	var nm = str(effect_dict.get("shown_effect_name", effect_dict.get("effect_name", "内嵌效果")))
	focus_to(at as Array, "effect", "effect", "内嵌效果：" + nm, true, effective_card_kind())


func focus_custom_card(card:Dictionary, kind:String) -> void:
	var at = path_to(ui.data, card, [])
	if at == null:
		ui._set_status("没找到这张自定义牌")
		return
	var shown = str(ui.maker.kind_spec(kind).get("shown", "牌"))
	focus_to(at as Array, kind, "card", "自定义" + shown, true, kind)


func ensure_valid_after_restore() -> void:
	while not stack.is_empty():
		ui.focus_path = (stack.back().path as Array).duplicate()
		ui.focus_item = str(stack.back().item)
		if focus_obj() is Dictionary:
			return
		stack.pop_back()
	reset_to_root()


func paint_breadcrumb(parent:Node) -> void:
	if ui.focus_path.is_empty():
		return
	var bar := HFlowContainer.new()
	bar.name = "BreadcrumbBar"
	var root_btn := Button.new()
	root_btn.text = "← 本体" if stack.size() <= 1 else "本体"
	root_btn.pressed.connect(func(): ui.call_deferred("focus_to", [], ""))
	bar.add_child(root_btn)
	for i in stack.size():
		bar.add_child(ui._label(" › ", 13, ui.HINT))
		var idx := i + 1
		var frame:Dictionary = stack[i]
		var title := _frame_title(frame)
		if i == stack.size() - 1:
			bar.add_child(ui._label(title, 14, ui.C_GOLD))
		else:
			var btn := Button.new()
			btn.text = title
			btn.flat = true
			btn.add_theme_color_override("font_color", ui.C_GOLD2)
			btn.pressed.connect(func(): pop_to(idx))
			bar.add_child(btn)
	if stack.size() > 1:
		var back_one := Button.new()
		back_one.text = "↑ 返回上一级"
		back_one.pressed.connect(func(): pop_one())
		bar.add_child(back_one)
	parent.add_child(bar)


func _frame_title(frame:Dictionary) -> String:
	var mode = str(frame.get("mode", "card"))
	if mode == "face":
		return str(frame.get("label", "翻面"))
	if mode == "effect":
		var obj = focus_obj()
		var nm = str(obj.get("shown_effect_name", obj.get("effect_name", ""))) if obj is Dictionary else ""
		return "内嵌效果" + ("：" + nm if nm != "" else "")
	if (frame.get("path", []) as Array).is_empty():
		return "本体"
	var item_id = str(frame.get("item", ""))
	var shown = str(ui.maker.item_spec(item_id).get("shown", "子牌"))
	return shown + "：" + ui._owner_name(focus_obj(), str(frame.get("label", "子牌")))


# =============== 左侧子牌栏列表 ===============

func sub_entries() -> Array:
	var out:Array = []
	if not ui.data is Dictionary:
		return out
	out.append({"path": [], "item": "", "mode": "card", "shown": "本体：" + ui._owner_name(ui.data, str(ui.maker.kind_spec(ui.card_kind).get("shown", "卡"))), "depth": 0})
	var spec = ui.maker.kind_spec(ui.card_kind)
	if ui.data.get("faces") is Array:
		for fi in (ui.data.faces as Array).size():
			var face = ui.data.faces[fi]
			if face is Dictionary:
				out.append({"path": ["faces", fi], "item": ui.card_kind, "mode": "face", "shown": "　第 %d 面 · %s" % [fi + 1, ui._owner_name(face, "翻面")], "depth": 1})
	for group in spec.get("groups", []):
		if ui.data.get(group.key) is Dictionary:
			for item in group.get("lists", []):
				_sub_entries_of(ui.data[group.key], item, [str(group.key)], out)
	for item in spec.get("lists", []):
		if str(item.key) != "effects":
			_sub_entries_of(ui.data, item, [], out)
	for hit in ui.maker.custom_cards(ui.data):
		var at = path_to(ui.data, hit.card, [])
		if at != null:
			var kind_shown = str(ui.maker.kind_spec(str(hit.kind)).get("shown", "牌"))
			out.append({"path": at, "item": str(hit.kind), "mode": "card", "shown": "　自定义" + kind_shown + " · " + ui._owner_name(hit.card, "还没起名"), "depth": 1})
	return out


func _sub_entries_of(owner:Dictionary, item:Dictionary, base:Array, out:Array) -> void:
	var item_id = str(item.get("item", ""))
	var inline_item = str(item.get("inline_item", ""))
	if not owner.get(item.key) is Array:
		return
	var list:Array = owner[item.key]
	if inline_item != "":
		for i in list.size():
			if list[i] is Dictionary:
				var p := base.duplicate()
				p.append(str(item.key))
				p.append(i)
				out.append({"path": p, "item": inline_item, "mode": "card", "shown": "　内联攻击牌 · " + ui._owner_name(list[i], "第 " + str(i + 1) + " 张"), "depth": 1})
		return
	if not has_own_page(item_id):
		return
	for i in list.size():
		if list[i] is Dictionary:
			var p := base.duplicate()
			p.append(str(item.key))
			p.append(i)
			var shown = str(ui.maker.item_spec(item_id).get("shown", item.shown))
			out.append({"path": p, "item": item_id, "mode": "card", "shown": "　" + shown + " · " + ui._owner_name(list[i], "第 " + str(i + 1) + " 个"), "depth": 1})


func has_own_page(item_id:String) -> bool:
	for inner in ui.maker.item_spec(item_id).get("lists", []):
		if str(inner.key) == "effects":
			return true
	return false


func rebuild_sub_list() -> void:
	ui.sub_list.clear()
	ui.sub_entries = sub_entries()
	for entry in ui.sub_entries:
		ui.sub_list.add_item(entry.shown)
		if entry.path == ui.focus_path:
			ui.sub_list.select(ui.sub_list.item_count - 1)


func focus_entry(index:int) -> void:
	if index < 0 or index >= ui.sub_entries.size():
		return
	var e:Dictionary = ui.sub_entries[index]
	focus_to(e.path, str(e.item), str(e.get("mode", "card")), str(e.shown).strip_edges(), false, str(e.item) if str(e.item) != "" else ui.card_kind)


func path_to(node, target, base:Array):
	if is_same(node, target):
		return base
	if node is Dictionary:
		for key in node:
			if node[key] is Dictionary or node[key] is Array:
				var found = path_to(node[key], target, base + [key])
				if found != null:
					return found
	elif node is Array:
		for i in node.size():
			if node[i] is Dictionary or node[i] is Array:
				var found = path_to(node[i], target, base + [i])
				if found != null:
					return found
	return null
