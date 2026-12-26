extends RefCounted

const Definition = preload("res://scripts/system/match_mode_definition.gd")
const Selection = preload("res://scripts/selection/selection_catalog.gd")

var choices: Array = []
var picker: OptionButton
var room_picker: OptionButton
var room_mode_picker: OptionButton
var registered_room
var active_id := ""
var catalog: Array = []
var active_selection := ""
var clock_options = preload("res://scripts/net/ui/phase_time_options.gd").new()

func setup(s) -> void:
	var declared := Selection.local_modes()
	if declared.ok:
		s.modes = declared.config.modes
		for entry in s.modes:
			s.mode.add_item(entry.name)
			if entry.id == declared.config.get("default_mode"): s.mode.select(s.mode.item_count - 1)
	else:
		s.status.text = declared.error
	picker = s.get_node("%Settings/GameMode")
	picker.item_selected.connect(func(_i): refresh_capacity(s))
	s.mode.item_selected.connect(func(_i):
		_refresh_creation_maps(s)
		refresh_capacity(s))
	room_picker = s.get_node("%RoomGameMode")
	clock_options.attach(s, room_picker.get_parent())
	room_picker.item_selected.connect(func(index): _change(s, index))
	room_mode_picker = s.get_node("%RoomSelectionMode")
	room_mode_picker.item_selected.connect(func(index): _change_selection(s, index))

func show_creation(s, server: bool) -> void:
	if not s.session.view.is_empty(): return
	if not server and choices.is_empty():
		choices = Definition.local_choices(LoadHelper.get_data_dir())
		_refresh_creation_maps(s)
	s.mode.disabled = server
	s.mode.visible = not server
	s.get_node("%Settings/ModeLabel").visible = not server
	s.get_node("%Settings/MapLabel").visible = not server
	picker.visible = not server
	refresh_capacity(s)

func _refresh_creation_maps(s) -> void:
	picker.clear()
	if s.mode.selected < 0: return
	var selection: String = s.modes[s.mode.selected].id
	for index in choices.size():
		var entry: Dictionary = choices[index]
		if not entry.ok or entry.mode.selection != selection: continue
		picker.add_item(Definition.map_choice_label(entry, choices))
		picker.set_item_metadata(picker.item_count - 1, index)
		if entry.mode.id == "standard": picker.select(picker.item_count - 1)

func refresh_capacity(s) -> void:
	var settings := creation_settings(s)
	s.ai.max_value = maxi(0, int(settings.get("capacity", 0)) - 1)

func creation_settings(s) -> Dictionary:
	var selected: Dictionary = {}
	var config: Dictionary
	var masters: Array = GameStart.get_masters_can_use()
	var servants: Array = GameStart.get_servants_can_use()
	var settings := {"minimum": 1, "ai_count": int(s.ai.value)}
	if picker.visible:
		if picker.selected >= 0: selected = choices[picker.get_selected_metadata()]
		if not selected.get("ok", false):
			s.status.text = "当前对局模式没有可用地图"
			return {}
		config = selected.selection
		masters = Definition.roster(selected, "master", masters)
		servants = Definition.roster(selected, "servant", servants)
		settings.game_mode = selected.mode.id
		settings.minimum = int(selected.mode.players.min)
	elif s.mode.selected >= 0:
		config = s.modes[s.mode.selected]
	var script = Selection.registered_script(config.get("script"))
	var capacity: int = script.new().capacity(masters, servants, config) if script != null else 0
	if not selected.is_empty(): capacity = mini(capacity, int(selected.mode.players.max))
	if capacity < settings.minimum:
		s.status.text = "当前选人池无法满足房间人数要求"
		return {}
	settings.merge({"capacity": capacity, "spectator_limit": capacity, "selection_mode": config.id})
	return settings

func refresh(s) -> void:
	var session = s.session
	var view: Dictionary = session.view
	var settings: Dictionary = view.get("settings", {})
	var id: String = settings.get("game_mode", "")
	var editable: bool = s._owner and view.get("phase") == "lobby"
	clock_options.refresh(settings, editable, view.get("phase") == "lobby")
	var modes: Array = []
	if view.is_empty():
		registered_room = null
		if not active_id.is_empty(): refresh_capacity(s)
	elif session._host and settings.has("game_mode"):
		if registered_room != session.room:
			if choices.is_empty(): choices = Definition.local_choices(LoadHelper.get_data_dir())
			if not session.configure_game_modes(choices):
				s.status.text = session.error
				return
			registered_room = session.room
			s._local_data_root = LoadHelper.get_data_dir()
		modes = session.room.game_modes.values()
	else:
		modes = session.server_data.get("modes", [])
	if not active_id.is_empty() and active_id != id:
		var panel = s.get_node("RoomDataPanel")
		panel.cancel()
		panel.hide()
	active_id = id
	var selection: String = settings.get("selection_mode", "")
	if modes != catalog or selection != active_selection:
		catalog = modes.duplicate(true)
		active_selection = selection
		room_picker.clear()
		room_mode_picker.clear()
		var seen := {}
		for entry in catalog:
			if not entry.has("selection"): continue
			if not seen.has(entry.selection):
				seen[entry.selection] = true
				room_mode_picker.add_item(entry.get("selection_label", _selection_label(s, entry.selection)))
				room_mode_picker.set_item_metadata(room_mode_picker.item_count - 1, entry.selection)
			if entry.selection != selection: continue
			room_picker.add_item(entry.get("map_label", entry.name))
			room_picker.set_item_metadata(room_picker.item_count - 1, entry.id)
	var current := _index(room_picker, id)
	room_picker.visible = editable and current >= 0
	room_picker.select(current)
	var selection_index := _index(room_mode_picker, selection)
	room_mode_picker.visible = editable and current >= 0 and selection_index >= 0
	room_mode_picker.select(selection_index)
	var label: Label = s.get_node("%RoomModeText")
	label.visible = not room_mode_picker.visible
	label.text = _selection_label(s, selection)
	for entry in catalog:
		if entry.id == id:
			label.text = "%s · %s" % [entry.get("selection_label", label.text), entry.get("map_label", entry.name)]
			break

func _selection_label(s, id: String) -> String:
	for entry in s.modes:
		if entry.id == id: return entry.name
	return id

func _index(options: OptionButton, id: String) -> int:
	for index in options.item_count:
		if options.get_item_metadata(index) == id: return index
	return -1

func _change(s, index: int) -> void:
	if not room_picker.visible or not s._owner or s.session.view.get("phase") != "lobby": return
	var id: String = room_picker.get_item_metadata(index)
	# 只展示权威快照中的值，拒绝或等待回执时保留上一次选择。
	room_picker.select(_index(room_picker, active_id))
	_request_change(s, id)

func _change_selection(s, index: int) -> void:
	if not room_mode_picker.visible or not s._owner or s.session.view.get("phase") != "lobby": return
	var selection: String = room_mode_picker.get_item_metadata(index)
	room_mode_picker.select(_index(room_mode_picker, active_selection))
	if selection == active_selection: return
	for entry in catalog:
		if entry.get("selection") == selection:
			_request_change(s, entry.id)
			return

func _request_change(s, id: String) -> void:
	if id != active_id and s.session.request("settings", {"changes":{"game_mode":id}}) != OK:
		s.status.text = "无法发送对局模式变更"

func selection_config(s) -> Dictionary:
	if s.session._host:
		for entry in choices:
			if entry.ok and entry.mode.id == active_id: return entry.selection
	var id: String = s.session.view.get("settings", {}).get("selection_mode", "")
	for entry in s.modes:
		if entry.id == id: return entry
	return {}
