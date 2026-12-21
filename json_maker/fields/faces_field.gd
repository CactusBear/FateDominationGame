extends RefCounted

# 双面/多面卡（faces）：每面通过通用面包屑子页栈进入完整卡面与效果编辑页。
# 支持新增（深拷贝本体字段与效果）、编辑此面、复制、上移/下移、删除；不再存在只读死胡同。


func build(ui, row:Control, obj:Dictionary, key:String, _field:Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "FacesBox"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	if obj.has(key) and not obj[key] is Array:
		var fix := HBoxContainer.new()
		fix.add_child(ui._hint("其他面（faces）应为列表，当前格式异常。"))
		var reset := Button.new()
		reset.text = "清空异常值"
		reset.pressed.connect(func():
			obj.erase(key)
			ui._changed()
			ui.call_deferred("focus_to", ui.focus_path, ui.focus_item))
		fix.add_child(reset)
		box.add_child(fix)
		return
	var faces:Array = obj[key] if obj.get(key) is Array else []
	if faces.is_empty():
		box.add_child(ui._hint("还没有其他面。点击下方按钮新增翻面（将完整包含卡面与效果编辑）。"))
	for i in faces.size():
		if not faces[i] is Dictionary:
			continue
		var idx := i
		var face:Dictionary = faces[i]
		var line := HBoxContainer.new()
		var eff_cnt:int = face.get("effects", []).size() if face.get("effects") is Array else 0
		var title = "第 %d 面：%s（%d 条效果）" % [i + 1, ui._owner_name(face, "未命名"), eff_cnt]
		var lbl = ui._label(title, 13)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(lbl)

		var edit_btn := Button.new()
		edit_btn.name = "FaceEdit_%d" % i
		edit_btn.text = "✎ 编辑此面"
		edit_btn.pressed.connect(func(): ui.enter_face(obj, key, idx))
		line.add_child(edit_btn)

		var dup_btn := Button.new()
		dup_btn.text = "复制"
		dup_btn.pressed.connect(func():
			faces.insert(idx + 1, face.duplicate(true))
			ui._changed()
			ui.call_deferred("focus_to", ui.focus_path, ui.focus_item))
		line.add_child(dup_btn)

		if idx > 0:
			var up := Button.new()
			up.text = "↑"
			up.pressed.connect(func():
				var tmp = faces[idx - 1]
				faces[idx - 1] = faces[idx]
				faces[idx] = tmp
				ui._changed()
				ui.call_deferred("focus_to", ui.focus_path, ui.focus_item))
			line.add_child(up)
		if idx < faces.size() - 1:
			var dn := Button.new()
			dn.text = "↓"
			dn.pressed.connect(func():
				var tmp = faces[idx + 1]
				faces[idx + 1] = faces[idx]
				faces[idx] = tmp
				ui._changed()
				ui.call_deferred("focus_to", ui.focus_path, ui.focus_item))
			line.add_child(dn)

		var remove := Button.new()
		remove.text = "删除"
		remove.pressed.connect(func():
			obj[key].remove_at(idx)
			if obj[key].is_empty():
				obj.erase(key)
			ui._changed()
			ui.call_deferred("focus_to", ui.focus_path, ui.focus_item))
		line.add_child(remove)
		box.add_child(line)

	var add := Button.new()
	add.name = "FaceAdd"
	add.text = "＋ 加一面（深拷贝当前面与效果）"
	add.pressed.connect(func():
		var face = _clone_face_from(obj, key, ui._focus_spec())
		if not obj.get(key) is Array:
			obj[key] = []
		obj[key].append(face)
		var new_idx:int = obj[key].size() - 1
		ui._changed()
		ui.enter_face(obj, key, new_idx))
	box.add_child(add)


static func _clone_face_from(obj:Dictionary, faces_key:String, spec:Dictionary) -> Dictionary:
	var face := {}
	for f in spec.get("fields", []):
		var k = str(f.get("key", ""))
		if k == "" or k == faces_key or k == str(spec.get("identity", "")):
			continue
		if obj.has(k):
			var v = obj[k]
			face[k] = v.duplicate(true) if v is Dictionary or v is Array else v
	if obj.get("effects") is Array:
		face["effects"] = (obj["effects"] as Array).duplicate(true)
	return face
