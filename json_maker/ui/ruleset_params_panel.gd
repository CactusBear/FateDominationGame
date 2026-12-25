extends ScrollContainer

const RESOURCE_FIELDS := [
	["magic", "初始魔力", 0],
	["score", "初始战果", -999999],
	["lives", "初始生命", 0],
	["command_spell_count", "初始令咒", 0],
	["command_spell_limit", "令咒上限", 0],
	["magic_limit", "魔力上限", 0],
	["hand_limit", "手牌上限", 0],
	["skill_zone_magic_limit", "技能区魔力上限", 0],
	["play_limit", "出牌上限", 0],
	["regular_play_min", "最低出牌数", 0],
]
const ROUTE_CHOICES := [
	["player", "玩家选路 (player)"],
	["auto", "自动选路 (auto)"],
]
const ROUNDING_CHOICES := [
	["ceil", "向上取整 (ceil)"],
	["floor", "向下取整 (floor)"],
]
const DEAL_SOURCE_CHOICES := [
	["ATTACKS", "攻击牌 (ATTACKS)"],
	["SKILLS", "技能牌 (SKILLS)"],
]
const DEAL_AREA_CHOICES := [
	["deck", "牌库 (deck)"],
	["servant_skills", "技能区 (servant_skills)"],
]

var host
var form
var left_col: VBoxContainer
var right_col: VBoxContainer


func setup(editor) -> void:
	host = editor
	form = editor.form
	size_flags_vertical = SIZE_EXPAND_FILL
	var body: HBoxContainer = form.row(self, 14)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(985, 520)
	left_col = form.panel(body)
	right_col = form.panel(body)


func load_data() -> void:
	_rebuild()


func _rebuild() -> void:
	host.ui.widgets.clear(left_col)
	host.ui.widgets.clear(right_col)
	var data: Dictionary = host.data
	var res: Dictionary = data.initial_resources
	form.title(left_col, "初始资源")
	for spec in RESOURCE_FIELDS:
		var key: String = spec[0]
		form.number(left_col, "Res_" + key, spec[1], int(res.get(key, 0)), func(v): res[key] = v; host.mark_changed(), float(spec[2]))
	form.title(left_col, "选路、计分与终局", 17)
	form.choice(left_col, "RouteMode", "选路方式", ROUTE_CHOICES, str(data.get("route_mode", "player")), func(v): data.route_mode = v; host.mark_changed())
	var steps_spin: SpinBox = form.number(left_col, "RouteMaxSteps", "移动步数上限", int(data.get("route_max_steps", 0)), func(v): data.route_max_steps = v; host.mark_changed(), 0)
	steps_spin.max_value = 4096
	form.number(left_col, "TotalRounds", "总轮数", int(data.get("total_rounds", 11)), func(v): data.total_rounds = v; host.mark_changed(), 1)
	var scoring: Dictionary = data.battle_scoring
	form.number(left_col, "CompMinPlayers", "争胜人数门槛", int(scoring.get("competition_min_players", 2)), func(v): scoring.competition_min_players = v; host.mark_changed(), 1)
	form.choice(left_col, "TieRounding", "并列取整", ROUNDING_CHOICES, str(scoring.get("tie_rounding", "ceil")), func(v): scoring.tie_rounding = v; host.mark_changed())
	form.text(left_col, "TiebreakArea", "决胜战区标识", str(data.get("victory_tiebreak_area_id", "")), func(v): data.victory_tiebreak_area_id = v; host.mark_changed(), "留空表示并列全负")
	_build_deal_rules(data)
	_build_events(data)
	_build_climax_schedule(data)
	_build_climax_keeps(data)


func _build_deal_rules(data: Dictionary) -> void:
	form.title(right_col, "发牌与重洗")
	form.toggle(right_col, "RefillReshuffle", "补牌不足时重洗弃牌堆 (refill_reshuffle_discard)", bool(data.get("refill_reshuffle_discard", true)), func(v): data.refill_reshuffle_discard = v; host.mark_changed())
	var rules: Array = data.card_deal_rules
	for i in rules.size():
		var rule: Dictionary = rules[i]
		var box: HBoxContainer = form.row(right_col, 6)
		var src := _mini_choice(box, "DealSrc_%d" % i, DEAL_SOURCE_CHOICES, str(rule.get("special_key", "ATTACKS")), func(v): rule.special_key = v; host.mark_changed())
		src.size_flags_horizontal = SIZE_EXPAND_FILL
		var area := _mini_choice(box, "DealArea_%d" % i, DEAL_AREA_CHOICES, str(rule.get("area", "deck")), func(v): rule.area = v; host.mark_changed())
		area.size_flags_horizontal = SIZE_EXPAND_FILL
		form.toggle(box, "DealShuffle_%d" % i, "洗牌", bool(rule.get("shuffle", false)), func(v): rule.shuffle = v; host.mark_changed())
		form.toggle(box, "DealConcealed_%d" % i, "暗置", bool(rule.get("concealed", false)), func(v): rule.concealed = v; host.mark_changed())
		form.button(box, "DelDeal_%d" % i, "删", func(): rules.remove_at(i); host.mark_changed(); _rebuild())
	form.button(right_col, "AddDealRule", "＋ 添加发牌规则", func():
		var next_area := "servant_skills" if rules.any(func(r): return r.get("area") == "deck") else "deck"
		var next_src := "SKILLS" if next_area == "servant_skills" else "ATTACKS"
		rules.append({"special_key": next_src, "area": next_area, "shuffle": next_area == "deck", "concealed": false})
		host.mark_changed()
		_rebuild())


func _build_events(data: Dictionary) -> void:
	form.title(right_col, "事件放置 (event_placements)", 17)
	var events: Array = data.event_placements
	for i in events.size():
		var ev: Dictionary = events[i]
		var box: HBoxContainer = form.row(right_col, 6)
		var area_edit := LineEdit.new()
		area_edit.name = "EventArea_%d" % i
		area_edit.text = str(ev.get("area_id", ""))
		area_edit.placeholder_text = "战区标识，如 miyama"
		area_edit.size_flags_horizontal = SIZE_EXPAND_FILL
		area_edit.text_changed.connect(func(v): ev.area_id = v; host.mark_changed())
		box.add_child(area_edit)
		form.toggle(box, "EventConcealed_%d" % i, "暗置", bool(ev.get("concealed", false)), func(v): ev.concealed = v; host.mark_changed())
		form.button(box, "DelEvent_%d" % i, "删", func(): events.remove_at(i); host.mark_changed(); _rebuild())
	form.button(right_col, "AddEventPlacement", "＋ 添加事件位", func():
		events.append({"area_id": "miyama", "concealed": false})
		host.mark_changed()
		_rebuild())


func _build_climax_schedule(data: Dictionary) -> void:
	form.title(right_col, "高潮局势日程 (climax_schedule)", 17)
	var sched: Dictionary = data.climax_schedule
	var keys := _sorted_round_keys(sched)
	for i in keys.size():
		var k: String = keys[i]
		var box: HBoxContainer = form.row(right_col, 6)
		var round_spin: SpinBox = host.ui.widgets.spin(k.to_int(), false)
		round_spin.name = "ClimaxRound_%d" % i
		round_spin.min_value = 1
		round_spin.custom_minimum_size.x = 84
		round_spin.value_changed.connect(func(v):
			var nk := str(int(v))
			if nk == k or sched.has(nk): return
			var val = sched[k]
			sched.erase(k)
			sched[nk] = val
			host.mark_changed()
			_rebuild())
		box.add_child(round_spin)
		var tpl := LineEdit.new()
		tpl.name = "ClimaxTpl_%d" % i
		tpl.text = str(sched[k])
		tpl.placeholder_text = "高潮局势标识，如 night_of_fate"
		tpl.size_flags_horizontal = SIZE_EXPAND_FILL
		tpl.text_changed.connect(func(v): sched[k] = v; host.mark_changed())
		box.add_child(tpl)
		form.button(box, "DelClimax_%d" % i, "删", func(): sched.erase(k); host.mark_changed(); _rebuild())
	form.button(right_col, "AddClimax", "＋ 添加高潮局势", func():
		var r := mini(int(data.get("total_rounds", 11)), 9)
		while sched.has(str(r)) and r < int(data.get("total_rounds", 11)):
			r += 1
		if sched.has(str(r)):
			r = 1
			while sched.has(str(r)): r += 1
		sched[str(r)] = "night_of_fate"
		host.mark_changed()
		_rebuild())


func _build_climax_keeps(data: Dictionary) -> void:
	form.title(right_col, "淘汰保留人数 (climax_keep_counts)", 17)
	var keeps: Dictionary = data.climax_keep_counts
	var keys := _sorted_round_keys(keeps)
	for i in keys.size():
		var k: String = keys[i]
		var box: HBoxContainer = form.row(right_col, 6)
		var round_spin: SpinBox = host.ui.widgets.spin(k.to_int(), false)
		round_spin.name = "KeepRound_%d" % i
		round_spin.min_value = 1
		round_spin.custom_minimum_size.x = 84
		round_spin.value_changed.connect(func(v):
			var nk := str(int(v))
			if nk == k or keeps.has(nk): return
			var val = keeps[k]
			keeps.erase(k)
			keeps[nk] = val
			host.mark_changed()
			_rebuild())
		box.add_child(round_spin)
		var count_spin: SpinBox = host.ui.widgets.spin(int(keeps[k]), false)
		count_spin.name = "KeepCount_%d" % i
		count_spin.min_value = 0
		count_spin.size_flags_horizontal = SIZE_EXPAND_FILL
		count_spin.value_changed.connect(func(v): keeps[k] = int(v); host.mark_changed())
		box.add_child(count_spin)
		form.button(box, "DelKeep_%d" % i, "删", func(): keeps.erase(k); host.mark_changed(); _rebuild())
	form.button(right_col, "AddKeep", "＋ 添加淘汰保留", func():
		var r := maxi(1, int(data.get("total_rounds", 11)) - 1)
		while keeps.has(str(r)) and r > 1: r -= 1
		if keeps.has(str(r)):
			r = 1
			while keeps.has(str(r)): r += 1
		keeps[str(r)] = 2
		host.mark_changed()
		_rebuild())


func _sorted_round_keys(dict: Dictionary) -> Array:
	var keys: Array = dict.keys().map(func(x): return str(x))
	keys.sort_custom(func(a: String, b: String): return a.to_int() < b.to_int())
	return keys


func _mini_choice(parent: Control, key: String, items: Array, selected: String, change: Callable) -> OptionButton:
	var input := OptionButton.new()
	input.name = key
	var picked := -1
	for i in items.size():
		input.add_item(str(items[i][1]))
		input.set_item_metadata(i, str(items[i][0]))
		if str(items[i][0]) == selected: picked = i
	if picked >= 0: input.select(picked)
	input.item_selected.connect(func(idx: int): change.call(str(input.get_item_metadata(idx))))
	parent.add_child(input)
	return input
