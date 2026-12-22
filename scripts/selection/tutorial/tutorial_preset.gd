extends RefCounted

## 新手教程固定开局配置（仅在 tutorial=true 时生效，不影响普通单机或联机）。
## 提供稳定的种子、掷骰点数与先手顺位、七人御主与从者对应，确保每位新玩家都能经历清晰可控的首回合教学局。

const MATCH_SEED := 202609
const PLAYER_MASTER := "emiya_shirou"
const PLAYER_SERVANT := "artoria_pendragon"

## 6 名电脑按座位顺序的固定搭档（对应经典第五次圣杯战争七组）。
const BOT_PAIRINGS := [
	{"master": "tohsaka_rin", "servant": "emiya"},
	{"master": "illyasviel_von_einzbern", "servant": "heracles"},
	{"master": "matou_sakura", "servant": "medusa"},
	{"master": "matou_shinji", "servant": "cu_chulainn"},
	{"master": "kotomine_kirei", "servant": "medea"},
	{"master": "kuzuki_souichirou", "servant": "sasaki_kojirou"},
]

## 教程掷骰目标点数：玩家拿到最高点（9 点）成为第 1 顺位先手，电脑依次 8..3 点。
static func dice_target_values(player_ids: Array, local_id: int) -> Dictionary:
	var targets: Dictionary = {local_id: 9}
	var score := 8
	for pid_var in player_ids:
		var pid := int(pid_var)
		if pid == local_id:
			continue
		targets[pid] = score
		score = maxi(1, score - 1)
	return targets

## 按固定顺位给 AI 指定教学御主；若因自定义数据缺失则自动回退到可用首位，不写死报错。
static func pick_bot_master(session, bot_id: int, local_id: int):
	var bot_index := _bot_slot_index(session.player_ids, bot_id, local_id)
	var available: Array = session.available_masters(bot_id)
	if available.is_empty():
		return null
	if bot_index >= 0 and bot_index < BOT_PAIRINGS.size():
		var wanted := str(BOT_PAIRINGS[bot_index].get("master", ""))
		for m in available:
			if m != null and str(m._name) == wanted:
				return m
	return available[0]

## 在教程全部御主选定完成后，为全员指定固定的教学从者，确保玩家契约阿尔托莉雅、六名电脑对应经典七职阶。
## 若任意指定从者在当前数据集中缺失或重复，则保留原抽取结果以兼容玩家自制扩展包。
static func apply_fixed_servants(session, local_id: int, available_servants: Array) -> bool:
	if session == null or not session.is_complete():
		return false
	var by_name: Dictionary = {}
	for s in available_servants:
		if s != null and not by_name.has(str(s._name)):
			by_name[str(s._name)] = s
	var planned: Dictionary = {}
	var used: Dictionary = {}
	var local_s = by_name.get(PLAYER_SERVANT)
	if local_s == null:
		return false
	planned[local_id] = local_s
	used[str(local_s._name)] = true
	for pid_var in session.player_ids:
		var pid := int(pid_var)
		if pid == local_id:
			continue
		var bot_index := _bot_slot_index(session.player_ids, pid, local_id)
		var wanted := str(BOT_PAIRINGS[bot_index].get("servant", "")) if bot_index >= 0 and bot_index < BOT_PAIRINGS.size() else ""
		var chosen = by_name.get(wanted)
		if chosen == null or used.has(str(chosen._name)):
			return false
		planned[pid] = chosen
		used[str(chosen._name)] = true
	for pid in planned:
		if session.assignments.has(pid):
			session.assignments[pid]["servant"] = planned[pid]
	return true

static func _bot_slot_index(player_ids: Array, bot_id: int, local_id: int) -> int:
	var idx := 0
	for pid_var in player_ids:
		var pid := int(pid_var)
		if pid == local_id:
			continue
		if pid == bot_id:
			return idx
		idx += 1
	return -1
