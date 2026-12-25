extends RefCounted

const GLOBAL_FIELDS := ["magic_limit", "hand_limit", "skill_zone_magic_limit"]
const PLAYER_FIELDS := ["magic", "score", "lives", "command_spell_count", "command_spell_limit", "play_limit", "regular_play_min"]
const MAX_EXACT := 9007199254740991
const Defaults = preload("res://scripts/system/global/default_match_rules.gd")

class Prepared:
	var values: Dictionary
	var per_player: Dictionary
	var progress_rules: Dictionary

	func _init(shared: Dictionary, overrides: Dictionary, progress: Dictionary) -> void:
		values = shared
		per_player = overrides
		progress_rules = progress


static func from_standard(player_ids: Array, variant: Dictionary = {}) -> Dictionary:
	# 局外玩家模板不依赖当前安装的对局包。
	return prepare(LoadHelper.resolve_path(LoadHelper.DATA_DIR_NAME).path_join("rulesets").path_join(Defaults.IDENTITY.ruleset + ".json"), player_ids, variant)

static func prepare(path: String, player_ids: Array, variant: Dictionary = {}) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not parser.data is Dictionary:
		return _invalid(path, "无法读取标准规则 JSON")
	return prepare_definition(parser.data, path, player_ids, variant, Defaults.IDENTITY.ruleset)


static func validate_definition(definition: Variant, path: String) -> Dictionary:
	if not definition is Dictionary:
		return _invalid(path, "规则集必须为对象")
	var rule_id = definition.get("id")
	if not rule_id is String or not rule_id.is_valid_identifier():
		return _invalid(path + ".id", "规则集标识需由字母、数字或下划线组成，不能以数字开头")
	var display_name = definition.get("name")
	if not display_name is String or display_name.strip_edges().is_empty():
		return _invalid(path + ".name", "规则集名称不能为空")
	return prepare_definition(definition, path, [], {}, rule_id)


static func prepare_definition(definition: Dictionary, path: String, player_ids: Array, variant: Dictionary, expected_id: String) -> Dictionary:
	if definition.get("version") != 1 or definition.get("id") != expected_id:
		return _invalid(path, "标准规则的格式或标识无效")
	var defaults = definition.get("initial_resources")
	var allowed := GLOBAL_FIELDS + PLAYER_FIELDS
	if not defaults is Dictionary or defaults.size() != allowed.size() or not _valid_values(defaults, allowed):
		return _invalid(path + ".initial_resources", "初始资源字段或整数值无效")
	for key in variant:
		if key not in ["initial_resources", "player_overrides"]: return _invalid(str(key), "未知开局配置字段")
	var shared = variant.get("initial_resources", {})
	if not shared is Dictionary or not _valid_values(shared, allowed):
		return _invalid("initial_resources", "初始资源字段或整数值无效")
	var values: Dictionary = defaults.merged(shared, true)
	if not _valid_limits(values): return _invalid("initial_resources", "初始令咒或最低出牌数超出上限")
	var overrides = variant.get("player_overrides", {})
	if not overrides is Dictionary: return _invalid("player_overrides", "需要按席位 ID 索引的对象")
	var per_player := {}
	for key in overrides:
		var location := "player_overrides.%s" % str(key)
		var supplied = overrides[key]
		if not key is String or not key.is_valid_int() or str(key.to_int()) != key or not player_ids.has(key.to_int()):
			return _invalid(location, "席位 ID 未登记")
		if not supplied is Dictionary or not _valid_values(supplied, PLAYER_FIELDS + ["magic_limit", "hand_limit"]):
			return _invalid(location, "个人覆盖字段或整数值无效")
		if not _valid_limits(values.merged(supplied, true)):
			return _invalid(location, "初始令咒或最低出牌数超出上限")
		per_player[key.to_int()] = supplied.duplicate()
	var deck_rules := _prepare_decks(definition, path)
	if not deck_rules.ok: return deck_rules
	var calendar := preload("res://scripts/system/global/match_calendar_definition.gd").prepare(definition, path)
	if not calendar.ok: return calendar
	const Scoring = preload("res://scripts/system/global/battle_scoring.gd")
	var scoring = definition.get("battle_scoring", Scoring.STANDARD.duplicate())
	if not Scoring.valid(scoring):
		return _invalid(path + ".battle_scoring", "参战人数门槛或并列取整配置无效")
	var progress: Dictionary = deck_rules.values.merged(calendar.values)
	progress.battle_scoring = scoring
	var mode = definition.get("route_mode", Defaults.ROUTE_MODE_PLAYER)
	if not mode is String or mode not in Defaults.ROUTE_MODES:
		return _invalid(path + ".route_mode", "选路方式必须为 %s" % " 或 ".join(Defaults.ROUTE_MODES))
	var steps = definition.get("route_max_steps", 0)
	# JSON 的数字以浮点数读取，先确认是精确整数再转换。
	if steps is float and is_finite(steps) and absf(steps) <= MAX_EXACT and floor(steps) == steps:
		steps = int(steps)
	if not Defaults.valid_route_max_steps(steps):
		return _invalid(path + ".route_max_steps", "移动步数上限必须是 0 到 %d 的整数" % Defaults.MAX_CONFIGURED_ROUTE_STEPS)
	progress.route_mode = mode
	progress.route_max_steps = steps
	var tiebreak = definition.get("victory_tiebreak_area_id", "miyama")
	if not tiebreak is String:
		return _invalid(path + ".victory_tiebreak_area_id", "决胜战区必须为战区标识，空串表示并列全负")
	progress.victory_tiebreak_area_id = tiebreak
	var phases := preload("res://scripts/system/global/match_phase_definition.gd").prepare(definition.get("phases"), path)
	if not phases.ok: return phases
	progress.phases = phases.values
	var flow := preload("res://scripts/system/global/match_phase_flow.gd").prepare(definition.get("phase_flow"), progress.phases, path)
	if not flow.ok: return flow
	progress.phase_flow = flow.value
	return {"ok":true, "resources":Prepared.new(values, per_player, progress)}


static func _prepare_decks(definition: Dictionary, path: String) -> Dictionary:
	var rules = definition.get("card_deal_rules")
	if not rules is Array: return _invalid(path + ".card_deal_rules", "需要发牌计划数组")
	var destinations := {}
	for index in rules.size():
		var rule = rules[index]
		var field := "%s.card_deal_rules[%d]" % [path, index]
		if not rule is Dictionary or rule.size() != 4:
			return _invalid(field, "需要来源、目标牌区、洗牌与暗置字段")
		if rule.get("special_key") not in ["ATTACKS", "SKILLS"] or rule.get("area") not in ["deck", "servant_skills"]:
			return _invalid(field, "未知从者牌来源或目标牌区")
		if not rule.get("shuffle") is bool or not rule.get("concealed") is bool:
			return _invalid(field, "洗牌与暗置必须是布尔值")
		if destinations.has(rule.area): return _invalid(field + ".area", "目标牌区重复")
		destinations[rule.area] = true
	var reshuffle = definition.get("refill_reshuffle_discard")
	if not reshuffle is bool: return _invalid(path + ".refill_reshuffle_discard", "补牌重洗必须是布尔值")
	return {"ok":true, "values":{"card_deal_rules":rules, "refill_reshuffle_discard":reshuffle}}


static func _valid_values(values: Dictionary, allowed: Array) -> bool:
	for key in values:
		var value = values[key]
		if key not in allowed or not (value is int or value is float): return false
		if not is_finite(value) or absf(value) > MAX_EXACT or floor(value) != value: return false
		if value < 0 and key != "score": return false
	return true


static func _valid_limits(values: Dictionary) -> bool:
	return values.command_spell_count <= values.command_spell_limit and values.regular_play_min <= values.play_limit


static func _invalid(field: String, reason: String) -> Dictionary:
	return {"ok":false, "error":"%s: %s" % [field, reason]}
