class_name MatchRoomState
extends RefCounted

const ModeDefinition = preload("res://scripts/system/match_mode_definition.gd")

## 权威端房间状态。actor 必须由认证后的连接映射产生，不能取自客机声明。
var owner: int = 0
var phase: String = "lobby"
var settings: Dictionary = {}
var members: Dictionary = {}
var revision: int = 0
var error: String = ""
var game_modes := {}
var mode_revision := 0
var previous_settings := {}

func revert_mode(version: int) -> bool:
	if phase != "lobby" or version != mode_revision or previous_settings.is_empty(): return false
	if not _valid_settings(previous_settings, _humans()) or previous_settings.get("spectator_limit", 0) < _spectators(): return false
	settings = previous_settings
	previous_settings = {}
	mode_revision += 1
	_invalidate_ready()
	return true

func register_modes(choices: Array) -> bool:
	if not game_modes.is_empty() or phase != "lobby": return _reject("对局模式目录已冻结")
	var catalog := {}
	for choice in choices:
		if not choice.ok: continue
		var mode: Dictionary = choice.mode
		if catalog.has(mode.id): return _reject("对局模式标识重复")
		catalog[mode.id] = {"id":mode.id,"name":mode.name,"selection":mode.selection,"players":mode.players.duplicate()}
		if choice.has("map"):
			catalog[mode.id].map_label = ModeDefinition.map_choice_label(choice, choices)
		if choice.get("selection") is Dictionary:
			catalog[mode.id].selection_label = choice.selection.get("name", mode.selection)
	var id: String = settings.get("game_mode", "standard")
	if not catalog.has(id) or catalog[id].selection != settings.selection_mode: return _reject("当前对局模式与选人声明不匹配")
	if not configure_rules({"minimum":int(catalog[id].players.min),"capacity":int(catalog[id].players.max)}): return false
	settings.game_mode = id
	game_modes = catalog
	return true

func configure(owner_id: int, declared: Dictionary) -> bool:
	if owner != 0 or owner_id <= 0:
		return _reject("房间已初始化或房主无效")
	if not _valid_settings(declared, 0):
		return false
	owner = owner_id
	settings = declared.duplicate(true)
	revision += 1
	return true

func join(id: int, name: String, spectator: bool = false) -> bool:
	if id <= 0 or members.has(id) or name.strip_edges().is_empty():
		return _reject("成员身份无效或重复")
	if not spectator and phase != "lobby":
		return _reject("选人后不能增加玩家")
	if spectator:
		var limit: int = int(settings.get("spectator_limit", 0))
		if not previous_settings.is_empty(): limit = mini(limit, previous_settings.get("spectator_limit", 0))
		if _spectators() >= limit:
			return _reject("观战席已满")
	elif not previous_settings.is_empty() and _humans() + previous_settings.ai_count >= previous_settings.capacity:
		return _reject("请先批准新模式，再使用新增座位")
	elif _humans() + int(settings.ai_count) >= int(settings.capacity):
		return _reject("房间没有空座位")
	members[id] = {"name": name, "spectator": spectator, "ready": false, "connected": true}
	_invalidate_ready()
	return true

func set_nickname(actor: int, value: Variant) -> bool:
	if phase != "lobby" or not _connected(actor):
		return _reject("当前不能修改房间昵称")
	if not value is String or value.strip_edges().is_empty() or value.length() > 32 or value != value.strip_escapes():
		return _reject("昵称须为 1 至 32 个可显示字符")
	var nickname: String = value.strip_edges()
	if members[actor].name != nickname:
		members[actor].name = nickname
		revision += 1
	return true

func set_settings(actor: int, changes: Dictionary) -> bool:
	if not _is_owner(actor) or phase != "lobby":
		return _reject("无权修改或设置已冻结")
	var candidate := settings.duplicate(true)
	var changed_mode := false
	if changes.has("game_mode") or (not game_modes.is_empty() and changes.has("selection_mode")):
		var id = changes.get("game_mode", settings.get("game_mode"))
		if not id is String or not game_modes.has(id): return _reject("对局模式未登记")
		var mode: Dictionary = game_modes[id]
		if changes.get("selection_mode", mode.selection) != mode.selection: return _reject("选人方式由对局模式指定")
		changed_mode = id != settings.game_mode
		if changed_mode:
			candidate.game_mode = id
			candidate.selection_mode = mode.selection
			candidate.capacity = int(mode.players.max)
			candidate.minimum = int(mode.players.min)
	for key in changes:
		if key == "game_mode": continue
		if key not in ["ai_count", "selection_mode", "spectator_limit", "runtime_guard", "random_sim_enabled", "random_sim_budget_sec", "phase_seconds"]:
			return _reject("此字段须通过主机规则配置更新")
		candidate[key] = changes[key]
	if not _valid_settings(candidate, _humans()) or int(candidate.get("spectator_limit", 0)) < _spectators():
		return _reject("设置与当前成员不兼容")
	if changed_mode:
		if previous_settings.is_empty(): previous_settings = settings.duplicate(true)
		mode_revision += 1
	settings = candidate
	_invalidate_ready()
	return true

func configure_rules(changes: Dictionary) -> bool:
	if phase != "lobby":
		return _reject("主机规则配置已冻结")
	var candidate := settings.duplicate(true)
	for key in changes:
		if key not in ["capacity", "minimum"]:
			return _reject("不是主机规则配置字段")
		candidate[key] = changes[key]
	if not _valid_settings(candidate, _humans()):
		return _reject("所选数据容量与当前成员或 AI 数量不兼容")
	settings = candidate
	_invalidate_ready()
	return true

func set_ready(actor: int, ready: bool) -> bool:
	if phase not in ["lobby", "restoring"] or not _connected(actor) or members[actor].spectator:
		return _reject("当前不能准备")
	members[actor].ready = ready
	revision += 1
	return true

func can_start() -> bool:
	if phase != "lobby" or not _connected(owner) or _humans() + int(settings.ai_count) < int(settings.minimum):
		return false
	for id in members:
		if not members[id].spectator and (not members[id].connected or not members[id].ready):
			return false
	return true

func start(actor: int) -> bool:
	if not _is_owner(actor) or not can_start():
		return _reject("房间尚未准备完成")
	phase = "selecting"
	revision += 1
	return true

func transfer_owner(actor: int, target: int) -> bool:
	if not _is_owner(actor) or not _connected(target) or members[target].spectator:
		return _reject("不能转让房主")
	owner = target
	revision += 1
	return true

func return_to_lobby(actor:int) -> bool:
	if not _is_owner(actor) or phase != "playing":
		return _reject("无权返回大厅或没有正在进行的对局")
	phase = "lobby"
	_invalidate_ready()
	return true

func mark_disconnected(id: int) -> void:
	if members.has(id):
		members[id].connected = false
		members[id].ready = false
		revision += 1

## 调用方已验证私有恢复凭据，不新增成员或重置阵容。
func reconnect(id:int) -> bool:
	if not members.has(id) or members[id].connected:
		return _reject("原成员不存在或仍在线")
	members[id].connected = true
	members[id].ready = false
	revision += 1
	return true

func kick(actor: int, target: int) -> bool:
	if not _is_owner(actor) or target == owner or not members.has(target):
		return _reject("不能移除该成员")
	members.erase(target)
	_invalidate_ready()
	return true

func snapshot() -> Dictionary:
	return {"owner": owner, "phase": phase, "revision": revision, "settings": settings.duplicate(true), "members": members.duplicate(true)}

func _connected(id: int) -> bool:
	return members.has(id) and bool(members[id].connected)

func _is_owner(id: int) -> bool:
	return id == owner and _connected(id)

func _humans() -> int:
	return members.values().filter(func(member): return not member.spectator).size()

func _spectators() -> int:
	return members.size() - _humans()

func _invalidate_ready() -> void:
	for id in members:
		members[id].ready = false
	revision += 1

static func decode_json_settings(value:Dictionary) -> Dictionary:
	var settings:Dictionary = value.duplicate(true)
	for key in ["capacity","minimum","ai_count","spectator_limit"]:
		if not settings.has(key): continue
		var number = settings[key]
		if typeof(number) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(number)) or number < 0 or number > 2147483647 or floor(float(number)) != number:
			return {"ok":false,"error":"房间数值配置无效"}
		settings[key] = int(number)
	if settings.has("phase_seconds"):
		if not settings.phase_seconds is Dictionary: return {"ok":false,"error":"操作限时配置无效"}
		for phase in settings.phase_seconds:
			var seconds = settings.phase_seconds[phase]
			if typeof(seconds) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(seconds)) or seconds < 1 or seconds > 3600 or floor(float(seconds)) != seconds:
				return {"ok":false,"error":"操作限时配置无效"}
			settings.phase_seconds[phase] = int(seconds)
	if settings.has("runtime_guard"):
		if not settings.runtime_guard is Dictionary: return {"ok":false,"error":"规则执行预算编码无效"}
		var budget:Dictionary = preload("res://scripts/match/rule_budget.gd").decode_json_config(settings.runtime_guard)
		if budget.is_empty() or not preload("res://scripts/match/rule_budget.gd").new().configure(budget): return {"ok":false,"error":"规则执行预算编码无效"}
		settings.runtime_guard = budget
	return {"ok":true,"settings":settings}

func _valid_settings(value: Dictionary, humans: int) -> bool:
	for key in ["capacity", "minimum", "ai_count"]:
		if not value.get(key) is int:
			return _reject("人数配置必须显式提供整数")
	if not value.get("selection_mode") is String or value.selection_mode.is_empty():
		return _reject("缺少选人模式")
	var game_mode = value.get("game_mode", "standard")
	if not game_mode is String or not game_mode.is_valid_identifier():
		return _reject("对局模式标识无效")
	if value.capacity < 1 or value.minimum < 1 or value.minimum > value.capacity or value.ai_count < 0 or humans + value.ai_count > value.capacity:
		return _reject("人数配置无效")
	if value.has("spectator_limit") and (not value.spectator_limit is int or value.spectator_limit < 0):
		return _reject("观战席配置无效")
	if not valid_simulation_settings(value): return _reject("随机模拟开关和时间声明无效")
	if value.has("phase_seconds") and not preload("res://scripts/net/authority/phase_clock.gd").valid(value.phase_seconds):
		return _reject("操作限时配置无效")
	if value.has("runtime_guard"):
		if not value.runtime_guard is Dictionary or not preload("res://scripts/match/rule_budget.gd").new().configure(value.runtime_guard):
			return _reject("规则执行预算无效")
	return true

static func valid_simulation_settings(value:Dictionary) -> bool:
	if not value.has("random_sim_enabled") and not value.has("random_sim_budget_sec"): return true
	if not value.get("random_sim_enabled") is bool or typeof(value.get("random_sim_budget_sec")) not in [TYPE_INT,TYPE_FLOAT]: return false
	var seconds:float = float(value.random_sim_budget_sec)
	return is_finite(seconds) and seconds >= 0 and seconds < 9223372036854775.0

func _reject(reason: String) -> bool:
	error = reason
	return false
