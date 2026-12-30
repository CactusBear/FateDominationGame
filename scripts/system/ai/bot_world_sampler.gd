extends RefCounted

## G01 相容情景抽样器（纯值输入输出，使用独立局部 RandomNumberGenerator，绝不触碰 RuleRandom）。
## 只接受观察者能确认的公开牌池、公开张数、可追踪已知牌和公开排除项；
## 不同对手共享同一 pool_id 时无放回抽取，绝不重复消耗稀缺牌。

const DEFAULT_SAMPLE_COUNT := 16
const SUPPORTED_COUNTS := [8, 16, 32]


## 由公开输入指纹与实验盐值确定性派生局部种子，隐藏字段变化不影响结果。
static func derive_seed(public_signature: Variant, salt: int = 0) -> int:
	var raw := JSON.stringify(public_signature) + "#" + str(salt)
	return raw.hash()


## 规范化可用牌池为 {pool_id -> Array[Dictionary]}，每张实体按张数展开，保证无放回且顺序稳定。
static func _expand_pools(public_pools: Dictionary) -> Dictionary:
	var expanded: Dictionary = {}
	var pool_keys: Array = public_pools.keys()
	pool_keys.sort()
	for raw_pid in pool_keys:
		var pool_id := str(raw_pid)
		var items: Array = public_pools.get(raw_pid, [])
		var sorted_items: Array = []
		for raw_item in items:
			if not (raw_item is Dictionary):
				continue
			var count := int(raw_item.get("count", 0))
			if count <= 0:
				continue
			var copy: Dictionary = raw_item.duplicate(true)
			copy.erase("count")
			sorted_items.append({"item": copy, "count": count, "key": str(copy.get("id", ""))})
		sorted_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return str(a.key) < str(b.key)
		)
		var deck: Array = []
		for entry in sorted_items:
			for _i in range(int(entry.count)):
				deck.append(entry.item.duplicate(true))
		expanded[pool_id] = deck
	return expanded


## 生成相容世界样本。
## input: {
##   pools: Dictionary (pool_id -> Array of {id, power_delta, mana_cost, count, ...}),
##   seats: Array of {id, pool_id, draw_count, known_cards, ...},
##   seed_key: int,
##   sample_count: int (默认 16)
## }
static func generate_worlds(input: Dictionary, cancel_box: Dictionary = {}) -> Dictionary:
	if not bool(input.get("ok", true)):
		return {"ok": false, "degraded": true, "reason": str(input.get("reason", "pool_unavailable")), "samples": []}
	var raw_pools = input.get("pools", {})
	var raw_seats = input.get("seats", [])
	if not (raw_pools is Dictionary) or not (raw_seats is Array):
		return {"ok": false, "degraded": true, "reason": "invalid_input", "samples": []}
	var sample_count := int(input.get("sample_count", DEFAULT_SAMPLE_COUNT))
	if sample_count <= 0:
		return {"ok": false, "degraded": true, "reason": "invalid_sample_count", "samples": []}

	# 按稳定座位 id 排序，保证调用顺序不影响抽样流。
	var seats: Array = []
	for raw_s in raw_seats:
		if raw_s is Dictionary:
			seats.append(raw_s.duplicate(true))
	seats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("id", -1)) < int(b.get("id", -1))
	)

	var base_pools := _expand_pools(raw_pools)
	# 先验证共享牌池总额是否够所有席位无放回抽取（含已知牌不占未知池）。
	var demand: Dictionary = {}
	for s in seats:
		var draw_n := maxi(0, int(s.get("draw_count", 0)))
		if draw_n == 0:
			continue
		var pool_id := str(s.get("pool_id", "shared"))
		demand[pool_id] = int(demand.get(pool_id, 0)) + draw_n
	for pool_id in demand:
		var avail := (base_pools.get(pool_id, []) as Array).size()
		if int(demand[pool_id]) > avail:
			return {
				"ok": false,
				"degraded": true,
				"reason": "insufficient_pool:" + str(pool_id),
				"needed": int(demand[pool_id]),
				"available": avail,
				"samples": [],
			}

	var rng := RandomNumberGenerator.new()
	rng.seed = int(input.get("seed_key", 0))
	var samples: Array = []

	for sid in range(sample_count):
		if not cancel_box.is_empty() and bool(cancel_box.get("cancelled", false)):
			return {"ok": false, "degraded": true, "reason": "cancelled", "samples": []}
		var working: Dictionary = {}
		for pool_id in base_pools:
			working[pool_id] = (base_pools[pool_id] as Array).duplicate(true)
		# 每个样本对每个共享池做一次 Fisher-Yates 洗牌，然后按座位顺序无放回弹出。
		for pool_id in working:
			var arr: Array = working[pool_id]
			for i in range(arr.size() - 1, 0, -1):
				var j := rng.randi_range(0, i)
				var tmp = arr[i]
				arr[i] = arr[j]
				arr[j] = tmp
		var cursors: Dictionary = {}
		var seat_worlds: Dictionary = {}
		for s in seats:
			var pid := int(s.get("id", -1))
			var pool_id := str(s.get("pool_id", "shared"))
			var draw_n := maxi(0, int(s.get("draw_count", 0)))
			var drawn: Array = []
			var known: Array = s.get("known_cards", [])
			for kc in known:
				if kc is Dictionary:
					drawn.append(kc.duplicate(true))
			if draw_n > 0:
				var arr: Array = working[pool_id]
				var cur := int(cursors.get(pool_id, 0))
				for _k in range(draw_n):
					drawn.append(arr[cur])
					cur += 1
				cursors[pool_id] = cur
			seat_worlds[pid] = drawn
		samples.append({
			"sample_id": sid,
			"drawn_by_seat": seat_worlds,
		})

	return {
		"ok": true,
		"degraded": false,
		"reason": "",
		"seed_key": int(input.get("seed_key", 0)),
		"sample_count": sample_count,
		"samples": samples,
	}


## 在主线程准备阶段从当前对局的公开可见信息构造受限牌池。
## 严格禁止读取对手未公开手牌/牌堆中的实际模板；仅用观察者可见的张数与公开弃牌/明置/己方牌构造。
static func build_public_input_from_match(bot_id: int, area_players: Array, seats_obs: Dictionary, sample_count: int = DEFAULT_SAMPLE_COUNT, salt: int = 0) -> Dictionary:
	var opp_entries: Array = []
	var unknown_total := 0
	var my_data: Dictionary = GameDataManager.find_player_data(bot_id)
	if my_data.is_empty():
		return {"ok": false, "reason": "missing_observer"}

	for raw_pid in area_players:
		var pid := int(raw_pid)
		if pid == bot_id:
			continue
		if not seats_obs.has(pid):
			return {"ok": false, "reason": "missing_opponent_observation"}
		var obs: Dictionary = seats_obs[pid]
		var acted := bool(obs.get("acted", false))
		var hand_n := maxi(0, int(obs.get("hand_count", 0)))
		var draw_n := 0 if acted else mini(hand_n, 2)
		unknown_total += draw_n
		opp_entries.append({
			"id": pid,
			"pool_id": "shared_attack",
			"draw_count": draw_n,
			"known_cards": [],
			"total_power": int(obs.get("total_power", 0)),
			"magic": float(obs.get("magic", 0.0)),
			"is_magic_immune": false,
			"already_released": false,
			"acted": acted,
			"response_order": "acted" if acted else "simultaneous",
		})
	if opp_entries.is_empty() or unknown_total == 0:
		return {"ok": false, "reason": "no_unacted_opponent_cards"}

	# 为每位未行动对手建立独立的公开基础攻击牌池（pool_id = "opp_<id>"），
	# 严格只读取 LoadAttack._attack_datas 中 category == "basic" 的公开模板与该对手场上已明置的牌。
	var templates: Array = LoadAttack._attack_datas
	if templates.is_empty():
		return {"ok": false, "reason": "pool_unavailable"}
	var base_counts: Dictionary = {}
	var base_meta: Dictionary = {}
	for tpl in templates:
		if not (tpl is Dictionary):
			continue
		if str(tpl.get("category", "")) != "basic":
			continue
		var cid := str(tpl.get("attack_name", ""))
		if cid.is_empty():
			continue
		var copy_count := maxi(1, int(tpl.get("count", 1)))
		base_counts[cid] = int(base_counts.get(cid, 0)) + copy_count
		if not base_meta.has(cid):
			var p_raw = tpl.get("power", {})
			var c_raw = tpl.get("cost", {})
			var p_val := int(p_raw.get("number", 0)) if p_raw is Dictionary else int(p_raw)
			var c_val := float(c_raw.get("number", 0.0)) if c_raw is Dictionary else float(c_raw)
			base_meta[cid] = {
				"id": cid,
				"power_delta": p_val,
				"mana_cost": c_val,
				"uses_command_spell": false,
				"reveals_true_name": false,
				"one_shot": false,
				"mutex_group": "",
			}
	if base_counts.is_empty():
		return {"ok": false, "reason": "pool_unavailable"}

	var pools_out: Dictionary = {}
	var sig_pools: Array = []
	for entry in opp_entries:
		var oid := int(entry.id)
		var pool_id := "opp_" + str(oid)
		entry["pool_id"] = pool_id
		var opp_counts := base_counts.duplicate()
		var od: Dictionary = GameDataManager.get_player_data_readonly(oid)
		# 仅扣除该对手自己公开明置已打出的牌（绝不读取其暗牌、手牌或牌堆）。
		for c in od.get("played_cards", []):
			if c is BaseAttack and not bool(c._is_concealed) and opp_counts.has(str(c._name)):
				opp_counts[str(c._name)] = maxi(0, int(opp_counts[str(c._name)]) - 1)
		var opp_pool: Array = []
		var total_left := 0
		var cids: Array = opp_counts.keys()
		cids.sort()
		for cid in cids:
			var left := int(opp_counts[cid])
			if left > 0:
				var item: Dictionary = (base_meta[cid] as Dictionary).duplicate(true)
				item["count"] = left
				opp_pool.append(item)
				total_left += left
		if total_left < int(entry.draw_count):
			return {"ok": false, "reason": "insufficient_pool:" + pool_id}
		pools_out[pool_id] = opp_pool
		sig_pools.append([pool_id, opp_pool.map(func(p): return [p.id, p.count])])

	# 种子严格只从观察者公开可见特征派生，绝不包含对手手牌/牌堆内容。
	var sig := {
		"round": GameProgress.current_round,
		"bot_id": bot_id,
		"opps": opp_entries.map(func(o): return [o.id, o.draw_count, o.total_power, o.magic, o.acted]),
		"pools": sig_pools,
	}
	return {
		"ok": true,
		"pools": pools_out,
		"seats": opp_entries,
		"seed_key": derive_seed(sig, salt),
		"sample_count": sample_count,
	}
