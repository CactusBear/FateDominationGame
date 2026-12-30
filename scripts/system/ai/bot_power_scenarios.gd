extends RefCounted

## 公开威力情景构建（C01）与常规/压力参照档选择（C02）。
## 纯值输入、纯值输出：不读取全局规则单例，不修改任何局面状态，不编造概率或平均值。

const MAX_MODS_PER_SEAT := 8
const MAX_SCENARIOS := 32


## 从公开可见的令咒卡提取仍可支付威力选项；只读模板数值，不读取隐藏手牌或未来牌序。
## 已行动席位不能发动令咒，直接返回空数组；每枚可用令咒的各选项互斥。
static func command_spell_public_gains(pl_data: Dictionary, available: int, acted: bool) -> Array:
	var gains: Array = []
	if acted or available <= 0:
		return gains
	var out_of_game = pl_data.get("out_of_game", {})
	if not (out_of_game is Dictionary):
		return gains
	var cards = out_of_game.get("command_spell", [])
	if not (cards is Array):
		return gains
	for card in cards:
		if not (card is BaseCard):
			continue
		var effects = card._effects if card._effects is Array else []
		for effect in effects:
			if not (effect is BaseEffect):
				continue
			var options: Array = effect._options if effect._options is Array else [{"funcs": effect._funcs}]
			var power_options: Array = []
			for opt in options:
				if not (opt is Dictionary):
					continue
				var delta := _sum_option_power_delta(effect, opt.get("funcs", []))
				if delta > 0:
					power_options.append(delta)
			if power_options.is_empty():
				continue
			var cost_info := _command_spell_cost(effect)
			for copy_index in range(available):
				for option_index in range(power_options.size()):
					gains.append({
						"id": "command_spell_power:%d:%d" % [copy_index, option_index],
						"power_delta": int(power_options[option_index]),
						"mana_cost": float(cost_info.get("mana_cost", 0.0)),
						"uses_command_spell": bool(cost_info.get("uses_command_spell", false)),
						"reveals_true_name": false,
						"one_shot": true,
						"mutex_group": "command_spell_copy:%d" % copy_index,
						"requires_unacted": true,
						"condition_met": true,
					})
	return gains


static func _sum_option_power_delta(effect: BaseEffect, funcs: Variant) -> int:
	if not (funcs is Array):
		return 0
	var total := 0
	for fn in funcs:
		if not (fn is BaseFunc) or fn._name != "edit_data_number" or fn._parameters.size() < 3:
			continue
		if str(fn._parameters[0]) != "total_power_bonus":
			continue
		var raw = fn._parameters[2]
		if raw is Dictionary and raw.has("number_index"):
			var idx := int(raw.number_index)
			if idx >= 0 and idx < effect.numbers.size():
				total += int(round(_num(effect.numbers[idx])))
		else:
			total += int(round(_num(raw)))
	return total


static func _command_spell_cost(effect: BaseEffect) -> Dictionary:
	var out := {"uses_command_spell": false, "mana_cost": 0.0}
	var cost = effect._cost
	if not (cost is Dictionary):
		return out
	var kind := str(cost.get("type", "")).to_lower()
	var amount := float(_num(cost.get("amount", 0.0)))
	if kind.contains("command_spell") and amount > 0.0:
		out["uses_command_spell"] = true
	elif kind == "magic" and amount > 0.0:
		out["mana_cost"] = amount
	return out


static func _num(raw: Variant) -> float:
	if raw is BaseNumber:
		return float(raw.number)
	if raw is int or raw is float:
		return float(raw)
	return 0.0


## 为单个战区或整桌构建相容的公开威力情景。
## participants: Array of {
##   id: int,
##   total_power: int,
##   acted: bool,
##   magic: float,
##   is_magic_immune: bool,
##   already_released: bool,
##   has_unknown_cards: bool,
##   public_gains: Array of {
##     id: String,
##     power_delta: int,
##     mana_cost: float,
##     uses_command_spell: bool,
##     reveals_true_name: bool,
##     one_shot: bool,
##     mutex_group: String,
##     requires_unacted: bool,
##     condition_met: bool,
##   }
## }
static func build_scenarios(participants: Array) -> Dictionary:
	var base_powers: Dictionary = {}
	var seat_options: Array = []
	var has_uncertainty := false

	for raw in participants:
		if not (raw is Dictionary):
			continue
		var pid: int = int(raw.get("id", -1))
		if pid < 0:
			continue
		var base_p: int = int(raw.get("total_power", 0))
		base_powers[pid] = base_p
		if bool(raw.get("has_unknown_cards", false)) or not bool(raw.get("acted", true)):
			has_uncertainty = true
		var gains: Array = raw.get("public_gains", [])
		var compatible := _compatible_seat_states(raw, gains)
		seat_options.append({"id": pid, "states": compatible})

	var baseline_powers: Dictionary = {}
	var baseline_tags: Dictionary = {}
	var pressure_powers: Dictionary = {}
	var pressure_tags: Dictionary = {}
	for entry in seat_options:
		var pid: int = int(entry.id)
		var states: Array = entry.states
		var best_free: Dictionary = states[0]
		var best_pressure: Dictionary = states[0]
		for st in states:
			if not bool(st.scarce):
				if int(st.power) > int(best_free.power):
					best_free = st
			if int(st.power) > int(best_pressure.power) or (int(st.power) == int(best_pressure.power) and bool(best_pressure.scarce) and not bool(st.scarce)):
				best_pressure = st
		baseline_powers[pid] = int(best_free.power)
		baseline_tags[pid] = _state_tags(best_free)
		pressure_powers[pid] = int(best_pressure.power)
		pressure_tags[pid] = _state_tags(best_pressure)

	var combined: Array = [{"powers": {}, "scarce": false, "labels": {}}]
	var truncated := false
	for entry in seat_options:
		var pid: int = int(entry.id)
		var states: Array = entry.states
		var next_combined: Array = []
		for acc in combined:
			for st in states:
				var p_map: Dictionary = acc.powers.duplicate()
				p_map[pid] = int(st.power)
				var l_map: Dictionary = acc.labels.duplicate()
				l_map[pid] = _state_tags(st)
				next_combined.append({
					"powers": p_map,
					"scarce": bool(acc.scarce) or bool(st.scarce),
					"labels": l_map,
				})
				if next_combined.size() >= MAX_SCENARIOS:
					truncated = true
					break
			if truncated:
				break
		combined = next_combined
		if truncated:
			break

	var deduped: Array = []
	var seen: Dictionary = {}
	for sc in combined:
		var key := _powers_key(sc.powers)
		if seen.has(key):
			continue
		seen[key] = true
		deduped.append({
			"powers": sc.powers,
			"scarce": bool(sc.scarce),
			"labels": sc.labels,
		})

	return {
		"base_powers": base_powers,
		"scenarios": deduped,
		"baseline": {
			"kind": "baseline",
			"powers": baseline_powers,
			"tags": baseline_tags,
		},
		"pressure": {
			"kind": "pressure",
			"powers": pressure_powers,
			"tags": pressure_tags,
		},
		"has_uncertainty": has_uncertainty,
		"truncated": truncated,
	}


static func _compatible_seat_states(seat: Dictionary, raw_gains: Array) -> Array:
	var base_p: int = int(seat.get("total_power", 0))
	var acted: bool = bool(seat.get("acted", true))
	var magic: float = float(seat.get("magic", 0.0))
	var immune: bool = bool(seat.get("is_magic_immune", false))
	var already_released: bool = bool(seat.get("already_released", false))

	var eligible: Array = []
	for raw in raw_gains:
		if eligible.size() >= MAX_MODS_PER_SEAT:
			break
		if not (raw is Dictionary):
			continue
		if not bool(raw.get("condition_met", true)):
			continue
		if bool(raw.get("requires_unacted", false)) and acted:
			continue
		var cost: float = maxf(0.0, float(raw.get("mana_cost", 0.0)))
		if not immune and (not is_finite(magic) or cost > magic):
			continue
		eligible.append(raw)

	var states: Array = [{
		"power": base_p,
		"mana_used": 0.0,
		"scarce": false,
		"used_cs": false,
		"used_reveal": false,
		"used_one_shot": false,
		"gain_ids": [],
	}]

	for g in eligible:
		var g_cost: float = 0.0 if immune else maxf(0.0, float(g.get("mana_cost", 0.0)))
		var g_delta: int = int(g.get("power_delta", 0))
		var g_mutex: String = str(g.get("mutex_group", ""))
		var g_cs: bool = bool(g.get("uses_command_spell", false))
		var g_rev: bool = bool(g.get("reveals_true_name", false)) and not already_released
		var g_one: bool = bool(g.get("one_shot", false))
		var g_id: String = str(g.get("id", ""))
		var additions: Array = []
		for st in states:
			if not immune and float(st.mana_used) + g_cost > magic:
				continue
			if not g_mutex.is_empty() and st.get("mutex_groups", {}).has(g_mutex):
				continue
			var next_mutex: Dictionary = st.get("mutex_groups", {}).duplicate()
			if not g_mutex.is_empty():
				next_mutex[g_mutex] = true
			var next_ids: Array = st.gain_ids.duplicate()
			if not g_id.is_empty():
				next_ids.append(g_id)
			var used_cs: bool = bool(st.used_cs) or g_cs
			var used_rev: bool = bool(st.used_reveal) or g_rev
			var used_one: bool = bool(st.used_one_shot) or g_one
			additions.append({
				"power": int(st.power) + g_delta,
				"mana_used": float(st.mana_used) + g_cost,
				"scarce": used_cs or used_rev or used_one,
				"used_cs": used_cs,
				"used_reveal": used_rev,
				"used_one_shot": used_one,
				"gain_ids": next_ids,
				"mutex_groups": next_mutex,
			})
		states.append_array(additions)

	# 同功率同投入标签去重，优先保留非稀缺、低耗方案。
	var by_power: Dictionary = {}
	for st in states:
		var p: int = int(st.power)
		if not by_power.has(p):
			by_power[p] = st
			continue
		var prev: Dictionary = by_power[p]
		var better_scarce: bool = (not bool(st.scarce) and bool(prev.scarce))
		var same_scarce_cheaper: bool = (bool(st.scarce) == bool(prev.scarce) and float(st.mana_used) < float(prev.mana_used))
		if better_scarce or same_scarce_cheaper:
			by_power[p] = st
	var out: Array = []
	for p in by_power.keys():
		out.append(by_power[p])
	out.sort_custom(func(a, b): return int(a.power) < int(b.power))
	return out


static func _state_tags(st: Dictionary) -> Dictionary:
	return {
		"scarce": bool(st.get("scarce", false)),
		"used_cs": bool(st.get("used_cs", false)),
		"used_reveal": bool(st.get("used_reveal", false)),
		"used_one_shot": bool(st.get("used_one_shot", false)),
		"mana_used": float(st.get("mana_used", 0.0)),
		"gain_ids": st.get("gain_ids", []).duplicate(),
	}


static func _powers_key(powers: Dictionary) -> String:
	var keys: Array = powers.keys()
	keys.sort()
	var parts: Array = []
	for k in keys:
		parts.append([int(k), int(powers[k])])
	return str(parts)
