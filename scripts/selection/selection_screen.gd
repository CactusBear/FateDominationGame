extends Control

## 本地对局完整选人仪式控制器：配置人数/模式 -> 3D 掷骰决序 -> 按顺位选取御主 -> 从者召唤 -> 自动进入战局。

const MODE_INTERFACE = preload("res://scripts/selection/selection_mode.gd")
const Modes = preload("res://scripts/system/match_mode_definition.gd")
const BATTLE_SCENE := "res://assets/scenes/game_scene/battle_board_v2.tscn"
const LocalRoom = preload("res://scripts/net/session/local_room.gd")
const MASTER_SELECT_SCENE = preload("res://assets/scenes/selection_room/master_select.tscn")
const SUMMON_SCENE = preload("res://assets/scenes/selection_room/summoning.tscn")
const DICE_ORDER_SCENE = preload("res://assets/scenes/selection_room/dice_order.tscn")
const ArtResolver = preload("res://scripts/selection/visual/selection_art_resolver.gd")
const LoadingOverlay = preload("res://scripts/selection/visual/battle_loading_overlay.gd")
const InteractiveSelectionGuide = preload("res://scripts/selection/tutorial/interactive_selection_guide.gd")
const TutorialPreset = preload("res://scripts/selection/tutorial/tutorial_preset.gd")
const RuleRandom = preload("res://scripts/match/rule_random.gd")

@onready var mode_picker: OptionButton = %Mode
@onready var map_picker: OptionButton = %MapChoice
@onready var player_count: SpinBox = %Players
@onready var status: Label = %Status
@onready var begin_button: Button = %Begin
@onready var roster: Label = %Roster
@onready var card_problems: Label = %CardProblems
@onready var setup_layer: Control = %SetupLayer
@onready var ritual_stage: Control = %RitualStage
@onready var ritual_mount: Control = %RitualMount
@onready var backdrop: Control = %Backdrop

var modes: Array = []
var session
var _pick_order: Array = []
var _next_player := 0
var _bot := DummyBot.new()
var _roster_signature: Array = []
var _card_problem_text: String = ""
var _refresh_elapsed := 0.0
var _active_view: Node = null
var _stage := "setup"
var _entering_battle := false
var _interactive_guide: Control
@export var roster_refresh_seconds := 1.0
@export var tutorial := false
const TUTORIAL_SEATS := 7

func _ready() -> void:
	preload("res://scripts/game_scene/v2/pause_menu_layer.gd").attach(self, _back)
	if tutorial:
		_interactive_guide = InteractiveSelectionGuide.new()
		add_child(_interactive_guide)
		_interactive_guide.setup(self)
		$SetupLayer/Card/Content/Header/Title.text = "新手教程 · 七人单机"
		$SetupLayer/Card/Content/Header/Subtitle.text = "战斗比威力　夺杯看累计战果"
		mode_picker.disabled = true
		map_picker.disabled = true
		player_count.editable = false
		begin_button.text = "开始教程 · 掷骰定顺位"
	%Back.pressed.connect(_back)
	ritual_stage.visibility_changed.connect(func(): %RestartSetup.visible = ritual_stage.visible)
	%RestartSetup.pressed.connect(_return_to_setup)
	begin_button.pressed.connect(begin_selection)
	mode_picker.item_selected.connect(func(_index): _refresh_map_choices())
	map_picker.item_selected.connect(func(_index):
		_mode_changed(_map_index())
		_refresh_roster())
	modes = Modes.local_choices(LoadHelper.get_data_dir())
	var declared := preload("res://scripts/selection/selection_catalog.gd").local_modes()
	if declared.ok:
		for entry in declared.config.modes:
			mode_picker.add_item(entry.name)
			var index := mode_picker.item_count - 1
			mode_picker.set_item_metadata(index, entry.id)
			if entry.id == declared.config.get("default_mode"):
				mode_picker.select(index)
	_refresh_map_choices()
	player_count.value = player_count.max_value
	_refresh_roster()

func _map_index() -> int:
	return -1 if map_picker.selected < 0 else int(map_picker.get_selected_metadata())

func _refresh_map_choices() -> void:
	map_picker.clear()
	var selection = mode_picker.get_selected_metadata() if mode_picker.selected >= 0 else null
	for index in modes.size():
		var entry: Dictionary = modes[index]
		if not entry.ok or entry.mode.selection != selection: continue
		if tutorial and entry.mode.id != "standard": continue
		map_picker.add_item(Modes.map_choice_label(entry, modes))
		map_picker.set_item_metadata(map_picker.item_count - 1, index)
		if entry.mode.id == "standard": map_picker.select(map_picker.item_count - 1)
	_mode_changed(_map_index())
	_refresh_roster()

func _process(delta: float) -> void:
	if _stage != "setup":
		return
	_refresh_elapsed += delta
	if _refresh_elapsed >= roster_refresh_seconds:
		_refresh_elapsed = 0.0
		_refresh_roster()

func _refresh_roster() -> void:
	if _map_index() < 0: return
	var selected: Dictionary = modes[_map_index()]
	LoadGame.refresh_roster()
	_update_card_problems()
	var signature: Array = []
	var master_names: PackedStringArray = []
	var servant_names: PackedStringArray = []
	for master in Modes.roster(selected, "master", GameStart.get_masters_can_use()):
		signature.append([master.get_instance_id(), master.get_shown_name()])
		master_names.append(master.get_shown_name())
	for servant in Modes.roster(selected, "servant", GameStart.get_servants_can_use()):
		signature.append([servant.get_instance_id(), servant.get_shown_name(), servant._servant_class])
		servant_names.append("%s · %s" % [servant.get_shown_name(), servant._servant_class.capitalize()])
	if signature != _roster_signature:
		var had_session: bool = session != null
		_roster_signature = signature
		roster.text = "御主候选：%s\n从者候选：%s" % ["、".join(master_names), "、".join(servant_names)]
		_mode_changed(_map_index())
		if had_session:
			status.text = "角色名单已更新，请重新开始选人。" + status.text
	if not LoadGame.roster_catalog.error.is_empty():
		status.text = LoadGame.roster_catalog.error
		begin_button.disabled = true
	elif begin_button.disabled:
		_mode_changed(_map_index())

# 卡牌问题只列出来，不禁用开始；挡开局的仍是 roster_catalog.error。
func _update_card_problems() -> void:
	var lines: PackedStringArray = []
	for problem in LoadGame.card_problems:
		if problem is Dictionary:
			lines.append(EffectDescriptorCheck.problem_text(problem))
	var text: String = "" if lines.is_empty() else "卡牌问题（不参与本局，不影响开局）：\n" + "\n".join(lines)
	if text != _card_problem_text:
		_card_problem_text = text
		card_problems.text = text
		card_problems.visible = not text.is_empty()

func _mode_changed(index: int) -> void:
	session = null
	if index < 0 or index >= modes.size():
		status.text = "当前对局模式没有可用地图"
		begin_button.disabled = true
		return
	var selected: Dictionary = modes[index]
	if not selected.ok or (tutorial and (selected.mode.id != "standard" or selected.mode.map != "fuyuki" or selected.mode.ruleset != "standard")):
		status.text = selected.get("error", "教程需要原版冬木和标准规则")
		begin_button.disabled = true
		return
	var script = preload("res://scripts/selection/selection_catalog.gd").registered_script(selected.selection.get("script"))
	if script == null or not script is Script or not script.can_instantiate():
		status.text = "无法加载选人规则"
		begin_button.disabled = true
		return
	var candidate = script.new()
	if not is_instance_of(candidate, MODE_INTERFACE):
		status.text = "选人规则未实现统一接口"
		begin_button.disabled = true
		return
	var maximum: int = candidate.capacity(Modes.roster(selected, "master", GameStart.get_masters_can_use()), Modes.roster(selected, "servant", GameStart.get_servants_can_use()), selected.selection)
	maximum = mini(maximum, int(selected.mode.players.max))
	if tutorial:
		player_count.max_value = TUTORIAL_SEATS
		player_count.min_value = TUTORIAL_SEATS
		begin_button.disabled = maximum < TUTORIAL_SEATS
		status.text = "你将与 6 名电脑对战。掷骰后点选可用御主，确认后点击召唤。" if not begin_button.disabled else "教程需要 7 人，当前阵容仅支持 %d 人。请检查可用御主和从者。" % maximum
		return
	begin_button.disabled = maximum < selected.mode.players.min
	player_count.min_value = selected.mode.players.min
	player_count.max_value = maxi(1, maximum)
	status.text = candidate.error if maximum <= 0 else "选择模式、地图与人数后进入御主选取。当前最大容量：%d 人" % maximum

func begin_selection() -> bool:
	_refresh_roster()
	if begin_button.disabled or _map_index() < 0:
		return false
	var selected: Dictionary = modes[_map_index()]
	var config: Dictionary = selected.selection
	var script = preload("res://scripts/selection/selection_catalog.gd").registered_script(config.get("script"))
	if script == null: return false
	session = script.new()
	var ids: Array = []
	ids.append(GameData.player_id)
	for i in int(player_count.value):
		if ids.size() >= int(player_count.value):
			break
		if i != GameData.player_id:
			ids.append(i)
	if not session.setup(ids, Modes.roster(selected, "master", GameStart.get_masters_can_use()), Modes.roster(selected, "servant", GameStart.get_servants_can_use()), config):
		status.text = session.error
		session = null
		return false
	if tutorial:
		RuleRandom.start_seed(TutorialPreset.MATCH_SEED)
	else:
		# 合法本地 setup 后、任何选主前声明；复用可信启动边界，不在抽取口补种子。
		if not GameStart.declare_local_random_stream():
			session = null
			return false
	_pick_order = _build_master_pick_order(session.player_ids)
	_next_player = 0
	_enter_ritual_dice()
	return true

func _enter_ritual_dice() -> void:
	_stage = "dice"
	setup_layer.visible = false
	backdrop.visible = false
	ritual_stage.visible = true
	var view = DICE_ORDER_SCENE.instantiate()
	_mount_view(view)
	var dice_players: Array = []
	for pid in session.player_ids:
		dice_players.append({
			"player_id": int(pid),
			"name": _local_player_label(int(pid)),
			"ai": int(pid) != GameData.player_id,
		})
	var dice_opts := {
		"local_player_id": GameData.player_id,
		"remote_mode": false,
		"can_proceed": tutorial,
		"proceed_text": "继续 · 前往御主选取",
		"auto_proceed_seconds": 0.0 if tutorial else 1.5,
	}
	if tutorial:
		dice_opts["target_values"] = TutorialPreset.dice_target_values(session.player_ids, GameData.player_id)
	view.configure(dice_players, dice_opts)
	view.turn_order_decided.connect(func(order: Array):
		if session != null:
			_pick_order = _build_master_pick_order(order)
			session.override_initial_order(order.duplicate())
	)
	view.proceed_requested.connect(func(order: Array):
		if session != null:
			_pick_order = _build_master_pick_order(order)
			session.override_initial_order(order.duplicate())
			_next_player = 0
			_enter_ritual_master_select()
	)

func _enter_ritual_master_select() -> void:
	_advance_bots()
	if session == null:
		return
	if session.is_complete():
		_enter_ritual_summon()
		return
	_stage = "master"
	setup_layer.visible = false
	backdrop.visible = false
	ritual_stage.visible = true
	var view = MASTER_SELECT_SCENE.instantiate()
	_mount_view(view)
	var current_id: int = int(_pick_order[_next_player])
	var entries := _build_master_entries(Modes.roster(modes[_map_index()], "master", GameStart.get_masters_can_use()))
	var available_names: Dictionary = {}
	for m in session.available_masters(current_id):
		available_names[m._name] = true
	var taken: Array = []
	var taken_owners: Dictionary = {}
	for pid in session.assignments:
		var chosen_m = session.assignments[pid].get("master", null)
		if chosen_m != null:
			taken_owners[str(chosen_m._name)] = _local_player_label(int(pid))
	for entry in entries:
		if not available_names.has(entry.id):
			taken.append(entry.id)
	var order_names: PackedStringArray = []
	for pid in _pick_order:
		var lbl := _local_player_label(int(pid))
		order_names.append(("▶ " + lbl) if int(pid) == current_id else lbl)
	var master_opts := {
		"title": "%s · 御主选取（顺位 %d / %d）" % [_local_player_label(current_id), _next_player + 1, _pick_order.size()],
		"subtitle": "选主顺位：" + " → ".join(order_names),
		"hint": "排在你前面的玩家已完成选取，标有「已选」的御主不可重复选择。" if not taken_owners.is_empty() else "你优先选择御主，AI 将在你之后依次选取。",
		"taken_owners": taken_owners,
		"confirm_text": "确认御主",
	}
	if tutorial:
		master_opts["initial_master_id"] = TutorialPreset.PLAYER_MASTER
		master_opts["hint"] = "教学预设：卫宫士郎"
	view.configure(entries, taken, master_opts)
	view.master_selected.connect(_on_visual_master_selected.bind(current_id))

func _on_visual_master_selected(master_id: String, current_id: int) -> void:
	if session == null or session.is_complete() or int(_pick_order[_next_player]) != current_id:
		return
	var chosen = null
	for candidate in session.available_masters(current_id):
		if candidate._name == master_id:
			chosen = candidate
			break
	if chosen == null or not session.choose_master(current_id, chosen):
		if _active_view != null and _active_view.has_method("set_status_hint"):
			_active_view.set_status_hint(session.error)
		return
	_next_player += 1
	_advance_bots()
	if session == null:
		return
	if session.is_complete():
		if tutorial:
			TutorialPreset.apply_fixed_servants(session, GameData.player_id, GameStart.get_servants_can_use())
		_enter_ritual_summon()
	else:
		_enter_ritual_master_select()

## 掷骰顺位保留给对局行动顺序；选主阶段固定让真人先选，AI 按原相对顺位排在之后。
func _build_master_pick_order(order: Array) -> Array:
	var humans: Array = []
	var bots: Array = []
	for pid_var in order:
		var pid := int(pid_var)
		if pid == GameData.player_id:
			humans.append(pid)
		else:
			bots.append(pid)
	humans.append_array(bots)
	return humans

func _advance_bots() -> void:
	while session != null and not session.is_complete() and _next_player < _pick_order.size():
		var bot_id: int = int(_pick_order[_next_player])
		if bot_id == GameData.player_id:
			break
		var master = TutorialPreset.pick_bot_master(session, bot_id, GameData.player_id) if tutorial else _bot.pick_master(session, bot_id)
		if master == null or not session.choose_master(bot_id, master):
			status.text = "AI 无法选择御主：" + session.error
			_return_to_setup()
			return
		_next_player += 1

func _enter_ritual_summon() -> void:
	_stage = "summon"
	var view = SUMMON_SCENE.instantiate()
	_mount_view(view)
	var my_assignment: Dictionary = session.get_assignments().get(GameData.player_id, {})
	var my_servant = my_assignment.get("servant", null)
	var servant_tex: Texture2D = ArtResolver.resolve_servant_portrait_texture(my_servant)
	var servant_title := ""
	if my_servant != null:
		servant_title = "%s · %s" % [my_servant._servant_class.capitalize(), my_servant.get_shown_name()]
	view.configure({
		"servant_texture": servant_tex,
		"servant_title": servant_title,
		"status_text": "全员御主选定完毕 · 点击召唤与你并肩作战的从者" if tutorial else "全员御主选定完毕 · 点击召唤你的从者",
		"continue_text": "立即进入战局",
		"auto_transition_to_waiting": false,
		"auto_continue_seconds": 0.0 if tutorial else 1.8,
	})
	view.continue_requested.connect(enter_battle)

func enter_battle() -> void:
	if _entering_battle:
		return
	_entering_battle = true
	var tree := get_tree()
	var overlay = LoadingOverlay.present(tree, "正在进入圣杯战争", "正在校验阵容与规则数据…")
	if overlay != null:
		await overlay.ensure_rendered()
	_refresh_roster()
	if not LoadGame.roster_catalog.error.is_empty():
		if is_instance_valid(overlay): overlay.queue_free()
		_entering_battle = false
		_return_to_setup()
		return
	if session == null or not session.is_complete():
		if is_instance_valid(overlay): overlay.queue_free()
		_entering_battle = false
		return
	if is_instance_valid(overlay):
		overlay.set_status("正在初始化本机对局与存档…", 0.22)
		await overlay.ensure_rendered()
	if tutorial:
		RuleRandom.start_seed(TutorialPreset.MATCH_SEED)
	var room = LocalRoom.new()
	var mode: Dictionary = modes[_map_index()].mode
	var local_session = room.open(session, GameData.player_id, _local_player_label(GameData.player_id), {"selection_mode":mode.selection, "game_mode":mode.id})
	if local_session == null:
		if is_instance_valid(overlay): overlay.queue_free()
		_entering_battle = false
		status.text = "阵容无效或对局已经启动" if room.error.is_empty() else room.error
		_return_to_setup()
		return
	if tutorial and local_session.match_authority != null and local_session.match_authority.driver != null:
		local_session.match_authority.driver.auto_end_human_phase = false
	var board_scene: PackedScene = await overlay.load_scene_threaded(BATTLE_SCENE, "正在加载战板场景…", 0.45, 0.88) if is_instance_valid(overlay) else load(BATTLE_SCENE) as PackedScene
	if board_scene == null:
		local_session.close()
		if is_instance_valid(overlay): overlay.queue_free()
		_entering_battle = false
		status.text = "无法进入对局"
		_return_to_setup()
		return
	if is_instance_valid(overlay):
		overlay.set_status("正在展开战场界面…", 0.94)
		await overlay.ensure_rendered()
	var board = board_scene.instantiate()
	board.network_session = local_session
	tree.root.add_child(board)
	tree.current_scene = board
	if tutorial:
		board.set_meta("tutorial_manual_phase", true)
		board.add_child(preload("res://scripts/game_scene/tutorial/guide.gd").new())
	if is_instance_valid(overlay):
		overlay.finish_and_fade(2)
	queue_free()

func _mount_view(view: Control) -> void:
	if is_instance_valid(_active_view):
		_active_view.queue_free()
	_active_view = view
	ritual_mount.add_child(view)

func _return_to_setup() -> void:
	_stage = "setup"
	if is_instance_valid(_active_view):
		_active_view.queue_free()
		_active_view = null
	ritual_stage.visible = false
	backdrop.visible = true
	setup_layer.visible = true

func _build_master_entries(masters: Array) -> Array:
	var result: Array = []
	for m in masters:
		result.append({
			"id": m._name,
			"name": m.get_shown_name(),
			"avatar": ArtResolver.resolve_master_avatar_texture(m),
			"portrait": ArtResolver.resolve_master_portrait_texture(m),
		})
	return result

func _local_player_label(pid: int) -> String:
	if pid == GameData.player_id:
		return "玩家"
	var ai_index := 0
	if session != null:
		for candidate_id in session.player_ids:
			if int(candidate_id) == GameData.player_id:
				continue
			ai_index += 1
			if int(candidate_id) == pid:
				return "AI %d" % ai_index
	return "AI %d" % maxi(1, pid)

func _back() -> void:
	get_tree().change_scene_to_file(GameStart.MAIN_MENU_SCENE)
