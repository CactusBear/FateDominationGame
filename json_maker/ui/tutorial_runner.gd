class_name JsonMakerTutorialRunner
extends RefCounted

## 新手教程状态机、练习副本管理与控件闪烁引导（100% 兼容 artoria_pendragon.json）。

var ui


func _init(owner_ui) -> void:
	ui = owner_ui


func practice_save_blocked() -> bool:
	if ui.tutorial_practice:
		ui._set_status("练习副本绝不保存 JSON 或打包。关闭教程后仍不可保存；可先恢复原稿，或普通打开/新建。")
		return true
	return false


func leave_practice() -> void:
	if ui.tutorial_practice:
		close_tutorial()
		ui.tutorial_practice = false
		ui.tutorial_previous.clear()


func restore_tutorial_previous() -> void:
	if ui.tutorial_previous.is_empty():
		return
	var previous = ui.tutorial_previous.duplicate(true)
	leave_practice()
	ui.data = previous.data
	ui.path = str(previous.path)
	ui.style = previous.style
	ui.original = previous.original
	ui.card_kind = str(previous.kind)
	ui.dirty = bool(previous.dirty)
	ui.subpage.reset_to_root()
	ui._load_effects()
	ui._refresh_all()
	ui._reset_history("恢复教程前原稿", not ui.dirty)
	ui._set_status("已恢复教程前原稿" + ("（仍未保存）" if ui.dirty else ""))


func open_tutorial_menu() -> void:
	ui.tutorials = ui.maker.list_tutorials()
	if ui.tutorials.is_empty():
		ui._set_status("没有找到教程：json_maker/tutorials 里放教程 json")
		return
	if ui.tutorials.size() == 1:
		start_tutorial(0)
		return
	ui.tutorial_menu.clear()
	for i in ui.tutorials.size():
		ui.tutorial_menu.add_item(str(ui.tutorials[i].title), i)
	var button:Control = ui.get_node("%TutorialButton")
	ui.tutorial_menu.popup(Rect2i(Vector2i(button.get_screen_position() + Vector2(0, button.size.y)), Vector2i.ZERO))


func start_tutorial(index:int) -> void:
	if index < 0 or index >= ui.tutorials.size():
		return
	if not ui.tutorial_practice:
		ui._commit()
		ui.tutorial_previous = {
			"data": ui.data.duplicate(true) if ui.data != null else null,
			"path": ui.path,
			"style": ui.style.duplicate(true),
			"original": ui.original.duplicate(true) if ui.original != null else null,
			"kind": ui.card_kind,
			"dirty": ui.dirty
		}
		ui.tutorial_practice = true
		ui.path = ""
		ui.style = {}
		ui.original = null
		ui.card_kind = ui.kind_id
		ui.data = null
		ui.subpage.reset_to_root()
		ui.history.clear()
		ui._load_effects()
		ui._refresh_all()
		ui.dirty = false
		ui._reset_history("教程练习副本：还没新建", false)
	ui.tutorial = ui.tutorials[index].data
	ui.tutorial_index = 0
	ui.tutorial_panel.visible = true
	ui._show_help(str(ui.tutorial.get("title", "新手教程")), str(ui.tutorial.get("intro", "")))
	paint_tutorial()
	ui._set_status("练习副本：不会写入 JSON，保存和打包均已禁用；教程前原稿已暂存。")


func close_tutorial() -> void:
	ui.tutorial = {}
	ui.tutorial_panel.visible = false
	stop_tutorial_blink()
	if ui.tutorial_practice:
		ui._set_status("练习副本仍不可保存。可恢复原稿，或普通打开/新建结束练习。")


func tutorial_prev() -> void:
	go_tutorial_step(ui.tutorial_index - 1)


func tutorial_next() -> void:
	var steps:Array = ui.tutorial.get("steps", [])
	if ui.tutorial_index >= steps.size() - 1:
		close_tutorial()
		ui._set_status("✓ 教程结束；练习副本不会写入 JSON，可恢复原稿或普通打开/新建。")
		return
	go_tutorial_step(ui.tutorial_index + 1)


func go_tutorial_step(index:int) -> void:
	var steps:Array = ui.tutorial.get("steps", [])
	if index < 0 or index >= steps.size():
		return
	ui.tutorial_index = index
	paint_tutorial()


func tutorial_state() -> Dictionary:
	return {
		"kind": ui.card_kind if ui.data != null else "",
		"focus": ui.focus_item,
		"saved": ui.data != null and not ui.tutorial_practice and ui.path != "" and not ui.dirty and ui._collect_issues().is_empty(),
		"ready": ui.data != null and ui._collect_issues().is_empty(),
		"path": ui.path,
	}


func tutorial_results() -> Array:
	var steps:Array = ui.tutorial.get("steps", [])
	if ui.tutorial_index < 0 or ui.tutorial_index >= steps.size():
		return []
	var state := tutorial_state()
	var out:Array = []
	for check in steps[ui.tutorial_index].get("checks", []):
		out.append(check is Dictionary and ui.maker.tutorial_check(check, ui.data, state))
	return out


func paint_tutorial() -> void:
	var steps:Array = ui.tutorial.get("steps", [])
	if steps.is_empty():
		return
	var step:Dictionary = steps[ui.tutorial_index]
	ui.tutorial_title.text = str(ui.tutorial.get("title", "新手教程"))
	ui.tutorial_step_label.text = "第 " + str(ui.tutorial_index + 1) + " / " + str(steps.size()) + " 步：" + str(step.get("title", ""))
	var image = str(step.get("image", ""))
	var texture:Texture2D = LoadHelper.load_texture(image) if image != "" else null
	ui.tutorial_image.texture = texture
	ui.tutorial_image.visible = texture != null
	ui.tutorial_body.text = str(step.get("body", ""))
	ui.tutorial_prev_button.disabled = ui.tutorial_index == 0
	ui.tutorial_next_button.text = "完成" if ui.tutorial_index == steps.size() - 1 else "下一步 ▶"
	refresh_tutorial()
	_blink_tutorial_targets(step.get("highlight", []))


func refresh_tutorial() -> void:
	if ui.tutorial.is_empty() or ui.tutorial_checks == null:
		return
	var steps:Array = ui.tutorial.get("steps", [])
	if ui.tutorial_index >= steps.size():
		return
	var checks:Array = steps[ui.tutorial_index].get("checks", [])
	var results := tutorial_results()
	ui._clear(ui.tutorial_checks)
	for i in checks.size():
		var done:bool = results[i]
		var line := Label.new()
		line.text = ("✔ " if done else "○ ") + str(checks[i].get("text", ""))
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.add_theme_color_override("font_color", ui.C_OK if done else ui.HINT)
		ui.tutorial_checks.add_child(line)
	var all_done := results.all(func(r): return r)
	ui.tutorial_next_button.modulate = Color(0.75, 1.0, 0.75) if all_done and not checks.is_empty() else Color(1, 1, 1)


func _blink_tutorial_targets(names:Array) -> void:
	stop_tutorial_blink()
	var targets:Array = []
	for nm in names:
		var node = ui.get_node_or_null("%" + str(nm))
		if node is CanvasItem:
			targets.append(node)
	if targets.is_empty():
		return
	ui.tutorial_blink_targets = targets
	ui.tutorial_blink = ui.create_tween().set_loops(3)
	for target in targets:
		ui.tutorial_blink.parallel().tween_property(target, "modulate", Color(1.0, 0.9, 0.45), 0.35)
	ui.tutorial_blink.chain()
	for target in targets:
		ui.tutorial_blink.parallel().tween_property(target, "modulate", Color(1, 1, 1), 0.35)
	ui.tutorial_blink.finished.connect(stop_tutorial_blink)


func stop_tutorial_blink() -> void:
	if ui.tutorial_blink != null and ui.tutorial_blink.is_valid():
		ui.tutorial_blink.kill()
	ui.tutorial_blink = null
	for target in ui.tutorial_blink_targets:
		if is_instance_valid(target):
			target.modulate = Color(1, 1, 1)
	ui.tutorial_blink_targets = []


func on_tutorial_header_input(event:InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		ui.tutorial_drag = event.pressed
	elif event is InputEventMouseMotion and ui.tutorial_drag:
		if ui.tutorial_panel.anchor_left != 0.0:
			var rect = Rect2(ui.tutorial_panel.position, ui.tutorial_panel.size)
			ui.tutorial_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
			ui.tutorial_panel.position = rect.position
			ui.tutorial_panel.size = rect.size
		var limit:Vector2 = ui.size - ui.tutorial_panel.size
		ui.tutorial_panel.position = (ui.tutorial_panel.position + event.relative).clamp(Vector2.ZERO, limit.max(Vector2.ZERO))
