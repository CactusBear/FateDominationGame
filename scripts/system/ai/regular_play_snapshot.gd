extends RefCounted

const Search = preload("res://scripts/system/ai/group_search.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")

## 公开复用：检查场面是否存在动态战力查询钩子（rule_bot 与快照共用）。
static func has_dynamic_board_power() -> bool:
	var board: Array = [MapData.active_situation] if MapData.active_situation != null else []
	for area in MapData.areas:
		board.append_array(area._events)
	for card in board:
		for effect in card._effects:
			if not effect._power_query.is_empty():
				return true
	return false

## 公开复用：生成无特效卡牌的等价去重键（rule_bot 与快照共用）。
static func card_equiv_key(card, in_play: bool) -> Variant:
	if card == null or not card._effects.is_empty() or not card._play_requirements.is_empty() or card._need_extra_play or not card._keywords.is_empty() or not card._faces.is_empty() or not card._attached_cards.is_empty():
		return null
	var script = card.get_script()
	var script_path: String = script.resource_path if script != null else ""
	return str([script_path, card._name, card._cost.number, card._cost_discount.number, card._power.number, card._attributes, card.get("_category"), card._is_concealed, card.get("_is_awakened"), card.get("_ignore_limit"), in_play])

## 生成常规出牌状态签名，用于提交前检测同回合/同阶段内支付、状态或手牌属性变动。
static func state_signature(bot_id: int, data: Dictionary, candidates: Array, baseline: int) -> Array:
	var card_sigs: Array = []
	for card in candidates:
		if card == null:
			card_sigs.append(null)
			continue
		card_sigs.append([
			card.get_instance_id(),
			float(card._cost.number),
			float(card._cost_discount.number),
			int(card._power.number),
			bool(card._is_concealed),
			card.get("_is_awakened") == true,
			RegularPlay.in_play_zone(data, card),
		])
	var magic_num: float = float(data.magic.number) if data.get("magic") is BaseNumber else NAN
	var disc_val = data.get("attack_cost_discount", 0.0)
	var disc: float = float(disc_val.number) if disc_val is BaseNumber else (float(disc_val) if disc_val is int or disc_val is float else 0.0)
	return [
		baseline,
		magic_num,
		disc,
		bool(data.get("is_magic_immune", false)),
		RegularPlay.played_count(bot_id),
		RegularPlay.Rules.has_faceup(bot_id),
		card_sigs,
	]

## 将无动态钩子、无特殊追加/限制条件的常规出牌局面快照成纯值字典，
## 供 WorkerThreadPool 在后台线程中零全局依赖执行 GroupSearch。
static func try_build(bot_id: int, payment: Dictionary, candidates: Array, data: Dictionary, eval_ctx: Dictionary, baseline: int) -> Dictionary:
	if data.is_empty() or bool(data.get("is_out", false)) or RegularPlay.completed(bot_id):
		return {}
	if GameProgress.current_player_id != bot_id or not GameProgress.is_phase_for(bot_id, "action"):
		return {}
	if not data.get("power_modifiers", []).is_empty():
		return {}
	if PlayerBuffsHaveEffect.new().exec(CannotPlayCardsEffect.EFFECT_NAME, bot_id):
		return {}
	if has_dynamic_board_power():
		return {}
	if not (data.get("magic") is BaseNumber):
		return {}
	var cur_magic: float = float(data.magic.number)
	var magic_limit: float = float(GameData.player_magic_limit(bot_id).number)
	var effective_magic: float = minf(cur_magic, magic_limit)
	if not is_finite(cur_magic) or not is_finite(effective_magic):
		return {}
	var start_magic: float = RegularPlay.Rules.start_magic(bot_id)
	var immune: bool = bool(data.get("is_magic_immune", false))
	var counts := CardCountsPower.new()
	var contract: Dictionary = RegularPlay.Queries.group_contract(bot_id, payment)
	var card_info: Array = []
	for i in range(candidates.size()):
		var card = candidates[i]
		if not card is BaseHandCard:
			return {}
		if card._need_extra_play or not card._play_requirements.is_empty() or not card._keywords.is_empty() or not card._faces.is_empty() or not card._attached_cards.is_empty():
			return {}
		var in_play: bool = RegularPlay.in_play_zone(data, card)
		var card_cost: float = float(RegularPlay.cost(card, data))
		if not is_finite(card_cost) or card_cost < 0.0:
			return {}
		var allow_hidden: bool = in_play and card is BaseAttack and not card._need_extra_play
		var faceup_ok: bool = RegularPlay.faceup_allowed(card, bot_id, start_magic, false, payment, false)
		if faceup_ok and not immune:
			# 确保该张牌明置支付严格符合纯值扣魔模型（无特殊代付/减免/免疫例外）。
			if not PayMagic.can_pay(BaseNumber.new(card_cost), bot_id, effective_magic, false, payment.get("source"), payment.get("data"), payment.get("magic")):
				return {}
			if cur_magic < card_cost:
				return {}
		card_info.append({
			"index": i,
			"power": int(card._power.number),
			"cost": card_cost,
			"raw_cost": float(card._cost.number),
			"is_hand_card": true,
			"in_play_zone": in_play,
			"counts_faceup": bool(counts.counts_when_played(card, false, bot_id)),
			"counts_hidden": bool(counts.counts_when_played(card, true, bot_id)),
			"allow_faceup": faceup_ok,
			"allow_hidden": allow_hidden,
			"reveals_true_name": Evaluator.card_reveals_true_name(card),
			"equiv_key": card_equiv_key(card, in_play),
		})
	return {
		"cards": card_info,
		"magic": cur_magic,
		"is_magic_immune": immune,
		"played_count": RegularPlay.played_count(bot_id),
		"has_faceup": RegularPlay.Rules.has_faceup(bot_id),
		"min": int(contract.get("min", RegularPlay.minimum(bot_id))),
		"limit": int(contract.get("limit", RegularPlay.limit(bot_id))),
		"require_faceup": bool(contract.get("require_faceup", false)),
		"baseline": baseline,
		"eval_ctx": {
			"battlefield": bool(eval_ctx.get("battlefield", false)),
			"engaged": bool(eval_ctx.get("engaged", false)),
			"baseline": int(eval_ctx.get("baseline", baseline)),
			"target_win_power": int(eval_ctx.get("target_win_power", 0)),
			"urgency": float(eval_ctx.get("urgency", 1.0)),
			"is_magic_immune": immune,
			"already_released": bool(eval_ctx.get("already_released", false)),
			"reveal_penalty": float(eval_ctx.get("reveal_penalty", 0.0)),
		},
	}

## 纯线程安全：只读取传入的纯值 snapshot，不触碰任何全局单例或场景树。
static func run_search(snapshot: Dictionary, node_budget: int, timeout_usec: int, cancel_box: Dictionary = {}) -> Dictionary:
	var started: int = Time.get_ticks_usec()
	var card_info: Array = snapshot.get("cards", [])
	var n: int = card_info.size()
	var items: Array = []
	for i in range(n):
		items.append(i)
	var magic: float = float(snapshot.get("magic", 0.0))
	var immune: bool = bool(snapshot.get("is_magic_immune", false))
	var played_count: int = int(snapshot.get("played_count", 0))
	var has_faceup: bool = bool(snapshot.get("has_faceup", false))
	var eff_min: int = int(snapshot.get("min", 0))
	var max_limit: int = int(snapshot.get("limit", 0))
	var require_faceup: bool = bool(snapshot.get("require_faceup", false))
	var baseline: int = int(snapshot.get("baseline", 0))
	var eval_ctx: Dictionary = snapshot.get("eval_ctx", {})

	var prefix_ok := func(indices: Array, flags: Array) -> bool:
		if indices.size() != flags.size():
			return false
		var rem: float = magic
		var seen: Dictionary = {}
		for k in range(indices.size()):
			var idx: int = int(indices[k])
			if seen.has(idx):
				return false
			seen[idx] = true
			var info: Dictionary = card_info[idx]
			if bool(flags[k]):
				if not bool(info.allow_hidden):
					return false
			else:
				if not bool(info.allow_faceup):
					return false
				if not immune:
					var cost: float = float(info.cost)
					if not is_finite(rem) or not is_finite(rem - cost) or rem < cost:
						return false
					rem -= cost
		return true

	var legal_fn := func(indices: Array, flags: Array) -> bool:
		if indices.is_empty() or not prefix_ok.call(indices, flags):
			return false
		var total_base: int = played_count + indices.size()
		if total_base < eff_min or total_base > max_limit:
			return false
		if not require_faceup or has_faceup:
			return true
		for f in flags:
			if not bool(f):
				return true
		return false

	var can_extend := func(indices: Array, flags: Array, left: Array, self_ref: Array) -> bool:
		if legal_fn.call(indices, flags):
			return true
		if played_count + indices.size() >= max_limit or left.is_empty():
			return false
		var rem: float = magic
		if not immune:
			for k in range(indices.size()):
				if not bool(flags[k]):
					rem -= float(card_info[int(indices[k])].cost)
		var tried: Dictionary = {}
		for j in range(left.size()):
			var next_idx: int = int(left[j])
			var info: Dictionary = card_info[next_idx]
			var key = info.equiv_key
			if key != null and tried.has(key):
				continue
			if key != null:
				tried[key] = true
			var next_left: Array = left.slice(j + 1)
			for hidden in [false, true]:
				if hidden:
					if not bool(info.allow_hidden):
						continue
				else:
					var cost: float = float(info.cost)
					if not bool(info.allow_faceup) or (not immune and (not is_finite(rem) or not is_finite(rem - cost) or rem < cost)):
						continue
				var ni: Array = indices.duplicate()
				var nf: Array = flags.duplicate()
				ni.append(next_idx)
				nf.append(hidden)
				if self_ref[0].call(ni, nf, next_left, self_ref):
					return true
		return false

	var ext_holder: Array = [can_extend]
	var modes_fn := func(indices: Array, flags: Array, next_item) -> Array:
		var next_idx: int = int(next_item)
		if indices.has(next_idx):
			return []
		if not indices.is_empty() and not prefix_ok.call(indices, flags):
			return []
		var left: Array = []
		for j in range(n):
			if j != next_idx and not indices.has(j):
				left.append(j)
		var res: Array = []
		for hidden in [false, true]:
			var ni: Array = indices.duplicate()
			var nf: Array = flags.duplicate()
			ni.append(next_idx)
			nf.append(hidden)
			if not prefix_ok.call(ni, nf):
				continue
			if can_extend.call(ni, nf, left, ext_holder):
				res.append(hidden)
		return res

	var score_fn := func(indices: Array, flags: Array) -> float:
		var total: float = float(baseline)
		for k in range(indices.size()):
			var info: Dictionary = card_info[int(indices[k])]
			if bool(info.counts_hidden if bool(flags[k]) else info.counts_faceup):
				total += float(info.power)
		return Evaluator.evaluate_group_plain(eval_ctx, total, indices, flags, card_info)

	var upper_fn := func(indices: Array, flags: Array, start: int) -> float:
		var value: float = float(baseline)
		for k in range(indices.size()):
			var info: Dictionary = card_info[int(indices[k])]
			if bool(info.counts_hidden if bool(flags[k]) else info.counts_faceup):
				value += float(info.power)
		for j in range(start, n):
			value += float(maxi(0, int(card_info[j].power)))
		return Evaluator.evaluate_upper_bound_plain(eval_ctx, value, indices, flags, card_info)

	var equiv_fn := func(item) -> Variant:
		return card_info[int(item)].equiv_key

	var current_fn := Callable()
	if not cancel_box.is_empty():
		current_fn = func() -> bool:
			return not bool(cancel_box.get("cancelled", false))

	var search := Search.new(items, modes_fn, legal_fn, score_fn, upper_fn, equiv_fn, current_fn, node_budget, timeout_usec)
	var res: Dictionary = search.run_sync()
	var group: Dictionary = res.get("group", {})
	return {
		"indices": group.get("cards", []),
		"hidden": group.get("hidden", []),
		"score": float(res.get("score", -INF)),
		"nodes": int(res.get("nodes", 0)),
		"pruned": int(res.get("pruned", 0)),
		"timed_out": bool(res.get("timed_out", false)),
		"cancelled": bool(res.get("cancelled", false)),
		"exhausted": bool(res.get("exhausted", false)),
		"elapsed_usec": Time.get_ticks_usec() - started,
	}
