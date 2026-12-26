extends PanelContainer

const Form = preload("res://json_maker/ui/definition_form.gd")
const Definition = preload("res://scripts/system/map_definition.gd")
var ui
var form: Form
var data: Dictionary
var dirty := false
var path := ""
var style := {}
var area_index := -1
var seat_index := -1
var status: Label
var areas: ItemList
var area_form: VBoxContainer
var seat_form: VBoxContainer
var map_info: HBoxContainer
var dialog: FileDialog
var save_button: Button
var heading: Label
var seat_list: ItemList
var area_id_field: LineEdit
var editor_scroll: ScrollContainer
var links_page
var images_page := preload("res://json_maker/ui/map_image_panel.gd").new()
var tabs: Array[Button] = []

static func attach(host) -> void:
	var page = new()
	page.name = "MapEditor"
	page.ui = host
	page.form = Form.new(host.widgets)
	host.add_child(page)
	page.hide()
	var bar = host.kind_button.get_parent()
	var entry = page.form.button(bar, "MapEditorButton", "地图编辑", page.enter, true)
	bar.move_child(entry, 1)

func enter() -> void:
	ui.get_node("VBoxContainer").hide()
	show()

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_theme_stylebox_override("panel", ui.widgets.flat(ui.C_BG, 0, 20))
	var stack := form.column(self, 16)
	var bar := form.row(stack)
	form.button(bar,"BackToCards","‹  卡牌编辑",func(): hide(); ui.get_node("VBoxContainer").show())
	heading = form.title(bar, "地图编辑", 22)
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	form.button(bar,"NewMap","新建",func(): _replace(_blank))
	form.button(bar,"OpenMap","打开…",func(): _replace(_browse.bind(false)))
	form.button(bar,"ValidateMap","检查地图",validate_map)
	form.button(bar,"SaveMapAs","另存为…",_browse.bind(true))
	save_button = form.button(bar,"SaveMap","保存地图",save,true)
	map_info = form.row(stack, 24)
	var nav := form.row(stack)
	for tab in [["AreaTab","战区与席位"],["EdgeTab","绘制连线"],["PreviewTab","路线预览"],["ImagesTab","背景与版图"]]:
		var item := form.button(nav,tab[0],tab[1],_switch.bind(tabs.size()))
		item.toggle_mode = true
		tabs.append(item)
	var scroll := ScrollContainer.new()
	editor_scroll = scroll
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	stack.add_child(scroll)
	var body := form.row(scroll, 14)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(985, 490)
	var left := form.panel(body, 248)
	form.title(left,"战区顺序")
	areas = ItemList.new()
	areas.name = "Areas"
	areas.size_flags_vertical = SIZE_EXPAND_FILL
	areas.item_selected.connect(_select_area)
	left.add_child(areas)
	var tools := form.row(left)
	form.button(tools,"AreaUp","上移",_move.bind(false,-1))
	form.button(tools,"AreaDown","下移",_move.bind(false,1))
	form.button(tools,"DeleteArea","删除",_delete.bind(false))
	form.button(left,"AddArea","＋  添加战区",_add_area,true)
	area_form = form.panel(body)
	seat_form = form.panel(body)
	links_page = preload("res://json_maker/ui/map_links.gd").new()
	links_page.setup(self)
	stack.add_child(links_page)
	images_page.setup(self)
	stack.add_child(images_page)
	status = ui.widgets.hint("")
	status.name = "MapStatus"
	stack.add_child(status)
	dialog = FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; 地图 JSON"])
	dialog.file_selected.connect(func(file):
		if dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE: save_to(file)
		else: open_path(file))
	add_child(dialog)
	_blank()

func _switch(index: int) -> void:
	_commit_numbers()
	if index in [1,2]:
		var base := data.duplicate()
		base.edges = []
		var issue := Definition.validate(base.merged({"id":"draft","name":"draft"}, true),"地图")
		if not issue.ok or (is_instance_valid(area_id_field) and area_id_field.text != data.areas[area_index].id):
			_message(issue.get("error","请先修正战区标识"),true)
			index = 0
		elif index == 2 and not validate_map():
			for i in tabs.size(): tabs[i].set_pressed_no_signal(i == (3 if images_page.visible else int(links_page.visible)))
			return
	for i in tabs.size(): tabs[i].set_pressed_no_signal(i == index)
	editor_scroll.visible = index == 0
	links_page.visible = index in [1,2]
	images_page.visible = index == 3
	if links_page.visible: links_page.display(index == 2)
	if images_page.visible: images_page.display()

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or dialog.visible or images_page.picker.visible: return
	if event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and event.keycode == KEY_S:
		get_viewport().set_input_as_handled()
		save()

func _replace(action: Callable) -> void:
	_commit_numbers()
	if dirty: ui.widgets.confirm("放弃地图修改？", "当前地图还没有保存。", "放弃修改", action)
	else: action.call()

func _blank() -> void:
	_load(ui.maker.blank("map"), "", {})
	status.text = "填写地图标识和名称，添加第一个战区。标识用于规则和模式引用。"

func _load(value: Dictionary, file: String, format: Dictionary) -> void:
	data = value
	path = file
	form.remember(file)
	style = format
	dirty = false
	ui.widgets.clear(map_info)
	form.text(map_info,"MapId","地图标识",data.id,_change_field.bind(data,"id"),"例如 harbor")
	form.text(map_info,"MapName","地图名称",data.name,_change_field.bind(data,"name"),"游戏内显示名")
	for child in map_info.get_children(): child.size_flags_horizontal = SIZE_EXPAND_FILL
	_select_area(0 if not data.areas.is_empty() else -1)
	links_page.reset()
	_switch(0)
	images_page.reset()

func _browse(saving: bool) -> void:
	if saving and not validate_map(): return
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE if saving else FileDialog.FILE_MODE_OPEN_FILE
	dialog.title = "另存地图" if saving else "打开地图"
	var directory := LoadHelper.get_data_dir().path_join("maps") if path.is_empty() else path.get_base_dir()
	dialog.current_dir = ProjectSettings.globalize_path(directory)
	dialog.current_file = data.id + ".json" if saving else ""
	dialog.popup_centered_ratio(0.76)

func open_path(file: String) -> void:
	var result: Dictionary = ui.maker.load_file(file)
	if not result.ok:
		_message(result.error, true)
		return
	var result_check := Definition.validate(result.data,"地图")
	if not result_check.ok:
		if result_check.path.begins_with("地图.edges[") and links_page.can_edit(result.data.edges):
			_load(result.data,file,result.style)
			_switch(1)
			links_page.locate(result_check.path)
		_message(result_check.error,true)
		return
	_load(result.data,file,result.style)
	_message("已打开  " + file)

func validate_map() -> bool:
	_commit_numbers()
	if is_instance_valid(area_id_field) and area_id_field.text != data.areas[area_index].id:
		_message("战区标识为空或重复，请改为唯一值。",true)
		area_id_field.grab_focus()
		return false
	var result := Definition.validate(data,"地图")
	if not result.ok:
		var at: String = result.path
		if at.begins_with("地图.edges["):
			_switch(1)
			links_page.locate(at)
		_message(result.error,true)
		return false
	if not data.id.is_valid_identifier():
		_message("地图标识需由字母、数字或下划线组成，不能以数字开头。",true)
		return false
	_message("检查通过 · %d 个战区，%d 条连线" % [data.areas.size(),data.edges.size()])
	return true

func save() -> void:
	if path.is_empty() or path.get_file() != data.id + ".json": _browse(true)
	else: save_to(path)

func save_to(file: String) -> void:
	if not validate_map(): return
	if file.get_file() != data.id + ".json":
		_message("请将文件命名为 %s.json，方便对局模式按标识引用。" % data.id,true)
		return
	var issue := form.save_error(file)
	if not issue.is_empty():
		_message(issue,true)
		return
	var prepared := images_page.prepare(file)
	if not prepared.ok:
		_message(prepared.error,true)
		return
	var result: Dictionary = ui.maker.save_file(file,prepared.data,"map",style)
	if not result.ok:
		_message(result.error,true)
		return
	path = file
	form.remember(file)
	data.merge(prepared.data,true)
	images_page.reset()
	dirty = false
	_summary()
	_message("已保存  " + path)

func _message(text: String, failed := false) -> void:
	status.text = text
	status.add_theme_color_override("font_color",ui.C_WARN if failed else ui.C_OK)

func _changed() -> void:
	dirty = true
	status.text = "修改尚未保存   ·   Ctrl+S 保存地图"
	status.add_theme_color_override("font_color",ui.C_DIM)
	_summary()

func _commit_numbers() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit and is_ancestor_of(focus) and focus.get_parent() is SpinBox:
		focus.get_parent().apply()

func _rename_area(value: String, area: Dictionary) -> void:
	if value == area.id:
		_summary()
		return
	# 输入过程中可能短暂与另一战区同名。只有合法且唯一时才迁移端点。
	if value.strip_edges().is_empty() or data.areas.any(func(other): return other.id == value):
		_message("战区标识为空或重复，切换战区时将保留上一个有效标识。",true)
		return
	for edge in data.edges:
		for end in ["from","to"]:
			if edge[end] == area.id: edge[end] = value
	_change_field(value,area,"id")

func _change_field(value, record: Dictionary, key: String) -> void:
	record[key] = value
	_changed()

func _summary() -> void:
	heading.text = "地图编辑   ·   %d 战区   %d 连线%s" % [data.areas.size(),data.edges.size(),"  *" if dirty else ""]
	areas.clear()
	for i in data.areas.size():
		var area = data.areas[i]
		areas.add_item("%02d   %s   ·   %d 席" % [i+1,area.name,area.locations.size()])
		areas.set_item_tooltip(i,area.id)
	if area_index >= 0: areas.select(area_index)
	if area_index < 0 or not is_instance_valid(seat_list): return
	seat_list.clear()
	var slots: Array = data.areas[area_index].locations
	for i in slots.size():
		var seat = slots[i]
		seat_list.add_item("%02d   %s    ·    魔力 %d    地利 %d" % [i+1,seat.id,seat.magic,seat.benefit])
	if seat_index >= 0: seat_list.select(seat_index)

func _next_id(prefix: String, entries: Array) -> String:
	var ids := entries.map(func(item): return item.id)
	var i := 1
	while ids.has(prefix + str(i)): i += 1
	return prefix + str(i)

func _add_area() -> void:
	var area: Dictionary = ui.maker.blank("map_area")
	area.id = _next_id("area_",data.areas)
	area.name = "新战区 %d" % (data.areas.size()+1)
	data.areas.append(area)
	_select_area(data.areas.size()-1)
	_changed()

func _add_seat() -> void:
	var seat: Dictionary = ui.maker.blank("map_location")
	var all := []
	for area in data.areas: all.append_array(area.locations)
	seat.id = _next_id("seat_",all)
	var slots: Array = data.areas[area_index].locations
	slots.append(seat)
	_select_seat(slots.size()-1)
	_changed()

func _move(seat: bool, delta: int) -> void:
	if area_index < 0: return
	var entries: Array = data.areas[area_index].locations if seat else data.areas
	var index := seat_index if seat else area_index
	var next := index + delta
	if index < 0 or next < 0 or next >= entries.size(): return
	var entry = entries.pop_at(index)
	entries.insert(next,entry)
	if seat: _select_seat(next)
	else: _select_area(next)
	_changed()

func _delete(seat: bool) -> void:
	if area_index < 0 or (seat and seat_index < 0): return
	var area: Dictionary = data.areas[area_index]
	var links: Array = data.edges.filter(func(edge): return area.id in [edge.from,edge.to])
	var detail := "删除当前席位？" if seat else "删除「%s」及其 %d 个席位、%d 条连线？" % [area.name, area.locations.size(),links.size()]
	ui.widgets.confirm("确认删除",detail,"删除",func():
		if seat:
			area.locations.remove_at(seat_index)
			_select_seat(mini(seat_index,area.locations.size()-1))
		else:
			for edge in links: data.edges.erase(edge)
			data.areas.remove_at(area_index)
			_select_area(mini(area_index,data.areas.size()-1))
		_changed())

func _select_area(index: int) -> void:
	area_index = index
	area_id_field = null
	ui.widgets.clear(area_form)
	seat_list = null
	form.title(area_form,"战区属性")
	if index < 0:
		area_form.add_child(ui.widgets.hint("从左侧添加战区，或打开已有地图。"))
		_select_seat(-1)
		return
	var area: Dictionary = data.areas[index]
	form.text(area_form,"AreaName","显示名称",area.name,_change_field.bind(area,"name"))
	area_id_field = form.text(area_form,"AreaId","战区标识",area.id,_rename_area.bind(area))
	form.text(area_form,"MagicSource","魔力来源",area.magic_source,_change_field.bind(area,"magic_source"),"可留空")
	form.number(area_form,"Score","战果",area.score,_change_field.bind(area,"score"))
	form.number(area_form,"MoveCost","离开费用",area.move_cost,_change_field.bind(area,"move_cost"),0)
	form.toggle(area_form,"WinRequired","获胜才可领取战果",area.score_need_win,_change_field.bind(area,"score_need_win"))
	var flags := form.row(area_form)
	form.toggle(flags,"DeployArea","允许部署",area.can_deploy,_change_field.bind(area,"can_deploy"))
	form.toggle(flags,"MoveArea","允许移入",area.can_move_to,_change_field.bind(area,"can_move_to"))
	form.title(area_form,"原版兼容名",16)
	var aliases := TextEdit.new()
	aliases.name = "Aliases"
	aliases.placeholder_text = "每行一个兼容名，可留空"
	aliases.text = "\n".join(area.aliases)
	aliases.custom_minimum_size.y = 74
	aliases.size_flags_vertical = SIZE_EXPAND_FILL
	aliases.text_changed.connect(func(): _change_field(Array(aliases.text.split("\n",false)),area,"aliases"))
	area_form.add_child(aliases)
	_select_seat(0 if not area.locations.is_empty() else -1)

func _select_seat(index: int) -> void:
	seat_index = index
	ui.widgets.clear(seat_form)
	form.title(seat_form,"席位与收益")
	seat_list = ItemList.new()
	seat_list.name = "Seats"
	seat_list.custom_minimum_size.y = 84
	seat_list.size_flags_vertical = SIZE_EXPAND_FILL
	seat_list.item_selected.connect(_select_seat)
	seat_form.add_child(seat_list)
	var tools := form.row(seat_form,6)
	form.button(tools,"AddSeat","＋ 添加席位",_add_seat,true).disabled = area_index < 0
	form.button(tools,"SeatUp","上移",_move.bind(true,-1)).disabled = index <= 0
	form.button(tools,"SeatDown","下移",_move.bind(true,1)).disabled = index < 0 or index+1 >= data.areas[area_index].locations.size()
	form.button(tools,"DeleteSeat","删除",_delete.bind(true)).disabled = index < 0
	if index >= 0:
		var seat: Dictionary = data.areas[area_index].locations[index]
		form.text(seat_form,"SeatId","席位标识",seat.id,_change_field.bind(seat,"id"))
		form.number(seat_form,"Capacity","容量",seat.capacity,_change_field.bind(seat,"capacity"),-1)
		seat_form.add_child(ui.widgets.hint("容量 −1 表示不限人数，0 表示没有空位。"))
		form.number(seat_form,"Magic","魔力",seat.magic,_change_field.bind(seat,"magic"))
		form.number(seat_form,"Benefit","地利",seat.benefit,_change_field.bind(seat,"benefit"))
		var flags := form.row(seat_form)
		form.toggle(flags,"DeploySeat","允许部署",seat.can_deploy,_change_field.bind(seat,"can_deploy"))
		form.toggle(flags,"MoveSeat","移动落点",seat.will_move_to,_change_field.bind(seat,"will_move_to"))
	_summary()
