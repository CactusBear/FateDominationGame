extends RefCounted

const Search = preload("res://scripts/system/ai/group_search.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
const Plain = preload("res://scripts/system/ai/regular_play_plain_rules.gd")
const CardViews = preload("res://scripts/match/view_builder_cards.gd")

static func visible_candidates(bot_id: int) -> Array:
	return RegularPlay.candidates(bot_id).filter(func(card): return CardViews.visible_face(card, true))

## 公开复用：检查场面是否存在动态战力查询钩子（rule_bot 与快照共用）。
static func has_dynamic_board_power() -> bool:
	var board: Array = [MapData.active_situation] if MapData.active_situation != null else []
	for area in MapData.areas:
		board.append_array(area._events)
	for card in board:
		if card == null or card._is_concealed:
			continue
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
		Plain.board_power_sig(),
	]

## 将纯值场面修正与安全追加牌/词条的常规出牌局面快照成纯值字典，
## 供 WorkerThreadPool 在后台线程中零全局依赖执行 GroupSearch。
static func try_build(bot_id: int, payment: Dictionary, candidates: Array, data: Dictionary, eval_ctx: Dictionary, baseline: int, prebuilt_contract: Dictionary = {}) -> Dictionary:
	if not data.get("power_modifiers", []).is_empty():
		return {}
	var snapshot := try_build_play_options(bot_id, payment, candidates, data, prebuilt_contract)
	if snapshot.is_empty():
		return {}
	var counts := CardCountsPower.new()
	var bm: Dictionary = Plain.try_capture_board_mods(bot_id, data, counts)
	if not bool(bm.get("ok", false)):
		return {}
	for i in range(candidates.size()):
		var card = candidates[i]
		var info: Dictionary = snapshot.cards[i]
		info["counts_faceup"] = bool(counts.counts_when_played(card, false, bot_id))
		info["counts_hidden"] = bool(counts.counts_when_played(card, true, bot_id))
		if not bm.mods.is_empty():
			info["equiv_key"] = null
	snapshot.merge({
		"baseline": baseline,
		"board_mods": bm.mods,
		"existing_played": bm.existing,
		"base_subtotal": int(bm.base_subtotal),
		"benefit": int(bm.benefit),
		"eval_ctx": eval_ctx.duplicate(true),
	})
	return snapshot

## 动态威力需要在主线程逐组查询，但不影响同一轮搜索的费用、明暗置与追加牌条件。
static func try_build_play_options(bot_id: int, payment: Dictionary, candidates: Array, data: Dictionary, prebuilt_contract: Dictionary = {}) -> Dictionary:
	if data.is_empty() or bool(data.get("is_out", false)) or RegularPlay.completed(bot_id):
		return {}
	if GameProgress.current_player_id != bot_id or not GameProgress.is_phase_for(bot_id, "action"):
		return {}
	if PlayerBuffsHaveEffect.new().exec(CannotPlayCardsEffect.EFFECT_NAME, bot_id):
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
	var contract: Dictionary = prebuilt_contract if not prebuilt_contract.is_empty() else RegularPlay.Queries.group_contract(bot_id, payment)
	var has_extra := false
	var card_info: Array = []
	for i in range(candidates.size()):
		var card = candidates[i]
		if not card is BaseHandCard:
			return {}
		if not Plain.play_reqs_snapshot_safe(card) or not Plain.keywords_snapshot_safe(card) or not card._faces.is_empty() or not card._attached_cards.is_empty():
			return {}
		var info := Evaluator.capture_candidate(card, data)
		var in_play: bool = info.in_play_zone
		var card_cost: float = info.cost
		if not is_finite(card_cost) or card_cost < 0.0:
			return {}
		var extra_reqs: Array = Plain.capture_extra_reqs(card)
		var need_extra: bool = bool(card._need_extra_play)
		var can_be_extra: bool = need_extra or not extra_reqs.is_empty()
		if can_be_extra:
			has_extra = true
		var opt_ignore: bool = Plain.has_opt_ignore(extra_reqs)
		var allow_hidden: bool = in_play and card is BaseAttack and not need_extra
		var faceup_strict: bool = RegularPlay.faceup_allowed(card, bot_id, start_magic, false, payment, false)
		var faceup_opt: bool = opt_ignore and RegularPlay.faceup_allowed(card, bot_id, start_magic, false, payment, true)
		var faceup_any: bool = faceup_strict or faceup_opt
		if faceup_any and not immune:
			if not PayMagic.can_pay(BaseNumber.new(card_cost), bot_id, effective_magic, false, payment.get("source"), payment.get("data"), payment.get("magic")):
				return {}
			if cur_magic < card_cost:
				return {}
		var card_attrs: Array = []
		for a in card._attributes:
			card_attrs.append(str(a))
		var card_cat = card.get("_category")
		info.merge({
			"index": i,
			"power": int(card._power.number),
			"is_base_slot": card is BaseAttack or card is BaseSkill,
			"allow_faceup": faceup_any,
			"allow_faceup_strict": faceup_strict,
			"allow_faceup_opt": faceup_opt,
			"allow_hidden": allow_hidden,
			"need_extra": need_extra,
			"extra_reqs": extra_reqs,
			"can_ever_be_extra": can_be_extra,
			"attrs": card_attrs,
			"category": str(card_cat) if card_cat != null else "",
			"equiv_key": null if can_be_extra else card_equiv_key(card, in_play),
		})
		card_info.append(info)
	return {
		"cards": card_info,
		"magic": cur_magic,
		"is_magic_immune": immune,
		"played_count": RegularPlay.played_count(bot_id),
		"has_faceup": RegularPlay.Rules.has_faceup(bot_id),
		"min": int(contract.get("min", RegularPlay.minimum(bot_id))),
		"limit": int(contract.get("limit", RegularPlay.limit(bot_id))),
		"require_faceup": bool(contract.get("require_faceup", false)),
		"has_extra": has_extra,
	}

## 两种搜索共享同一套纯值出牌查询，输入牌均用快照下标表示。
static func play_queries(snapshot: Dictionary) -> Dictionary:
	var card_info: Array = snapshot.get("cards", [])
	var n: int = card_info.size()
	var magic: float = float(snapshot.get("magic", 0.0))
	var immune: bool = bool(snapshot.get("is_magic_immune", false))
	var played_count: int = int(snapshot.get("played_count", 0))
	var has_faceup: bool = bool(snapshot.get("has_faceup", false))
	var eff_min: int = int(snapshot.get("min", 0))
	var max_limit: int = int(snapshot.get("limit", 0))
	var require_faceup: bool = bool(snapshot.get("require_faceup", false))
	var has_extra: bool = bool(snapshot.get("has_extra", false))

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
		var extra_count := 0
		if has_extra:
			var extra_info: Dictionary = Plain.batch_extra_info(indices, flags, card_info, played_count, eff_min)
			var extra_pos: Array = extra_info.get("extra", [])
			var ignore_pos: Array = extra_info.get("ignore_skill_limit", [])
			extra_count = extra_pos.size()
			for k in range(indices.size()):
				var info: Dictionary = card_info[int(indices[k])]
				var hidden: bool = bool(flags[k])
				if bool(info.need_extra) and (hidden or not extra_pos.has(k)):
					return false
				if not hidden:
					var ok_mode: bool = bool(info.allow_faceup_strict) or (ignore_pos.has(k) and bool(info.allow_faceup_opt))
					if not ok_mode:
						return false
		var total_base: int = played_count + indices.size() - extra_count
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
		var cur_base: int = Plain.guaranteed_base_count(indices, flags, card_info, played_count) if has_extra else (played_count + indices.size())
		if cur_base > max_limit or (not has_extra and cur_base >= max_limit) or left.is_empty():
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
				if has_extra and Plain.guaranteed_base_count(ni, nf, card_info, played_count) > max_limit:
					continue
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
	return {"modes": modes_fn, "legal": legal_fn}

## 纯线程安全：只读取传入的纯值 snapshot，不触碰任何全局单例或场景树。
static func run_search(snapshot: Dictionary, node_budget: int, timeout_usec: int, cancel_box: Dictionary = {}) -> Dictionary:
	var started: int = Time.get_ticks_usec()
	var card_info: Array = snapshot.get("cards", [])
	var n: int = card_info.size()
	var items: Array = range(n)
	var queries := play_queries(snapshot)
	var baseline: int = int(snapshot.get("baseline", 0))
	var board_mods: Array = snapshot.get("board_mods", [])
	var existing_played: Array = snapshot.get("existing_played", [])
	var base_subtotal: int = int(snapshot.get("base_subtotal", 0))
	var benefit: int = int(snapshot.get("benefit", 0))
	var has_mods: bool = not board_mods.is_empty()
	var eval_ctx: Dictionary = snapshot.get("eval_ctx", {})
	var excluded: Dictionary = snapshot.get("excluded_groups", {})

	var SamplingSelector := preload("res://scripts/system/ai/bot_sampling_selector.gd")
	var power_fn := func(indices: Array, flags: Array) -> float:
		if has_mods:
			var active_cards: Array = []
			var preview_power: int = 0
			for ec in existing_played:
				active_cards.append(ec)
			for k in range(indices.size()):
				var info: Dictionary = card_info[int(indices[k])]
				if bool(info.counts_hidden if bool(flags[k]) else info.counts_faceup):
					preview_power += int(info.power)
					active_cards.append(info)
			return float(Plain.resolve_plain_total(base_subtotal + preview_power, benefit, active_cards, board_mods))
		var total: float = float(baseline)
		for k in range(indices.size()):
			var info: Dictionary = card_info[int(indices[k])]
			if bool(info.counts_hidden if bool(flags[k]) else info.counts_faceup):
				total += float(info.power)
		return total
	var score_fn := func(indices: Array, flags: Array) -> float:
		return Evaluator.evaluate_group_plain(eval_ctx, float(power_fn.call(indices, flags)), indices, flags, card_info)

	var upper_fn := func(indices: Array, flags: Array, start: int) -> float:
		if has_mods:
			return INF
		var value: float = float(baseline)
		for k in range(indices.size()):
			var info: Dictionary = card_info[int(indices[k])]
			if bool(info.counts_hidden if bool(flags[k]) else info.counts_faceup):
				value += float(info.power)
		for j in range(start, n):
			value += float(maxi(0, int(card_info[j].power)))
		return Evaluator.evaluate_upper_bound_plain(eval_ctx, value, indices, flags, card_info)

	var equiv_fn := func(item) -> Variant:
		return card_info[int(item)].equiv_key if excluded.is_empty() else null
	var selectable_fn := func(indices: Array, flags: Array) -> bool:
		return (excluded.is_empty() or not excluded.has(str([indices, flags]))) and queries.legal.call(indices, flags)

	var current_fn := Callable()
	if not cancel_box.is_empty():
		current_fn = func() -> bool:
			return not bool(cancel_box.get("cancelled", false))

	var frontier_fn := SamplingSelector.make_frontier_hook(eval_ctx, card_info, node_budget, power_fn)
	var search := Search.new(items, queries.modes, selectable_fn, score_fn, upper_fn, equiv_fn, current_fn, node_budget, timeout_usec)
	if frontier_fn.is_valid():
		search.frontier_hook = frontier_fn
	var res: Dictionary = search.run_sync()
	var group: Dictionary = res.get("group", {})
	var final_score: float = float(res.get("score", -INF))
	var refined := {"sampling_triggered": false, "sampling_changed": false, "sampling_reason": "disabled", "sample_count": 0, "seed_key": 0}
	if not bool(res.get("cancelled", false)) and frontier_fn.is_valid():
		refined = SamplingSelector.refine_search_result(res.get("frontier", []), group, final_score, eval_ctx, node_budget, cancel_box)
		group = refined.get("group", group)
		final_score = float(refined.get("score", final_score))
	return {
		"indices": group.get("cards", []),
		"hidden": group.get("hidden", []),
		"score": final_score,
		"nodes": int(res.get("nodes", 0)),
		"pruned": int(res.get("pruned", 0)),
		"timed_out": bool(res.get("timed_out", false)),
		"cancelled": bool(res.get("cancelled", false)),
		"exhausted": bool(res.get("exhausted", false)),
		"elapsed_usec": Time.get_ticks_usec() - started,
		"sampling_triggered": bool(refined.get("sampling_triggered", false)),
		"sampling_changed": bool(refined.get("sampling_changed", false)),
		"sampling_reason": str(refined.get("sampling_reason", "")),
		"sample_count": int(refined.get("sample_count", 0)),
		"seed_key": int(refined.get("seed_key", 0)),
	}
