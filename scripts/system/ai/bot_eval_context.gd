extends RefCounted

## AI 战术评估的公开局面观察与上下文构建（从 bot_tactical_evaluator.gd 拆分）：
## 只读采集席位、区域、交战与高潮日程，生成评估上下文与轻量输入签名，不改写任何规则状态。

const ScoreEstimator = preload("res://scripts/system/ai/bot_score_estimator.gd")
const PowerScenarios = preload("res://scripts/system/ai/bot_power_scenarios.gd")
const BattleScoring = preload("res://scripts/system/global/battle_scoring.gd")
const Gate = preload("res://scripts/system/ai/bot_action_gate.gd")
const RankingPreview = preload("res://scripts/system/ai/bot_ranking_preview.gd")
const WorldSampler = preload("res://scripts/system/ai/bot_world_sampler.gd")


static func build_context(bot_id: int, pl_data: Dictionary, round_id: int, baseline_power: int) -> Dictionary:
	var battlefield: bool = RegularPlay.battlefield(pl_data)
	var engaged: bool = battlefield and IsEngaged.new().exec(bot_id)
	var already_released: bool = ReleaseTrueName.is_released(bot_id)
	var is_climax := Gate.high_stakes_round(round_id)
	var low_life: bool = Gate.is_elimination_threatened(bot_id, pl_data, round_id, is_climax)

	var opp_count: int = 0
	var max_opp_power: int = 0
	var unacted_opps: int = 0
	var unknown_opp_power := false
	var seats := _observe_seats(bot_id, baseline_power)
	var loc = pl_data.get("location")
	var area: BaseMapArea = loc.get_from() as BaseMapArea if loc != null and loc.get_from() is BaseMapArea else null
	var area_players: Array = []
	var rep_map: Dictionary = {}
	var excluded_ids: Array = []
	var event_score: int = 0
	var event_score_unknown := false
	var area_score: int = 0
	var override_mode: String = ""
	var override_winners: Array = []
	var battle_scoring_rules: Dictionary = GameProgress.battle_scoring.duplicate(true) if BattleScoring.valid(GameProgress.battle_scoring) else BattleScoring.STANDARD.duplicate(true)
	if engaged and area != null:
		var self_rep: int = GameDataManager.represented_id(bot_id)
		for other in GameDataManager.get_board_player_ids():
			var other_id: int = int(other)
			if other_id == bot_id or GameDataManager.represented_id(other_id) == self_rep:
				continue
			var od: Dictionary = GameDataManager.get_player_data_readonly(other_id)
			if bool(od.get("is_out", false)):
				continue
			var oloc = od.get("location")
			if oloc != null and oloc.get_from() == area:
				opp_count += 1
				if not seats.has(other_id):
					unknown_opp_power = true
					continue
				var opwr: int = seats[other_id].total_power
				if opwr > max_opp_power:
					max_opp_power = opwr
				if not seats[other_id].acted:
					unacted_opps += 1

	if area != null:
		area_score = int(area._score.number) if area._score is BaseNumber else 0
		for ev in area._events:
			if ev is BaseEvent:
				if ev._is_concealed:
					event_score_unknown = true
				elif ev._score is BaseNumber:
					event_score += int(ev._score.number)
		var ov: Dictionary = area._battle_override
		override_mode = str(ov.get("mode", ""))
		for raw_w in ov.get("winners", []):
			override_winners.append(int(raw_w))
		for bp in GameDataManager.get_board_player_ids():
			var bpid: int = int(bp)
			var bd: Dictionary = GameDataManager.get_player_data_readonly(bpid)
			if bd.is_empty() or bool(bd.get("is_out", false)):
				continue
			var bloc = bd.get("location")
			if bloc != null and bloc.get_from() == area:
				area_players.append(bpid)
				rep_map[bpid] = GameDataManager.represented_id(bpid)
				if PlayerBuffsHaveEffect.new().exec(ExcludedFromBattleWinEffect.EFFECT_NAME, bpid):
					excluded_ids.append(bpid)

	var participants: Array = []
	var score_core_ready := area != null and not unknown_opp_power and not event_score_unknown and (override_mode in ["", "replace", "add", "losers_only"])
	if score_core_ready:
		for pid in area_players:
			if not seats.has(pid):
				score_core_ready = false
				break
			var s: Dictionary = seats[pid]
			participants.append({
				"id": int(pid),
				"total_power": int(s.get("total_power", 0)),
				"acted": bool(s.get("acted", false)),
				"magic": float(s.get("magic", 0.0)),
				"is_magic_immune": false,
				"already_released": false,
				"has_unknown_cards": int(s.get("hand_count", 0)) > 0,
				"public_gains": PowerScenarios.command_spell_public_gains(
					GameDataManager.get_player_data_readonly(int(pid)),
					int(s.get("command_spell_count", 0)),
					bool(s.get("acted", false))),
			})
	var area_spec: Dictionary = {}
	var scenario_baseline_powers: Dictionary = {}
	var scenario_pressure_powers: Dictionary = {}
	if score_core_ready:
		var sc_pack: Dictionary = PowerScenarios.build_scenarios(participants)
		scenario_baseline_powers = sc_pack.get("baseline", {}).get("powers", {})
		scenario_pressure_powers = sc_pack.get("pressure", {}).get("powers", {})
		area_spec = {
			"area_id": str(area._area_id),
			"needs_win": bool(area._score_need_win),
			"area_score": area_score,
			"event_score": event_score,
			"event_score_unknown": event_score_unknown,
			"players": area_players,
			"excluded_ids": excluded_ids,
			"rep_map": rep_map,
			"override_mode": override_mode,
			"override_winners": override_winners,
			"has_post_battle_unknown": false,
		}
		var probe_outcome: Dictionary = ScoreEstimator.estimate_area_outcome(area_spec, scenario_baseline_powers, battle_scoring_rules, bot_id)
		if not bool(probe_outcome.get("ok", false)) or int(probe_outcome.get("total_score", 0)) < 0:
			score_core_ready = false

	var target_win_power: int = max_opp_power + (4 if unacted_opps > 0 else 1)
	var urgency: float = 1.0
	if is_climax:
		urgency += 0.35
	if low_life:
		urgency += 0.25

	var reveal_penalty: float = 0.0
	if not already_released:
		if not engaged:
			reveal_penalty = 18.0
		elif is_climax:
			reveal_penalty = 0.0
		elif round_id <= 1:
			reveal_penalty = 10.5
		elif round_id == 2:
			reveal_penalty = 4.8
		elif round_id == 3:
			reveal_penalty = 1.2
		else:
			reveal_penalty = 0.0
		if low_life:
			reveal_penalty *= 0.45

	var total_r: int = maxi(1, int(Gate._num(GameProgress.total_rounds, 1.0)))
	var round_mode: String = RankingPreview.mode_for_round(round_id, total_r, GameProgress.climax_keep_counts)
	var keep_count: int = int(Gate._num(GameProgress.climax_keep_counts.get(round_id, -1), -1.0))
	var base_scores := {}
	for sid in seats:
		if not bool(seats[sid].get("is_out", false)):
			base_scores[int(sid)] = float(seats[sid].get("score", 0.0))

	return {
		"bot_id": bot_id,
		"round_id": round_id,
		"baseline": baseline_power,
		"battlefield": battlefield,
		"engaged": engaged,
		"opp_count": opp_count,
		"unknown_opp_power": unknown_opp_power,
		"seats": seats,
		"target_win_power": target_win_power,
		"urgency": urgency,
		"is_climax": is_climax,
		"low_life": low_life,
		"already_released": already_released,
		"reveal_penalty": reveal_penalty,
		"is_magic_immune": bool(pl_data.get("is_magic_immune", false)),
		"use_score_core": score_core_ready,
		"area_spec": area_spec,
		"battle_scoring": battle_scoring_rules,
		"baseline_powers": scenario_baseline_powers,
		"pressure_powers": scenario_pressure_powers,
		"remaining_opportunities": 0 if round_mode == "final" else 1,
		"round_mode": round_mode,
		"keep_count": keep_count,
		"base_scores": base_scores,
		"sampling_input": WorldSampler.build_public_input_from_match(bot_id, area_players, seats) if (score_core_ready and area != null and unacted_opps > 0) else {"ok": false, "reason": "no_unacted_opps"},
	}


## 轻量评估输入签名：仅采集影响 build_context 输出的公开局面事实，
## 不构建情景表、不调用 ScoreEstimator 或 WorldSampler，供后台/切片轮询低开销校验过期。
static func eval_input_signature(bot_id: int, pl_data: Dictionary, round_id: int, baseline_power: int) -> Array:
	var battlefield: bool = RegularPlay.battlefield(pl_data)
	var engaged: bool = battlefield and IsEngaged.new().exec(bot_id)
	var already_released: bool = ReleaseTrueName.is_released(bot_id)
	var is_climax := Gate.high_stakes_round(round_id)
	var low_life: bool = Gate.is_elimination_threatened(bot_id, pl_data, round_id, is_climax)
	var seats := _observe_seats(bot_id, baseline_power)
	var loc = pl_data.get("location")
	var area: BaseMapArea = loc.get_from() as BaseMapArea if loc != null and loc.get_from() is BaseMapArea else null
	var area_sig: Array = []
	if area != null:
		var ev_sigs: Array = []
		for ev in area._events:
			if ev is BaseEvent:
				ev_sigs.append([ev._is_concealed, int(ev._score.number) if (not ev._is_concealed and ev._score is BaseNumber) else 0])
		area_sig = [
			str(area._area_id),
			bool(area._score_need_win),
			int(area._score.number) if area._score is BaseNumber else 0,
			ev_sigs,
			area._battle_override,
		]
	var seat_sigs: Array = []
	var sids: Array = seats.keys()
	sids.sort()
	for sid in sids:
		var s: Dictionary = seats[sid]
		seat_sigs.append([
			int(sid), s.area, s.acted, s.is_out, s.total_power,
			s.magic, s.magic_limit, s.score, s.lives, s.order,
			s.command_spell_count, s.hand_count, s.deck_count,
			PlayerBuffsHaveEffect.new().exec(ExcludedFromBattleWinEffect.EFFECT_NAME, int(sid)) if area != null else false,
		])
	var public_played_sigs: Array = []
	for sid in sids:
		var od: Dictionary = GameDataManager.get_player_data_readonly(int(sid))
		var shown: Array = []
		for c in od.get("played_cards", []):
			if c is BaseAttack and not bool(c._is_concealed):
				shown.append(str(c._name))
		public_played_sigs.append(shown)
	return [
		bot_id, round_id, baseline_power, battlefield, engaged, already_released,
		is_climax, low_life, bool(pl_data.get("is_magic_immune", false)),
		area_sig, seat_sigs, public_played_sigs,
		GameProgress.battle_scoring, GameProgress.total_rounds.number if GameProgress.total_rounds is BaseNumber else 0,
		GameProgress.climax_keep_counts,
	]


static func _observe_seats(bot_id: int, baseline: int) -> Dictionary:
	# 大厅座位视图仅给独立席位公开总威力。受控棋子可能出现在地图上，但不补读其隐藏威力。
	var ids := EffectManager.get_player_order_ids()
	if not ids.has(bot_id):
		ids.append(bot_id)
	var seats := {}
	for id in ids:
		var data := GameDataManager.get_player_data_readonly(id)
		if data.is_empty():
			continue
		var location = data.get("location")
		var area = location.get_from() if location != null else null
		seats[id] = {
			"area": str(area._area_id) if area is BaseMapArea else "",
			"acted": RegularPlay.completed(id),
			"is_out": bool(data.get("is_out", false)),
			"total_power": baseline if id == bot_id else int(GetPlayerTotalPower.breakdown(id).get("total", 0)),
			"magic": Gate._num(data.get("magic")),
			"magic_limit": Gate._num(GameData.player_magic_limit(id)),
			"score": Gate._num(data.get("score")),
			"lives": Gate._num(data.get("lives")),
			"order": Gate._num(data.get("order")),
			"command_spell_count": Gate._num(data.get("command_spell_count")),
			"hand_count": data.get("hand_cards", []).size(),
			"deck_count": data.get("deck", []).size(),
		}
	return seats
