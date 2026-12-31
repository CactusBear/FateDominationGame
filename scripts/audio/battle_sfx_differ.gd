class_name BattleSfxDiffer
extends RefCounted

## 纯函数对局快照差分引擎（零节点依赖、零场景耦合）：
## 输入前后两帧 network_session.read_match() 脱敏白名单快照，输出按听觉层次排好序的逻辑音效 ID 数组。
## 单机、联机、存档恢复、对局回放 100% 共用同一套纯规则状态差分，不污染 MatchViewMirror 白名单。

const DEBUFF_TOKENS := ["败北", "腐蚀", "伪臣", "局外人", "封印", "诅咒"]
const COUNTER_TOKENS := [
	"反制", "无效", "无视【", "免于淘汰", "取消使用", "万符必应破戒", "代替淘汰", "代替败北",
]
const WARN_TOAST_TOKENS := [
	"不能", "无法", "不足", "上限", "至少", "请先", "尚未", "未满足",
	"无效", "失败", "中断", "未发送", "重新选择", "缺少", "已满", "不可",
]


static func is_warning_toast(text: String) -> bool:
	var t := text.strip_edges()
	if t.is_empty() or t.begins_with("对局结束") or t.contains("【"):
		return false
	for tok in WARN_TOAST_TOKENS:
		if t.contains(tok):
			return true
	return false


static func diff_views(
	prev: Dictionary,
	curr: Dictionary,
	seen_notice_ids: Dictionary,
	include_immediate_battle_verdict: bool = false,
	own_has_phase_interaction: bool = false,
	suppressed_ids: Array = []
) -> Array[String]:
	var out: Array[String] = []
	var obs := int(curr.get("observer", -1))
	var prev_over := bool(prev.get("game_over", false))
	var curr_over := bool(curr.get("game_over", false))

	# 终局优先独享舞台：RES-04（胜利） / RES-05（战败或圣杯溢出）
	if curr_over and not prev_over:
		var any_win := false
		var own_win := false
		for p in curr.get("players", []):
			if bool(p.get("is_victory", false)):
				any_win = true
				if bool(p.get("own", false)) or int(p.get("id", -2)) == obs:
					own_win = true
		if obs >= 0:
			out.append(SfxIds.END_VICTORY if own_win else SfxIds.END_DEFEAT)
		else:
			out.append(SfxIds.END_VICTORY if any_win else SfxIds.END_DEFEAT)
		return out

	var new_logs := _extract_new_logs(prev.get("public_log", []), curr.get("public_log", []))
	var new_notices: Array[String] = []
	for n in curr.get("notifications", []):
		if n is Dictionary:
			var nid := str(n.get("id", ""))
			if not nid.is_empty() and not seen_notice_ids.has(nid):
				new_notices.append(str(n.get("text", "")))

	var prev_players := _index_players(prev.get("players", []))
	var curr_players := _index_players(curr.get("players", []))

	# 1. 计算阶段 / 高潮回合切换 & 轮到本机行动（在尾段按因果顺序置于前序动作音之后发出）
	var prev_round := int(prev.get("round", 0))
	var curr_round := int(curr.get("round", 0))
	var prev_phase := str(prev.get("phase", ""))
	var curr_phase := str(curr.get("phase", ""))
	var phase_sfx := ""
	if not curr_over and not curr_phase.is_empty() and (curr_round != prev_round or curr_phase != prev_phase):
		var climax_rounds: Array = curr.get("state", {}).get("climax_rounds", [])
		if curr_round != prev_round and climax_rounds.has(curr_round):
			phase_sfx = SfxIds.CLIMAX_START
		elif curr_phase == "battle":
			phase_sfx = SfxIds.PHASE_BATTLE
		else:
			phase_sfx = SfxIds.PHASE_CHANGE

	var should_emit_your_turn := false
	var prev_actor := int(prev.get("current_player", -1))
	var curr_actor := int(curr.get("current_player", -1))
	if not curr_over and obs >= 0 and curr_actor >= 0:
		var actor_changed := (curr_actor != prev_actor or curr_phase != prev_phase or curr_round != prev_round)
		if actor_changed:
			var cp: Dictionary = curr_players.get(curr_actor, {})
			var is_own := bool(cp.get("own", false)) or curr_actor == obs
			var is_out := bool(cp.get("is_out", false))
			if is_own and not is_out:
				# outpost / action 是常规必操作阶段；prepare / battle 仅在本机确有可操作技能或待决请求时才提醒，避免自动空过轮询与 TRN-04 叠撞
				if curr_phase in ["outpost", "action"] or own_has_phase_interaction:
					should_emit_your_turn = true

	# 2. 玩家逐席差分
	var did_deploy := false
	var did_move := false
	var did_shuffle := _logs_have_any(new_logs, ["将弃牌洗入牌库"])
	var did_draw := _logs_have_any(new_logs, [" 抽牌", " 补充手牌"])
	var did_play_open := false
	var did_play_hidden := false
	var did_flip := false
	var did_skill := false
	var did_counter := false
	var did_true_name := _logs_have_any(new_logs, ["解放真名"])
	var did_cmd_spell := _logs_have_any(new_logs, ["使用令咒"])
	var did_buff_score := false
	var did_debuff := false
	var did_eliminated := _logs_have_any(new_logs, ["被淘汰"])
	var did_damage := false

	for pid in curr_players.keys():
		var cp: Dictionary = curr_players[pid]
		var pp: Dictionary = prev_players.get(pid, {})
		if pp.is_empty():
			continue

		var p_loc := int(pp.get("location", 0))
		var c_loc := int(cp.get("location", 0))
		if p_loc == 0 and c_loc > 0:
			did_deploy = true
		elif p_loc > 0 and c_loc > 0 and c_loc != p_loc:
			did_move = true

		var p_deck := int(pp.get("deck_count", 0))
		var c_deck := int(cp.get("deck_count", 0))
		var p_disc := (pp.get("discard", []) as Array).size()
		var c_disc := (cp.get("discard", []) as Array).size()
		if c_deck > p_deck and c_disc < p_disc:
			did_shuffle = true

		if int(cp.get("hand_count", 0)) > int(pp.get("hand_count", 0)):
			did_draw = true

		if (bool(cp.get("servant_release_active", false)) and not bool(pp.get("servant_release_active", false))) \
				or (bool(cp.get("servant_released", false)) and not bool(pp.get("servant_released", false))):
			did_true_name = true

		if float(cp.get("command_spell_count", 0)) < float(pp.get("command_spell_count", 0)):
			did_cmd_spell = true

		if float(cp.get("score", 0)) > float(pp.get("score", 0)):
			did_buff_score = true

		if bool(cp.get("is_out", false)) and not bool(pp.get("is_out", false)):
			did_eliminated = true
		elif float(cp.get("lives", 0)) < float(pp.get("lives", 0)):
			did_damage = true

		var prev_played := _index_cards(pp.get("played_cards", []))
		for card in cp.get("played_cards", []):
			if not card is Dictionary:
				continue
			var cid := int(card.get("id", -1))
			if cid <= 0:
				continue
			var c_hidden := bool(card.get("concealed", false)) or not bool(card.get("visible", false))
			if not prev_played.has(cid):
				if c_hidden:
					did_play_hidden = true
				else:
					did_play_open = true
					if str(card.get("kind", "")) == "skill":
						did_skill = true
			else:
				var old_c: Dictionary = prev_played[cid]
				var p_hidden := bool(old_c.get("concealed", false)) or not bool(old_c.get("visible", false))
				if p_hidden and not c_hidden:
					did_flip = true
				elif not p_hidden and not c_hidden and str(card.get("name", "")) != str(old_c.get("name", "")):
					did_flip = true

		var prev_buff_names := _buff_name_set(pp.get("buffs", []))
		for b in cp.get("buffs", []):
			if not b is Dictionary:
				continue
			var bcard: Dictionary = b.get("card", {})
			var bname := str(bcard.get("name", ""))
			var bid := str(bcard.get("id", bname))
			if not prev_buff_names.has(bid):
				if _has_any_token(bname, DEBUFF_TOKENS):
					did_debuff = true
				elif not bname.is_empty():
					did_buff_score = true

	if _area_or_situation_flipped(prev, curr):
		did_flip = true

	for line in new_logs:
		if line.contains("移动至【"):
			did_move = true
		elif line.contains("部署至【"):
			did_deploy = true
		elif line.contains("打出") and line.contains("· 暗置"):
			did_play_hidden = true
		elif line.contains("打出") and not line.contains("完成常规出牌") and not line.contains("支付魔力"):
			did_play_open = true
		if line.contains("支付魔力") and (line.contains("打出技能") or line.contains("发动能力")):
			did_skill = true

	for text in new_notices:
		if _has_any_token(text, COUNTER_TOKENS):
			did_counter = true
		if text.contains("令其【败北】") or text.contains("受到【败北】") or text.contains("关闭") or text.contains("封印"):
			did_debuff = true
		if not did_counter and not did_cmd_spell and not did_true_name:
			if text.contains("【") and text.contains("】"):
				did_skill = true

	if include_immediate_battle_verdict and not curr.get("battle_result", {}).is_empty() and prev.get("battle_result", {}) != curr.get("battle_result", {}):
		var verdict := resolve_battle_verdict(curr)
		if not verdict.is_empty():
			out.append(verdict)

	if did_shuffle:
		out.append(SfxIds.CARD_SHUFFLE)
	if did_draw:
		out.append(SfxIds.CARD_DRAW)
	if did_deploy:
		out.append(SfxIds.PIECE_DEPLOY)
	if did_move:
		out.append(SfxIds.PIECE_MOVE)
	if did_play_open:
		out.append(SfxIds.CARD_PLAY_SLAM)
	if did_play_hidden:
		out.append(SfxIds.CARD_SET_HIDDEN)
	if did_flip:
		out.append(SfxIds.CARD_FLIP)
	if did_cmd_spell:
		out.append(SfxIds.COMMAND_SPELL)
	if did_true_name:
		out.append(SfxIds.TRUE_NAME_REVEAL)
	if did_counter:
		out.append(SfxIds.EFFECT_COUNTER)
	elif did_skill:
		out.append(SfxIds.SKILL_ACTIVATE)
	if did_debuff:
		out.append(SfxIds.DEBUFF_SEAL)
	if did_buff_score:
		out.append(SfxIds.BUFF_SCORE)
	if did_eliminated:
		out.append(SfxIds.PLAYER_ELIMINATED)
	elif did_damage:
		out.append(SfxIds.BATTLE_LOSE_DMG)
	if not phase_sfx.is_empty():
		out.append(phase_sfx)
	if should_emit_your_turn:
		out.append(SfxIds.YOUR_TURN)
	if not suppressed_ids.is_empty():
		var filtered: Array[String] = []
		for sfx_id in out:
			if not suppressed_ids.has(sfx_id):
				filtered.append(sfx_id)
		return filtered
	return out


static func resolve_battle_verdict(view: Dictionary) -> String:
	var details: Dictionary = view.get("battle_result", {})
	if details.is_empty():
		return ""
	var obs := int(view.get("observer", -1))
	var any_winner := false
	var any_fought := false
	var own_won := false
	var own_fought := false
	# 战报按参战棋子列出胜者，分身取得的胜利也归属于控制者。
	var own_ids := [obs]
	for player in view.get("players", []):
		if player.get("own", false) and player.id != obs:
			own_ids.append(player.id)
	for area_name in details.keys():
		var d: Dictionary = details[area_name]
		var players: Array = d.get("players", [])
		var winners: Array = d.get("winners", [])
		if not players.is_empty():
			any_fought = true
		if not winners.is_empty():
			any_winner = true
		if obs < 0: continue
		for pid in own_ids:
			if not players.has(pid): continue
			own_fought = true
			var gained := float(d.get("score_gained", {}).get(str(pid), 0))
			if winners.has(pid) or gained > 0.0:
				own_won = true
	if obs >= 0:
		if own_won:
			return SfxIds.BATTLE_WIN
		if own_fought:
			return SfxIds.BATTLE_LOSE_DMG
		if any_winner:
			return SfxIds.BUFF_SCORE
	else:
		if any_winner:
			return SfxIds.BATTLE_WIN
		if any_fought:
			return SfxIds.BATTLE_LOSE_DMG
	return ""


static func _index_players(players: Array) -> Dictionary:
	var map: Dictionary = {}
	for p in players:
		if p is Dictionary and p.has("id"):
			map[int(p.get("id", -1))] = p
	return map


static func _index_cards(cards: Array) -> Dictionary:
	var map: Dictionary = {}
	for c in cards:
		if c is Dictionary and int(c.get("id", -1)) > 0:
			map[int(c.get("id", -1))] = c
	return map


static func _buff_name_set(buffs: Array) -> Dictionary:
	var out: Dictionary = {}
	for b in buffs:
		if b is Dictionary:
			var c: Dictionary = b.get("card", {})
			var key := str(c.get("id", c.get("name", "")))
			if not key.is_empty():
				out[key] = true
	return out


static func _area_or_situation_flipped(prev: Dictionary, curr: Dictionary) -> bool:
	var prev_ev: Dictionary = {}
	for a in prev.get("areas", []):
		if a is Dictionary:
			for ev in a.get("events", []):
				if ev is Dictionary and int(ev.get("id", -1)) > 0:
					prev_ev[int(ev.id)] = ev
	for a in curr.get("areas", []):
		if a is Dictionary:
			for ev in a.get("events", []):
				if ev is Dictionary and int(ev.get("id", -1)) > 0 and prev_ev.has(int(ev.id)):
					var old_ev: Dictionary = prev_ev[int(ev.id)]
					var old_hid := bool(old_ev.get("concealed", false)) or not bool(old_ev.get("visible", false))
					var new_hid := bool(ev.get("concealed", false)) or not bool(ev.get("visible", false))
					if (old_hid and not new_hid) or (not old_hid and not new_hid and str(old_ev.get("name", "")) != str(ev.get("name", ""))):
						return true
	var ps: Dictionary = prev.get("situation", {})
	var cs: Dictionary = curr.get("situation", {})
	if int(ps.get("id", -1)) > 0 and int(ps.get("id", -1)) == int(cs.get("id", -2)):
		if str(ps.get("name", "")) != str(cs.get("name", "")) and not str(cs.get("name", "")).is_empty():
			return true
	return false


static func _extract_new_logs(prev_logs: Array, curr_logs: Array) -> Array[String]:
	var out: Array[String] = []
	if curr_logs.size() <= prev_logs.size():
		return out
	for i in range(prev_logs.size(), curr_logs.size()):
		out.append(str(curr_logs[i]))
	return out


static func _logs_have_any(logs: Array[String], tokens: Array) -> bool:
	for line in logs:
		for tok in tokens:
			if line.contains(str(tok)):
				return true
	return false


static func _has_any_token(text: String, tokens: Array) -> bool:
	for tok in tokens:
		if text.contains(str(tok)):
			return true
	return false
