extends RefCounted

const Definition = preload("res://scripts/system/match_mode_definition.gd")
const Selection = preload("res://scripts/selection/selection_catalog.gd")

var choices: Array = []
var picker: OptionButton
var room_picker: OptionButton
var registered_room
var active_id := ""
var catalog: Array = []

func setup(s) -> void:
	var declared := Selection.local_modes()
	if declared.ok:
		s.modes = declared.config.modes
		for entry in s.modes: s.mode.add_item(entry.name)
	else:
		s.status.text = declared.error
	picker = s.get_node("%Settings/GameMode")
	picker.item_selected.connect(func(_i): refresh_capacity(s))
	room_picker = s.get_node("%RoomGameMode")
	room_picker.item_selected.connect(func(index): _change(s, index))

func show_creation(s, server: bool) -> void:
	if not s.session.view.is_empty(): return
	if not server and choices.is_empty():
		choices = Definition.local_choices(LoadHelper.get_data_dir())
		for entry in choices:
			picker.add_item(entry.get("label", "不可用"))
			if entry.ok and entry.mode.id == "standard": picker.select(picker.item_count - 1)
	s.mode.visible = server
	s.mode.disabled = server
	if server:
		s.mode.clear()
		s.mode.add_item("入房后由房主选择")
		s.mode.select(0)
	picker.visible = not server
	s.get_node("%Settings/ModeLabel").text = "对局模式"
	refresh_capacity(s)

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
		if picker.selected >= 0: selected = choices[picker.selected]
		if not selected.get("ok", false):
			s.status.text = selected.get("error", "没有可用的对局模式")
			return {}
		config = selected.selection
		masters = Definition.roster(selected, "master", masters)
		servants = Definition.roster(selected, "servant", servants)
		settings.game_mode = selected.mode.id
		settings.minimum = int(selected.mode.players.min)
	elif not s.modes.is_empty():
		config = s.modes[0]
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
	elif editable:
		modes = session.server_data.get("modes", [])
	if not active_id.is_empty() and active_id != id:
		var panel = s.get_node("RoomDataPanel")
		panel.cancel()
		panel.hide()
	active_id = id
	if modes != catalog:
		catalog = modes.duplicate(true)
		room_picker.clear()
		for entry in catalog:
			if not entry.has("selection"): continue
			room_picker.add_item(entry.name)
			room_picker.set_item_metadata(room_picker.item_count - 1, entry.id)
	var current := _index(id)
	room_picker.visible = editable and current >= 0
	room_picker.select(current)
	var label: Label = s.get_node("%RoomModeText")
	label.visible = not room_picker.visible
	label.text = id if not id.is_empty() else str(settings.get("selection_mode", ""))
	for entry in catalog:
		if entry.id == (id if entry.has("selection") else settings.get("selection_mode")):
			label.text = entry.name

func _index(id: String) -> int:
	for index in room_picker.item_count:
		if room_picker.get_item_metadata(index) == id: return index
	return -1

func _change(s, index: int) -> void:
	if not room_picker.visible or not s._owner or s.session.view.get("phase") != "lobby": return
	var id: String = room_picker.get_item_metadata(index)
	# 只展示权威快照中的值，拒绝或等待回执时保留上一次选择。
	room_picker.select(_index(active_id))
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
