extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func _self_effects_of(player_data:Dictionary) -> Variant:
	var owned = player_data.get("self_effects")
	return owned if owned is Array else null

func reset_round_option_counts():
	for effect:BaseEffect in rt.pub["effect_pool"]:
		if effect.has_options():
			reset_effect_option_counts(effect)

func reset_effect_option_counts(effect:BaseEffect):
	if effect._reset_counts_each_round:
		effect._option_use_counts.clear()
		effect._option_quantities.clear()
		ReplayChanges.track_container(effect._option_use_counts)
		ReplayChanges.track_container(effect._option_quantities)

func get_option_use_count(effect:BaseEffect, option_index:int) -> int:
	return effect._option_use_counts.get(option_index, 0) as int

func get_total_use_count(effect:BaseEffect) -> int:
	var total := 0
	for v in effect._option_use_counts.values():
		total += v as int
	return total

func get_source_resource_level(effect:BaseEffect) -> int:
	if !effect._consumes_source_resource or effect.from == null:
		return -1
	if !("_buff_level" in effect.from):
		return -1
	var lvl = effect.from._buff_level
	return (lvl.number as int) if lvl is BaseNumber else -1

func is_option_available(effect:BaseEffect, option_index:int, extra_count:int = 1) -> bool:
	if option_index < 0 or option_index >= effect._options.size():
		return false
	var opt_max:int = effect._options[option_index].get("max_uses", -1) as int
	if opt_max != -1 and get_option_use_count(effect, option_index) + extra_count > opt_max:
		return false
	if effect._max_total_uses != -1 and get_total_use_count(effect) + extra_count > effect._max_total_uses:
		return false
	if effect._max_choices != -1 and extra_count > effect._max_choices:
		return false
	if effect._options[option_index].get("select_location", null) is Dictionary and !_location_option_origin_allowed(effect, effect._options[option_index].get("select_location", {})):
		return false
	#声明了玩家目标但候选集为空（如所在战场没有别的玩家）时该选项不可选：
	#与"起点不在声明战区"同一条口径，避免玩家点下去才发现没有可点的目标
	if effect._options[option_index].get("select_players", null) is Dictionary:
		var pl_spec:Dictionary = effect._options[option_index].get("select_players", {})
		if int(pl_spec.get("min", 1)) > 0 and rt.mod_choice_queries.get_player_selection_candidates(pl_spec, effect).is_empty():
			return false
	var res_level := get_source_resource_level(effect)
	if res_level != -1 and extra_count > res_level:
		return false
	# 选项可声明发动前置查询（如「本回合必须打出了某种牌」）。这里必须在"能不能选"这一层预判，
	# 否则玩家会看到一条点下去才被拒的选项；预判阶段不推消息，避免每帧刷提示
	if !_option_activation_requirements_met(effect, {option_index: extra_count}, true):
		return false
	return true

func location_option_origin_allowed(effect:BaseEffect, spec:Dictionary) -> bool:
	return _location_option_origin_allowed(effect, spec)

func _location_option_origin_allowed(effect:BaseEffect, spec:Dictionary) -> bool:
	if not rt.mod_effect_registry._effect_entry_is_current(effect) or effect._trigger_player_id == -1:
		return false
	var player_data:Dictionary = GameDataManager.find_player_data(effect._trigger_player_id)
	if player_data.is_empty(): return false
	var origin:BaseLocation = player_data.get("location") as BaseLocation
	var area:BaseMapArea = origin.get_from() as BaseMapArea if origin != null else null
	if area == null:
		return false
	#未声明起点限制时不限制：卡面「移动至任意地点」这类没有起点条件，
	#与"未声明 owner 就挑自己的牌"同一口径（缺声明=不限，而不是恒假）
	#位置选择是一次移动：身处被锁战区（固有结界等）时不能离开，选项整体不可用。
	#与落位 SetLocation 共用同一份战区锁查询，界面与 AI 因此不会再弹出这个选项
	if SetLocation.area_locked(area):
		return false
	var allowed:Array = spec.get("allowed_origin_areas", []) as Array
	return allowed.is_empty() or allowed.has(str(area._area_name))

func has_available_options(effect:BaseEffect) -> bool:
	if effect._consumes_source_resource and get_source_resource_level(effect) == 0:
		return false
	for i in range(effect._options.size()):
		if is_option_available(effect, i, 1):
			return true
	return false

func validate_selection(effect:BaseEffect, selection:Dictionary) -> bool:
	if selection.is_empty():
		return false
	var total := 0
	for idx in selection.keys():
		var count:int = selection[idx] as int
		if !(idx is int) or count <= 0:
			return false
		if idx < 0 or idx >= effect._options.size():
			return false
		var opt_max:int = effect._options[idx].get("max_uses", -1) as int
		if opt_max != -1 and get_option_use_count(effect, idx) + count > opt_max:
			return false
		total += count
	if effect._max_choices != -1 and total > effect._max_choices:
		return false
	if effect._max_total_uses != -1 and get_total_use_count(effect) + total > effect._max_total_uses:
		return false
	var res_level := get_source_resource_level(effect)
	if res_level != -1 and total > res_level:
		return false
	return true

func _option_activation_requirements_met(effect:BaseEffect, selection:Dictionary, silent:bool = false) -> bool:
	var previous_effect = rt.pub["activating_eff"]
	var previous_vars:Array = effect._self_vars.duplicate()
	rt.pub["activating_eff"] = effect
	for idx in selection.keys():
		if !(idx is int) or idx < 0 or idx >= effect._options.size():
			continue
		var requirements = effect._options[idx].get("activation_requirements", [])
		if !(requirements is Array):
			continue
		for requirement in requirements:
			if !(requirement is Dictionary):
				continue
			effect.set_self_vars([])
			var final_result = null
			var called:bool = false
			for desc in (requirement.get("funcs", []) as Array):
				var outcome:Array = rt.mod_func_executor.run_func_descriptor(desc, effect, effect.runtime_context())
				if bool(outcome[0]):
					called = true
					final_result = outcome[1]
			var passed:bool = called
			if final_result is BaseNumber:
				passed = passed and final_result.number != 0
			elif final_result == null:
				passed = false
			else:
				passed = passed and bool(final_result)
			if !passed:
				var message:String = str(requirement.get("message", "无法发动该选项"))
				if !silent:
					rt.mod_announcements.push_message(message, effect._trigger_player_id)
				effect.set_self_vars(previous_vars)
				rt.pub["activating_eff"] = previous_effect
				return false
	effect.set_self_vars(previous_vars)
	rt.pub["activating_eff"] = previous_effect
	return true

func record_selection_usage(effect:BaseEffect, selection:Dictionary):
	var total := 0
	for idx in selection.keys():
		var count:int = selection[idx] as int
		effect._option_use_counts[idx] = get_option_use_count(effect, idx) + count
		total += count
	ReplayChanges.track_container(effect._option_use_counts)
	if effect._consumes_source_resource and effect.from != null and ("_buff_level" in effect.from):
		var lvl = effect.from._buff_level
		if lvl is BaseNumber:
			lvl.minus(BaseNumber.new(total))
	effect._chosen_selection = selection.duplicate()
	#选项使用事实：记下"谁用了哪个效果的哪一项"，供后续规则查询（如"本回合是否以令咒获得过魔力"）。
	#带选项标签，让查询按语义匹配而不是按下标——选项顺序或文案变化不会让规则静默失效
	for idx in selection.keys():
		if !(idx is int) or idx < 0 or idx >= effect._options.size():
			continue
		var opt:Dictionary = effect._options[idx]
		var tags:Array = (opt.get("tags", []) as Array).duplicate()
		tags.append("option_used")
		GameLog.record("option_used", effect._trigger_player_id, -1, "", effect, tags,
			{"effect_name": effect._name, "option_index": int(idx),
				"option_name": str(opt.get("shown_option_name", ""))})

func get_chosen_funcs(effect:BaseEffect) -> Array:
	return effect.get_chosen_funcs()

func get_all_players_id():
	return GameData.player_data_library.keys()

func resolve_player_id(player_id:int) -> int:
	if player_id != -1:
		return player_id
	if rt.pub["activating_eff"] != null and rt.pub["activating_eff"]._trigger_player_id != -1:
		return rt.pub["activating_eff"]._trigger_player_id
	return GameData.player_id

func get_player_order_ids() -> Array:
	return GameDataManager.get_domain_ordered_player_ids()

func get_player_order_index(player_id:int) -> int:
	var i = get_player_order_ids().find(player_id)
	if i == -1:
		return GameData.player_max + 1
	return i
