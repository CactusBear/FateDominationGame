extends RefCounted

const First = preload("res://scripts/game_scene/tutorial/first_round.gd")
const Diagrams = preload("res://scripts/game_scene/tutorial/tutorial_diagrams.gd")
const Targets = preload("res://scripts/game_scene/tutorial/battle_target_resolver.gd")
const SPELL := ["行动阶段 · 令咒", "每枚普通令咒只能用一次。可补 4 魔力、从战场移走，或让合计威力 +2 并在获胜时额外得 2 战果。"]
const SKILL := ["技能区 · 门槛和费用", Diagrams.SKILL]
const ORDER := ["触发后，谁先结算？", "被动效果满足条件会自动处理。可选效果先决定是否发动、支付费用。同批通常按顺位询问，结算时优先级数值小的先处理，同级再看顺位。"]
const POWER := ["威力  /  先看单牌", "从基本威力开始算单牌修正，再计地利并合计，最后处理合计威力修正与指定值。例如两张牌威力 3 和 4，地利 1，无其他变化时合计 8。"]
const SCORE := ["战果  /  先找胜者", "有资格者比合计威力。单人通常只拿事件战果。多人争夺时，深山町通常另加 2，新都另加 3。并列胜者平分，分别向上取整。"]
const TIE := ["终局同分 · 看深山町", Diagrams.TIE]
const PROMPT := ["现在发动能力吗？", "先看费用和目标。「稍后」只收起提醒，想用就要在可用阶段内发动。"]
const CLIMAX := ["高潮  /  地点受限", "例如「身处地狱之门」禁止部署或进入新都和侦察，魔术工房仅限一人部署。点左侧局势牌查看本回合的实际限制。"]
const CUTOFF := ["淘汰 · 留意战果榜", Diagrams.CUTOFF]
const REFERENCE := [
	SPELL, SKILL, PROMPT,
	ORDER,
	["牌面  /  看动词", "效果让你「打出」仍可能触发打出时能力。「加入攻击」只加入攻击，不算打出。看到「残留」时，注意它会留在场上继续影响之后的回合。"],
	["宝具  /  先看限制", "留意真名解放，发动从者的被动或阶段能力也可能公开身份。属性禁止通常限制打出对应牌，宝具禁止还限制使用宝具。"],
	POWER, SCORE,
	["侦察  /  避开争夺", "侦察只有一席，通常要移动进入，不能直接部署。战斗结算时通常获得 2 战果。移动前比较魔力开销与争夺战场的收益。"],
	CUTOFF, CLIMAX, TIE
]

## 练习次序只决定阅读内容，实际胜负与淘汰均以视图标记为准。
const PRACTICE := {
	2: ["试试比较两个战场", "按住 Alt 查看公开事件。对照右上「战果榜」，想想这回合值得花多少魔力抢地利。"],
	3: SKILL, 4: SPELL, 5: ORDER, 6: POWER,
	7: ["准备迎接淘汰", "点右上「战果榜」，比较你和仍在场第 4 名的战果。下回合结束时通常会第一次淘汰。"],
}

static func my_area(view: Dictionary) -> Dictionary:
	var location = Targets.my_player(view).get("location", 0)
	for area in view.get("areas", []):
		for seat in area.get("locations", []):
			if seat.id == location: return area
	return {}

static func stakes(view: Dictionary) -> String:
	var turn := int(view.get("round", 0))
	if turn == view.get("state", {}).get("total_rounds", 11):
		return "最后一回合，通常由在场战果最高者夺杯。" + Diagrams.TIE
	# 标准教学局的提示，不据此判定实际出局者。
	if turn == 7: return "下回合末首次淘汰。先看战果榜，比较你和在场第 4 名的战果。"
	if turn in [8, 9, 10]:
		return "本回合末，战果低于在场第 %d 名通常会被淘汰，同分保留。" % {8: 4, 9: 3, 10: 2}[turn]
	return ""

static func phase_end(view: Dictionary, effects: Array) -> Array:
	var me := Targets.my_player(view)
	var area := my_area(view)
	var title := "点「结束阶段」交给下一位玩家"
	var tip := "先确认没有要发动的能力。"
	match view.get("phase"):
		"prepare":
			var name := str(view.get("situation", {}).get("name", ""))
			title = "查看左侧局势，读完点「结束阶段」" if name.is_empty() else "查看《%s》，读完点「结束阶段」" % name
			tip = "手牌通常补到 3 张。局势牌右上绿阵是全员回复量，正文会改变本回合规则。"
			if me.has_all(["magic", "magic_limit"]):
				tip += "\n你的魔力为 %s / %s，超出上限的部分不保留。" % [BaseNumber.display_text(me.magic), BaseNumber.display_text(me.magic_limit)]
			if not stakes(view).is_empty(): tip = stakes(view)
		"outpost":
			title = "已部署到%s，点「结束阶段」" % area.get("name", "所选地点")
			if area.has("score"):
				tip = "当前地利为 %s。只有直接部署才能取得席位地利，移动离开就会失去。" % BaseNumber.display_text(me.get("power_breakdown", {}).get("location_benefit", 0))
			elif area.get("name") == "魔术工房":
				tip = "工房在部署时补魔力。留在这里不参加战斗，想争战果可在行动阶段出牌前移动。"
		"action":
			tip = "普通攻击牌回合末通常进弃牌堆，技能牌明置回到技能区。"
			if me.get("command_spell_count", 0) > 0:
				title = "要用令咒吗？不用就点「结束阶段」"
				tip = SPELL[1]
		"battle":
			title = "检查战斗阶段能力，再点「结束阶段」"
			if area.has("score"):
				tip = "合计威力 %s，已含地利。同战场未败北者中，威力最高者胜。" % BaseNumber.display_text(me.get("total_power", 0))
			elif area.get("name") == "侦察": tip = "侦察不比威力，战斗结算时通常获得 2 战果。"
			elif area.get("name") == "魔术工房": tip = "工房不比威力，也不发战场奖励战果。可以在战报里查看其他战场。"
	for effect in effects:
		if not effect is Dictionary: continue
		var label := str(effect.get("label", "")).split("\n")[0]
		if label.is_empty() or label == "令咒": continue
		tip += "\n可查看「%s」的发动条件。" % label.left(24)
		break
	return [title, tip]

static func hint(view: Dictionary, actions: Dictionary, pending: Dictionary, group: Dictionary) -> Array:
	var me := {}
	for player in view.get("players", []):
		if player.id == view.get("observer", -1): me = player
	if view.get("game_over", false): return _ending(view, me)
	if not pending.is_empty(): return _choice(pending)
	if view.get("battle_broadcast", {}).get("pending", false): return _report(view)
	var turn: int = view.get("round", 0)
	var state: Dictionary = view.get("state", {})
	var final_round: bool = turn >= int(state.get("total_rounds", 11))
	if me.get("is_out", false):
		return ["已出局  /  观战", TIE[1] if final_round else "你目前有 %s 战果，已退出争夺。看战果榜追踪仍在场的玩家。战报出现时，按界面提示继续。" % me.score]
	var mine: bool = view.get("current_player", -1) == me.get("id", -2)
	var effects: Array = actions.get("effects", [])
	for effect in effects:
		if effect.get("required", false):
			return ["先完成指定行动", "本阶段要求发动「%s」。请查看对应的效果按钮并按提示选择。" % effect.label]
	var deploy: Array = actions.get("deploy_areas", [])
	if mine and not deploy.is_empty() and turn > 1:
		var where := First.destinations(view, deploy)
		var reminder := "先比较事件和地利。" if effects.is_empty() else "也可查看「%s」的发动条件。" % effects[0].label
		if turn in state.get("climax_rounds", []): reminder = "点左侧局势牌看本回合的地点与席位变化。"
		return ["前哨  /  自己选落点", "可部署到%s。%s" % [where, reminder]]
	if mine and (not deploy.is_empty() or not group.get("cards", []).is_empty()):
		return First.hint(view, actions, group)
	if mine and view.get("phase") == "action" and (not actions.get("cards", []).is_empty() or not group.get("preview", {}).get("candidates", []).is_empty()):
		if turn > 1:
			var moves := First.destinations(view, actions.get("move_areas", []), actions.get("move_costs", {}))
			var options := "出牌前可移动，费用为%s。" % moves if not moves.is_empty() else ""
			if not effects.is_empty(): options += "可发动「%s」，先核对费用。" % effects[0].label
			return ["行动  /  分配魔力", options + "选牌后核对预览，再点「出牌」。"]
		return First.hint(view, actions, group)
	if not effects.is_empty():
		var after := "不发动可点「结束阶段」。" if actions.get("can_end", false) else str(actions.get("end_block_reason", ""))
		return ["现在可以发动能力", "查看「%s」的效果按钮，先核对代价和目标。%s" % [effects[0].label, after]]
	if mine and (actions.get("can_end", false) or not actions.get("end_block_reason", "").is_empty()):
		return First.hint(view, actions, group)
	if final_round: return TIE
	if turn in state.get("climax_rounds", []) and view.get("phase") == "outpost": return CLIMAX
	if view.get("phase") == "battle": return SCORE
	if turn == 1 and view.get("phase") == "prepare": return First.LOOK
	if turn == 1 and view.get("phase") == "action": return POWER
	if PRACTICE.has(turn): return PRACTICE[turn]
	if turn > 1: return CUTOFF
	return First.hint(view, actions, group)

static func _choice(p: Dictionary) -> Array:
	var title := str(p.get("label", ""))
	if title.is_empty(): title = "处理效果"
	var text := ""
	match p.get("kind"):
		"location_choice": text = "在候选战区中选地点。展开卷轴后点空白处，这次是在为效果选目标。"
		"player_choice", "card_choice":
			var unit := "名玩家" if p.kind == "player_choice" else "张牌"
			var amount := str(p.min) if p.min == p.max else ("至少 %d" % p.min if p.max < 0 else "%d 至 %d" % [p.min, p.max])
			text = "按面板要求选 %s %s，核对后确认。" % [amount, unit]
			if not p.get("required", []).is_empty(): text += "保留必选牌。"
		"active_choice":
			var cost := str(p.get("cost_text", ""))
			text = (cost + "。" if not cost.is_empty() else "先读触发条件。")
			text += "按面板选可用项和次数。" if not p.get("options", []).is_empty() else "确认发动后处理费用和效果。"
	text += "可以放弃这次机会。" if p.get("allow_cancel", false) else "本次必须完成选择。"
	return [title, text]

static func _report(view: Dictionary) -> Array:
	var pid: int = view.observer
	var results: Dictionary = view.get("battle_result", {})
	for area in results:
		var r: Dictionary = results[area]
		if not r.players.has(pid): continue
		var earned = r.score_gained.get(str(pid), 0)
		var title := "%s · 战果变化 %s" % [area, BaseNumber.display_text(earned)]
		var body := "这里不比威力。" if area != "侦察" else "侦察在战斗结算时发放战果，无需比较威力。"
		if r.needs_win:
			var power = r.powers.get(str(pid), {}).get("total")
			if not r.get("effective_players", []).has(pid): body = "你未参与争胜。【败北】时即使威力最高也不能赢。"
			elif not r.winners.has(pid): body = "你未赢下战场。你的威力 %s，最高 %s。" % [power, r.highest_power]
			elif r.players.size() == 1: body = "无人交战，你仍算获胜，但没有战场奖励战果。"
			elif r.winners.size() > 1: body = "你和其他胜者平分战果，各自向上取整。"
			elif power != null and power == r.highest_power: body = "你的合计威力 %s，本战场最高。" % power
			else: body = "你赢下了这场战斗。"
			body += "\n战场共 %s 战果（事件 %s，奖励 %s）。" % [r.total_score, r.event_score, r.competition_score]
		return [title, body + "点「继续」。"]
	return ["读战报", "滚动查看各战区的威力与战果。按提示点「继续」，之后也可以从右上「日志」查看。"]

static func _ending(view: Dictionary, me: Dictionary) -> Array:
	var names := PackedStringArray()
	for player in view.players:
		if player.get("is_victory", false): names.append(player.get("master", {}).get("name", player.get("player_name", "胜者")))
	var title := "你赢了" if me.get("is_victory", false) else "本局结束"
	var result := "无人夺杯。通常并列且无法决胜时会圣杯溢出。" if names.is_empty() else "胜者为%s。通常比较仍在场者的累计战果，特殊效果可改写结果。" % "、".join(names)
	return [title + "  ·  %s 战果" % String.num(me.get("score", 0)), result + "查看战果榜复盘，点「返回主菜单」离开。"]
