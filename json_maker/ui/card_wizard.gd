class_name JsonMakerCardWizard
extends RefCounted

## 生成牌向导（B-21）：
## - 扩展牌区支持 master_skills / servant_skills / out_of_game.* / side.*；
## - 当效果含多个选项时，动态提供「放入哪个选项」下拉，不再写死塞进最后一个选项。

var ui
var _target_opt_row:HBoxContainer = null
var _target_opt_menu:OptionButton = null


func _init(owner_ui) -> void:
	ui = owner_ui


func fill_generate_menus() -> void:
	ui.gen_custom_type.clear()
	for item in ui.maker.types.get("custom_card_types", []):
		ui.gen_custom_type.add_item(str(item.shown))
		ui.gen_custom_type.set_item_metadata(ui.gen_custom_type.item_count - 1, item)
	ui.gen_type.clear()
	for src in ui.maker.types.get("card_sources", []):
		ui.gen_type.add_item(str(src.shown))
		ui.gen_type.set_item_metadata(ui.gen_type.item_count - 1, src)
	ui.gen_zone.clear()
	var names:Dictionary = ui.maker.types.get("player_key_names", {})
	for zone in ui.maker.types.get("card_zones", []):
		var zs := str(zone)
		ui.gen_zone.add_item(str(names.get(zs, zs)))
		ui.gen_zone.set_item_metadata(ui.gen_zone.item_count - 1, zs)


func show_generate_mode() -> void:
	var custom:bool = ui.gen_mode.selected == 0
	ui.gen_custom.visible = custom
	ui.gen_library.visible = not custom


func fill_generate_list() -> void:
	ui.gen_list.clear()
	if ui.gen_type.selected < 0:
		return
	var src:Dictionary = ui.gen_type.get_item_metadata(ui.gen_type.selected)
	var spec = ui.maker.kind_spec(str(src.kind))
	var needle = ui.gen_search.text.strip_edges().to_lower()
	for file in ui.maker.list_files(str(src.kind)):
		var card = ui.maker.read_json(str(file.path))
		if not card is Dictionary:
			continue
		var identity = str(card.get(spec.get("identity", ""), ""))
		var shown = str(card.get(spec.get("shown_key", ""), ""))
		var text = (shown + "  " if shown != "" else "") + identity
		if identity == "" or (needle != "" and text.to_lower().find(needle) == -1):
			continue
		ui.gen_list.add_item(text)
		ui.gen_list.set_item_metadata(ui.gen_list.item_count - 1, identity)


func open_generate(view:Dictionary) -> void:
	ui.gen_view = view
	ui.gen_search.text = ""
	ui.gen_name.text = ""
	ui.gen_count.value = 1
	ui.gen_register.button_pressed = true
	ui.gen_mode.select(0)
	_sync_target_option_selector(view)
	show_generate_mode()
	fill_generate_list()
	ui.gen_window.popup_centered()


func _sync_target_option_selector(view:Dictionary) -> void:
	var opts:Array = view.get("options", [])
	if _target_opt_row == null or not is_instance_valid(_target_opt_row):
		var parent:Node = ui.gen_zone.get_parent().get_parent() if ui.gen_zone != null and ui.gen_zone.get_parent() != null else null
		if parent != null:
			_target_opt_row = HBoxContainer.new()
			_target_opt_row.name = "GenTargetOptionRow"
			_target_opt_row.add_child(ui._label("放入选项", 13, ui.C_TEXT))
			_target_opt_menu = OptionButton.new()
			_target_opt_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_target_opt_row.add_child(_target_opt_menu)
			parent.add_child(_target_opt_row)
	if _target_opt_row == null or _target_opt_menu == null:
		return
	_target_opt_row.visible = opts.size() > 1
	_target_opt_menu.clear()
	for i in opts.size():
		var nm = str(opts[i].option.get("shown_option_name", "选项 %d" % (i + 1)))
		_target_opt_menu.add_item("选项 %d：%s" % [i + 1, nm])
		_target_opt_menu.set_item_metadata(i, i)
	if opts.size() > 0:
		_target_opt_menu.selected = 0


func apply_generate() -> void:
	if ui.gen_view.is_empty() or ui.gen_zone.selected < 0:
		return
	var zone = str(ui.gen_zone.get_item_metadata(ui.gen_zone.selected))
	if ui.gen_mode.selected == 0:
		if ui.gen_custom_type.selected < 0:
			return
		var item:Dictionary = ui.gen_custom_type.get_item_metadata(ui.gen_custom_type.selected)
		var card := blank_custom_card(str(item.kind))
		_append_generated(generate_custom_blocks(card, item, zone, int(ui.gen_count.value), ui.gen_register.button_pressed, ui.gen_view.effect))
		ui._set_status("已加入一张自定义" + str(item.shown) + "，在这一页写它的卡面和效果")
		ui._commit()
		ui.call_deferred("focus_custom_card", card, str(item.kind))
		return
	var nm = ui.gen_name.text.strip_edges()
	if nm == "" or ui.gen_type.selected < 0:
		ui._set_status("先选一张牌再加")
		return
	var src:Dictionary = ui.gen_type.get_item_metadata(ui.gen_type.selected)
	_append_generated(generate_blocks(nm, str(src.type), zone, int(ui.gen_count.value), ui.gen_view.effect, ui.gen_register.button_pressed))
	ui._set_status("已加入生成牌：" + nm)


func _append_generated(nodes:Array) -> void:
	if ui.gen_view.options.is_empty():
		if not ui.gen_view.lists.has("funcs"):
			ui.gen_view.lists["funcs"] = []
		ui.gen_view.lists.funcs.append_array(nodes)
	else:
		var oi := 0
		if _target_opt_menu != null and is_instance_valid(_target_opt_menu) and _target_opt_menu.selected >= 0 and _target_opt_menu.selected < ui.gen_view.options.size():
			oi = _target_opt_menu.selected
		ui.gen_view.options[oi].nodes.append_array(nodes)
	ui._refresh_scripts()


func blank_custom_card(kind:String) -> Dictionary:
	var card = ui.maker.blank_required(kind)
	var spec = ui.maker.kind_spec(kind)
	for field in spec.get("fields", []):
		if str(field.get("control", "")) == "attributes" and not card.has(field.key):
			card[field.key] = []
	for item in spec.get("lists", []):
		if str(item.key) == "effects" and not card.has("effects"):
			card["effects"] = []
	return card


func generate_custom_blocks(card:Dictionary, item:Dictionary, zone:String, count:int, register:bool, effect) -> Array:
	var build = ui._new_op("build_card")
	build.params[0] = {"s": "lit", "v": card}
	build.params[1] = {"s": "lit", "v": str(item.type)}
	if str(item.get("back_type", "")) != "":
		build.params[4] = {"s": "lit", "v": str(item.back_type)}
	return _place_blocks(build, zone, count, register, effect)


func generate_blocks(card_name:String, card_type:String, zone:String, count:int, effect, register := false) -> Array:
	var create = ui._new_op("create_card")
	create.params[0] = {"s": "lit", "v": card_name}
	create.params[1] = {"s": "lit", "v": card_type}
	return _place_blocks(create, zone, count, register, effect)


func _place_blocks(maker_node:Dictionary, zone:String, count:int, register:bool, effect) -> Array:
	var area = ui._new_op("get_player_data_value")
	area.params[0] = {"s": "lit", "v": zone}
	var put = ui._new_op("add_to_array")
	put.params[1] = {"s": "block", "b": area}
	var steps:Array = []
	if register:
		maker_node.var = ui.codec.max_var(ui._all_nodes_of_current()) + 1
		put.params[0] = {"s": "var", "n": maker_node.var}
		var reg = ui._new_op("register_object_effects")
		reg.params[0] = {"s": "var", "n": maker_node.var}
		steps = [maker_node, put, reg]
	else:
		put.params[0] = {"s": "block", "b": maker_node}
		steps = [put]
	if count <= 1:
		return steps
	var loop = ui._new_op("for_func")
	loop.params[0] = {"s": "script", "body": steps}
	loop.params[1] = ui._new_number_slot(count, effect)
	return [loop]
