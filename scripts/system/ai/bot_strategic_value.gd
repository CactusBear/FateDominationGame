extends RefCounted

## F03 资源与组合协同估值 + F04 多人竞争目标净收益（纯函数，无副作用）。
## 绝不读取或依赖真人/AI 控制者身份；同桌互换控制者时结果严格一致。


## 计算使用一组牌后失去的未来已公开组合协同成本。
## opportunities_left <= 0（如终局）或 guaranteed_win 时储备价值归零。
static func synergy_reserve_cost(used_card_ids: Array, known_combos: Array, opportunities_left: int, guaranteed_win: bool = false, is_disposable_card: Dictionary = {}) -> float:
	if guaranteed_win or opportunities_left <= 0:
		return 0.0
	var used_set := {}
	for cid in used_card_ids:
		used_set[str(cid)] = true
	var cost: float = 0.0
	for combo in known_combos:
		if not combo is Dictionary:
			continue
		var members: Array = combo.get("cards", [])
		var bonus: float = maxf(0.0, float(combo.get("future_bonus", 0.0)))
		if members.is_empty() or bonus <= 0.0:
			continue
		var uses_member := false
		for m in members:
			if used_set.has(str(m)):
				uses_member = true
				break
		if not uses_member:
			continue
		# 有低价替代且仍保留组合能力时不计全部协同损失
		var has_alt := bool(combo.get("has_substitute", false))
		cost += bonus * (0.25 if has_alt else 1.0)
	for cid in used_set:
		if bool(is_disposable_card.get(cid, false)):
			# 一次性底牌或可回收牌不重复计未来协同
			cost += maxf(0.0, float(combo_discount(is_disposable_card[cid])))
	return cost


static func combo_discount(flag: Variant) -> float:
	if flag is float or flag is int:
		return float(flag)
	return 0.0


## 终局剩余魔力储备价值：非终局保留低价值用于后续付款，终局或确定夺冠时归零。
static func leftover_magic_value(remaining_magic: float, opportunities_left: int, guaranteed_win: bool = false, mana_unit_value: float = 0.08) -> float:
	if guaranteed_win or opportunities_left <= 0 or remaining_magic <= 0.0:
		return 0.0
	return remaining_magic * maxf(0.0, mana_unit_value)


## 战败触发收益修正：拥有明确的战败获益时，净收益应计入战败补偿，避免盲目堆高威力。
static func defeat_trigger_compensation(wins_expected: bool, defeat_bonus: float) -> float:
	if wins_expected or defeat_bonus <= 0.0:
		return 0.0
	return defeat_bonus


## F04 多人竞争目标净收益：仅计候选相对基准让竞争者真正损失/获得的收益差，
## 代理关系按 represented_map 归并（不包含任何控制者是真人/AI 的信息）。
static func rival_net_delta(bot_id: int, base_scores: Dictionary, cand_scores: Dictionary, represented_map: Dictionary = {}, mode: String = "normal") -> float:
	var self_rep: int = int(represented_map.get(bot_id, bot_id))
	var my_base: float = float(base_scores.get(bot_id, 0.0))
	var my_cand: float = float(cand_scores.get(bot_id, my_base))
	var my_gain: float = my_cand - my_base
	var max_rival_base: float = -INF
	var leader_id: int = -1
	for raw_id in base_scores:
		var id := int(raw_id)
		if int(represented_map.get(id, id)) == self_rep:
			continue
		var s := float(base_scores[raw_id])
		if s > max_rival_base:
			max_rival_base = s
			leader_id = id
	if leader_id == -1:
		return my_gain
	var rival_delta_sum: float = 0.0
	var already_suppressed := false
	for raw_id in base_scores:
		var id := int(raw_id)
		if int(represented_map.get(id, id)) == self_rep:
			continue
		var b := float(base_scores[raw_id])
		var c := float(cand_scores.get(raw_id, b))
		if id == leader_id and c < b:
			already_suppressed = true
		# 压制与自身分差变化不重复叠加：仅按竞争威胁权重计相对对手得分变化
		var threat_weight: float = 0.5 if (mode == "final" and id == leader_id) else (0.35 if mode == "climax" else 0.25)
		rival_delta_sum += (b - c) * threat_weight
	# 如果已经有第三方压制领跑者且我没有直接增益，不再叠加额外围攻奖励
	if already_suppressed and my_gain <= 0.0 and float(cand_scores.get(leader_id, max_rival_base)) < max_rival_base:
		return my_gain
	return my_gain + rival_delta_sum
