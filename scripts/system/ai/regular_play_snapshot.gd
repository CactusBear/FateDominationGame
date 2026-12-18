extends RefCounted

const Search = preload("res://scripts/system/ai/group_search.gd")
const Evaluator = preload("res://scripts/system/ai/bot_tactical_evaluator.gd")
const PowerModifiers = preload("res://scripts/system/power_modifiers.gd")
const CARD_DEPENDENT_POWER_OPS := [
	"get_player_played_cards",
	"get_shared_attack_attribute",
	"card_power_contribution",
	"get_attack_printed_power",
	"log_exists",
]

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

const SAFE_KEYWORDS := ["true_name_release", "once_per_game"]

static func _keywords_snapshot_safe(card) -> bool:
	for kw in card._keywords:
		if not SAFE_KEYWORDS.has(str(kw)):
			return false
	return true

static func _expr_uses_card_dependent_op(value) -> bool:
	if value is Array:
		for item in value:
			if _expr_uses_card_dependent_op(item):
				return true
	elif value is Dictionary:
		if value.has("func_name") and CARD_DEPENDENT_POWER_OPS.has(str(value.get("func_name", ""))):
			return true
		for k in value:
			if _expr_uses_card_dependent_op(value[k]):
				return true
	return false

static func _board_power_sig() -> Array:
	var sig: Array = []
	var board: Array = [MapData.active_situation] if MapData.active_situation != null else []
	for area in MapData.areas:
		board.append_array(area._events)
	for card in board:
		if card != null:
			sig.append([card.get_instance_id(), bool(card._is_concealed)])
	return sig

## 将不依赖出牌组合的场面战力查询快照成纯值修正列表；遇到依赖出牌/目标引用的复杂查询则返回 ok=false 退回分片搜索。
static func _try_capture_board_mods(bot_id: int, data: Dictionary, counts: CardCountsPower) -> Dictionary:
	var board: Array = [MapData.active_situation] if MapData.active_situation != null else []
	for area in MapData.areas:
		board.append_array(area._events)
	var has_any := false
	var q := BoardPowerQuery.new()
	q.player_id = bot_id
	q.played_cards_view = []
	q.concealed_overrides = {}
	for source in board:
		if source == null or source._is_concealed:
			continue
		for eff in source._effects:
			if eff._power_query.is_empty():
				continue
			has_any = true
			if _expr_uses_card_dependent_op(eff._power_query):
				return {"ok": false}
			q.effect = eff
			q.variables.clear()
			q.evaluate(eff._power_query)
	if not has_any:
		return {"ok": true, "mods": [], "existing": [], "base_subtotal": 0, "benefit": 0}
	var pure_mods: Array = []
	for item in PowerModifiers.ordered(bot_id, q.modifiers):
		var step: int = int(item.get("step", 0))
		if step == 3:
			continue
		if step == 1 or item.get("target") != null or item.get("exclude") != null:
			return {"ok": false}
		var attrs: Array = []
		for a in item.get("attrs", []):
			attrs.append(str(a))
		var allowed: Array = []
		for n in item.get("allowed", []):
			allowed.append(int(n))
		var m := {
			"step": step,
			"attrs": attrs,
			"category": str(item.get("category", "")),
			"minimum": int(item.get("minimum", -1)),
			"allowed": allowed,
		}
		if item.get("set") != null:
			m["set"] = int(item["set"])
		if item.has("factor"):
			m["factor"] = int(item["factor"])
		if item.has("add"):
			m["add"] = int(item["add"])
		pure_mods.append(m)
	var existing: Array = []
	for card in data.get("played_cards", []):
		if card is BaseHandCard and counts.counts_when_played(card, card._is_concealed, bot_id):
			var attrs: Array = []
			for a in card._attributes:
				attrs.append(str(a))
			var cat = card.get("_category")
			existing.append({"power": int(card._power.number), "attrs": attrs, "category": str(cat) if cat != null else ""})
	var base_subtotal: int = int(data.power.number) + int(data.total_power_bonus.number)
	var benefit: int = GetEffectiveLocationBenefit.new().exec(bot_id)
	return {"ok": true, "mods": pure_mods, "existing": existing, "base_subtotal": base_subtotal, "benefit": benefit}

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
		_board_power_sig(),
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
	var bm: Dictionary = _try_capture_board_mods(bot_id, data, counts)
	if not bool(bm.get("ok", false)):
		return {}
	var has_mods: bool = not bm.mods.is_empty()
	var contract: Dictionary = RegularPlay.Queries.group_contract(bot_id, payment)
	var card_info: Array = []
	for i in range(candidates.size()):
		var card = candidates[i]
		if not card is BaseHandCard:
			return {}
		if card._need_extra_play or not card._play_requirements.is_empty() or not _keywords_snapshot_safe(card) or not card._faces.is_empty() or not card._attached_cards.is_empty():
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
		var card_attrs: Array = []
		for a in card._attributes:
			card_attrs.append(str(a))
		var card_cat = card.get("_category")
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
			"attrs": card_attrs,
			"category": str(card_cat) if card_cat != null else "",
			"equiv_key": null if has_mods else card_equiv_key(card, in_play),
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
		"board_mods": bm.mods,
		"existing_played": bm.existing,
		"base_subtotal": int(bm.base_subtotal),
		"benefit": int(bm.benefit),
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
	var board_mods: Array = snapshot.get("board_mods", [])
	var existing_played: Array = snapshot.get("existing_played", [])
	var base_subtotal: int = int(snapshot.get("base_subtotal", 0))
	var benefit: int = int(snapshot.get("benefit", 0))
	var has_mods: bool = not board_mods.is_empty()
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
			var total_mod: int = _resolve_plain_total(base_subtotal + preview_power, benefit, active_cards, board_mods)
			return Evaluator.evaluate_group_plain(eval_ctx, float(total_mod), indices, flags, card_info)
		var total: float = float(baseline)
		for k in range(indices.size()):
			var info: Dictionary = card_info[int(indices[k])]
			if bool(info.counts_hidden if bool(flags[k]) else info.counts_faceup):
				total += float(info.power)
		return Evaluator.evaluate_group_plain(eval_ctx, total, indices, flags, card_info)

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

static func _resolve_plain_total(subtotal: int, benefit: int, cards: Array, mods: Array) -> int:
	var values: Array = []
	var basics: Array = []
	for c in cards:
		var p: int = int(c.power)
		values.append(p)
		basics.append(p)
	var change: int = 0
	for item in mods:
		var step: int = int(item.step)
		if step <= 2:
			var cat: String = str(item.category)
			var minimum: int = int(item.minimum)
			var allowed: Array = item.allowed
			var attrs: Array = item.attrs
			for ci in range(cards.size()):
				var card: Dictionary = cards[ci]
				var base_p: int = int(basics[ci])
				if cat != "" and str(card.category) != cat:
					continue
				if minimum >= 0 and base_p < minimum:
					continue
				if not allowed.is_empty() and not allowed.has(base_p):
					continue
				if not attrs.is_empty():
					var matched := false
					for a in attrs:
						if card.attrs.has(a):
							matched = true
							break
					if not matched:
						continue
				var old_v: int = int(values[ci])
				var next_v: int = int(item["set"]) if item.has("set") else old_v
				next_v = next_v * int(item.get("factor", 1)) + int(item.get("add", 0))
				values[ci] = next_v
				change += next_v - old_v
		else:
			var cur_total: int = subtotal + benefit + change
			var next_total: int = int(item["set"]) if item.has("set") else cur_total
			next_total = next_total * int(item.get("factor", 1)) + int(item.get("add", 0))
			change += next_total - cur_total
	return subtotal + benefit + change
