class_name MatchViewBuilder
extends RefCounted

const CardDescFormatter := preload("res://scripts/ui/text/card_desc_text.gd")
const LogFormatter := preload("res://scripts/ui/text/game_log_text.gd")
const CardsHelper := preload("res://scripts/match/view_builder_cards.gd")
const MapView = preload("res://scripts/match/map_view.gd")

## 传输视图只按白名单生成，绝不反射规则对象。-1 为公共观战。
const Ids = preload("res://scripts/match/net_ids.gd")
var ids = Ids.new()
var sequence: int = 0
var _held_origins: Dictionary = {}
var _notification_epoch: String = ""
var notification_error: String = ""

## 本地 builder 的生命周期是实例；跨本地新局须重建或显式设置新 epoch。
## 权威必须自行注入生命周期，不从 seq、规则协程或通知内容推测。
func _init() -> void:
	_notification_epoch = new_notification_epoch()

static func new_notification_epoch() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()

func set_notification_epoch(epoch: String) -> bool:
	if epoch.is_empty(): return false
	for character in epoch:
		if not character in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-": return false
	_notification_epoch = epoch
	return true

func build(observer: int = -1, after_serial: int = -1) -> Dictionary:
	var notifications: Array = notifications_for(observer, after_serial)
	if not notification_error.is_empty(): return {}
	sequence += 1
	var players: Array = []
	for pid in EffectManager.get_player_order_ids():
		var data: Dictionary = GameData.player_data_library.get(pid, {})
		var own: bool = observer >= 0 and (pid == observer or int(data.get("controller", -1)) == observer)
		var released: bool = true_name_ever_released(pid)
		var player := {"id": pid, "controller": int(data.get("controller", -1)), "player_name": str(data.get("player_name", "")), "own": own}
		for key in ["magic", "score", "lives", "power", "order", "command_spell_count"]:
			player[key] = number(data.get(key))
		player["magic_limit"] = number(GameData.player_magic_limit(pid))
		player["servant_released"] = released
		#当前是否处于真名解放（规则状态）；servant_released 是“曾公开、不再收回”。两者分开，UI 标签读前者。
		player["servant_release_active"] = ReleaseTrueName.is_released(pid)
		for key in ["is_out", "is_battle", "is_victory"]:
			player[key] = bool(data.get(key, false))
		var master = data.get("master")
		player["avatar"] = str(master.get("_header_img")) if master != null else ""
		var breakdown: Dictionary = GetPlayerTotalPower.breakdown(pid)
		# 只传显式数值分量，不传来源对象、效果名或预览的隐藏牌。
		player["power_breakdown"] = {}
		for key in ["power", "bonus", "board", "location_benefit", "preview", "total"]:
			player["power_breakdown"][key] = breakdown.get(key, 0)
		player["total_power"] = player["power_breakdown"]["total"]
		player["master"] = identity(master, "_master_card_img", own)
		var servant = data.get("servant")
		player["servant_present"] = servant != null
		player["servant"] = identity(servant, "_servant_card_img", own) if own or released else servant_placeholder(servant)
		player["servant_class"] = str(servant._servant_class) if servant != null and (own or released or GameDataManager.knows_servant_info(observer, pid)) else ""
		player["deck_count"] = data.get("deck", []).size()
		player["hand_count"] = data.get("hand_cards", []).size()
		player["hand_cards"] = cards(data.get("hand_cards", []), true, observer) if own else []
		player["command_spells"] = cards(data.get("out_of_game", {}).get("command_spell", []), true, observer) if own else []
		# 特殊令咒是公开的牌种类；普通令咒卡仍只给持有者。
		var public_special_spells: Array = []
		var resolved_spells = LoadCommandSpell.resolve_player_command_spells(master, data.get("servant")) if master != null else []
		for spell in resolved_spells:
			if spell != LoadCommandSpell.get_normal() and spell is BaseCard:
				var public_spell := card_view(spell, false)
				if public_spell.get("visible", false):
					public_special_spells.append(public_spell)
		player["special_command_spells"] = public_special_spells
		#弃牌堆只有本人能看：曾暴露的牌进去后对他人只给数量与声明背面
		player["discard"] = cards(data.get("discard", []), own, observer, true)
		player["buffs"] = buff_views(data.get("buffs", []), own)
		# 与现有游戏外浏览契约一致：仅攻击、技能、其他，不混入令咒。
		var removed: Array = []
		for key in ["attacks", "skills", "others"]:
			for card in data.get("out_of_game", {}).get(key, []):
				if card is BaseCard and not removed.has(card):
					removed.append(card)
		player["out_of_game_cards"] = cards(removed, own, observer)
		player["zone_hand_entries"] = zone_hand_entries(data, pid, own, observer)
		player["played_cards"] = cards(data.get("played_cards", []), own, observer)
		player["residue_cards"] = residue_cards(data.get("played_cards", []), own, observer)
		player["held_cards"] = held_cards(data, pid, observer) if own else []
		player["master_skills"] = cards(data.get("master_skills", []), own, observer)
		player["servant_skills"] = cards(data.get("servant_skills", []), own, observer) if own or released else []
		var loc = data.get("location")
		player["location"] = ids.id_for(loc) if loc != null else 0
		players.append(player)
	var areas: Array = []
	var labels := MapView.labels(MapData.areas)
	for area in MapData.areas:
		var locations: Array = []
		for loc in area._locations:
			locations.append({"id": ids.id_for(loc), "magic": number(loc._magic), "benefit": GetEffectiveLocationBenefit.current_benefit(loc), "capacity": loc._pl_num_limit, "players": loc._players.duplicate()})
		var region := {"id": ids.id_for(area), "area_key":area._area_id, "name": labels[area._area_name], "locations": locations, "events": cards(area._events, false)}
		if area._score_need_win:
			region["score"] = number(area._score)
		areas.append(region)
	var situation := card_view(MapData.active_situation, false)
	var uses := []
	var view := {"v": 1, "seq": sequence, "observer": observer, "round": GameProgress.current_round, "phase": str(GameProgress.get_current_phase().get("name", "")), "current_player": GameProgress.current_player_id, "game_over": GameProgress.is_game_over, "players": players, "areas": areas, "map_images": MapData.map_images.duplicate(), "situation": situation, "public_log": public_log(uses), "command_spell_uses": uses, "event_discard": cards(MapData.event_discard, false), "event_discard_by_source": event_discard_by_source(), "situation_discard": cards(MapData.situation_discard, false), "battle_result": public_battle_result(), "state": timeline_state(), "notifications": notifications, "battle_broadcast": broadcast_view()}
	if situation.get("visible", false) and not situation.get("concealed", true):
		view["situation_magic"] = number(MapData.active_situation._magic)
	return view

## 仅公共屏障状态与席位；不传消费者、controllers peer、规则对象或诊断。
static func broadcast_view() -> Dictionary:
	return {"pending": GameProgress.is_battle_broadcast_pending(),
		"batch_id": GameProgress.battle_broadcast_batch_id(),
		"confirmers": GameProgress.battle_broadcast_confirmers(),
		"confirmed": GameProgress.battle_broadcast_confirmed()}

## 仅权威读取显式残留声明；与 DiscardPlayedCards 同源，不改变牌区或规则。
func residue_cards(source: Array, own: bool, observer: int = -1) -> Array:
	var result: Array = []
	for card in source:
		if not card is BaseHandCard or card._is_closed or card._is_concealed:
			continue
		if not card._effects.any(func(effect): return effect._is_residue):
			continue
		var entry := card_view(card, own, observer)
		if entry.get("visible", false) and not entry.get("concealed", true):
			result.append(entry)
	return result

func timeline_state() -> Dictionary:
	var names: Array = []
	var labels := {}
	for phase in GameProgress.phases:
		var id := str(phase.get("name", ""))
		names.append(id)
		labels[id] = str(phase.get("label", id))
	return {"phases": names, "phase_labels":labels, "total_rounds": int(number(GameProgress.total_rounds)), "climax_rounds": GameProgress.climax_schedule.keys()}

## 对手抽屉复用单人 _zone_hand_entries 的权威来源映射；客户端只消费结果。
func zone_hand_entries(data: Dictionary, pid: int, own: bool, observer: int = -1) -> Array:
	var result: Array = []
	var seen: Array = []
	var master = data.get("master")
	var servant = data.get("servant")
	var sources: Array = []
	sources.append({"cards": data.get("servant_skills", []), "group": "servant", "label": "从者技能"})
	for card in data.get("side", {}).get("skills", []):
		var source = card.get_from() if card is BaseCard else null
		sources.append({"cards": [card], "group": "servant" if source == servant else "master" if source == master else "other", "label": "从者技能" if source == servant else "御主牌" if source == master else "附带物"})
	sources.append({"cards": data.get("master_skills", []), "group": "master", "label": "御主牌"})
	if master != null:
		var specials = master.get("_specials")
		if specials is Dictionary:
			sources.append({"cards": specials.get("SKILLS", []), "group": "master", "label": "御主牌"})
			sources.append({"cards": specials.get("ATTACKS", []), "group": "master", "label": "御主牌"})
		sources.append({"cards": master._other_things, "group": "other", "label": "附带物"})
		sources.append({"cards": master._upgrade_skill, "group": "upgrade", "label": "升华技"})
	var removed: Array = []
	for key in ["hand_cards", "deck", "discard", "played_cards"]:
		removed.append_array(data.get(key, []))
	removed.append_array(data.get("out_of_game", {}).get("attacks", []))
	removed.append_array(data.get("out_of_game", {}).get("skills", []))
	removed.append_array(data.get("out_of_game", {}).get("others", []))
	for source in sources:
		for card in source.cards:
			if not card is BaseCard or seen.has(card) or removed.has(card):
				continue
			var view := card_view(card, own, observer)
			if not view.get("visible", false):
				continue
			seen.append(card)
			result.append({"card": view, "group": source.group, "label": source.label})
	return result

## 公共弃牌按规则对象来源归类，保持原三按钮：新都、深山町、其他。
func event_discard_by_source() -> Dictionary:
	var result := {}
	for key in MapView.GROUPS: result[key] = []
	for card in MapData.event_discard:
		if not card is BaseEvent:
			continue
		var key := MapView.discard_group(card.get_from(), MapData.areas)
		result[key].append(card_view(card, false))
	return result

func public_battle_result() -> Dictionary:
	var result: Dictionary = {}
	var raw: Dictionary = GameProgress.last_battle_result if GameProgress else {}
	if raw.is_empty(): return result
	var labels := MapView.labels(MapData.areas)
	for area in MapData.areas:
		var detail: Dictionary = raw.get("details_by_area", {}).get(area._area_name, {})
		var entry := {"needs_win": bool(detail.get("needs_win", area._score_need_win)), "powers": {}, "score_gained": {}}
		for key in ["players", "effective_players", "winners"]:
			entry[key] = detail.get(key, []).duplicate()
		for key in ["highest_power", "event_score", "competition_score", "total_score"]:
			entry[key] = detail.get(key, 0)
		for pid in entry.players:
			entry.score_gained[str(pid)] = detail.get("score_gained", {}).get(pid, 0)
			if detail.get("powers", {}).has(pid):
				entry.powers[str(pid)] = {}
				for key in ["power", "bonus", "board", "location_benefit", "total"]:
					entry.powers[str(pid)][key] = detail.powers[pid].get(key, 0)
		result[labels[area._area_name]] = entry
	return result

## 持有展示来源由权威显式声明；不将升华技混入普通出牌卡位。
func held_cards(data: Dictionary, pid: int, observer: int = -1) -> Array:
	var result: Array = []
	var seen: Array = []
	var master = data.get("master")
	var upgrades: Array = master._upgrade_skill if master != null else []
	var played: Array = data.get("played_cards", [])
	var play_zone: Array = RegularPlay.play_zone_cards(data)
	var push := func(source: Array, group: String, label: String):
		for card in source:
			if not card is BaseHandCard or seen.has(card) or upgrades.has(card):
				continue
			if (data.get("deck", []).has(card) or data.get("discard", []).has(card)) and not play_zone.has(card):
				continue
			if played.has(card) and not card is BaseSkill:
				continue
			var view: Dictionary = card_view(card, true, observer)
			if not view.get("visible", false):
				continue
			seen.append(card)
			if not _held_origins.has(view.id):
				_held_origins[view.id] = {"group": group, "label": label, "order": _held_origins.size()}
			var origin: Dictionary = _held_origins[view.id]
			result.append({"card": view, "group": origin.group if played.has(card) else group, "label": origin.label if played.has(card) else label, "played": played.has(card), "unpublished": not MatchViewBuilder.card_face_visible(card, false)})
	push.call(data.get("servant_skills", []), "servant", "从者技能")
	push.call(data.get("master_skills", []), "master", "御主牌")
	for card in data.get("side", {}).get("skills", []):
		var source = card.get_from() if card is BaseCard else null
		push.call([card], "servant" if source != null and source == data.get("servant") else "master", "从者技能" if source != null and source == data.get("servant") else ("御主牌" if source != null and source == master else "技能牌"))
	if master != null:
		for key in ["SKILLS", "ATTACKS"]:
			push.call(master._specials.get(key, []), "master", "御主牌")
	push.call(data.get("hand_cards", []), "hand", "手牌")
	push.call(play_zone, "hand", "手牌")
	# 出牌会从来源数组移除技能，但原规则对象与来源身份仍有效。
	for card in played:
		if card is BaseSkill:
			var source = card.get_from()
			push.call([card], "servant" if source != null and source == data.get("servant") else "master", "从者技能" if source != null and source == data.get("servant") else ("御主牌" if source != null and source == master else "技能牌"))
	result.sort_custom(func(a, b): return _held_origins[a.card.id].order < _held_origins[b.card.id].order)
	return result

## 公开战报与令咒使用者序列共享同一过滤。
func public_log(uses: Array = []) -> Array:
	var result: Array = []
	var labels := MapView.labels(MapData.areas)
	var allowed := ["deploy", "move", "command_spell_used", "draw", "refill_hand", "reshuffle_discard", "magic_add", "magic_decrease", "score_add", "score_decrease", "eliminated", "true_name_release", "true_name_hidden", "game_end", "play", "regular_play", "battle", "effect"]
	for entry in GameLog.query({}, null, -1):
		if not entry is Dictionary or entry.get("type", "") not in allowed or entry.get("tags", []).has("secret_choice"):
			continue
		var public_entry := {"type": entry.type, "round": int(entry.get("round", 0)), "phase": public_phase(str(entry.get("phase", ""))), "actor": int(entry.get("actor", -1)), "place": labels.get(str(entry.get("place", "")), ""), "tags": [], "object": null, "data": {}}
		var facts = entry.get("data", {})
		if facts is Dictionary:
			if entry.type == "effect":
				if not facts.get("public_effect") is String or facts.public_effect.is_empty(): continue
				public_entry.data = {"public_effect": facts.public_effect, "source_name": facts.get("source_name", ""), "trigger_time_points": facts.get("trigger_time_points", [])}
			if entry.get("tags", []).has("magic_spend"):
				public_entry.tags.append("magic_spend")
			if facts.get("purpose") in ["regular_play", "effect_attack", "effect_skill", "move", "effect_cost"]:
				public_entry.data["purpose"] = facts.purpose
			for field in ["delta", "count"]:
				if typeof(facts.get(field)) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(facts[field])):
					public_entry.data[field] = facts[field]
			if entry.type == "game_end" and facts.get("winners") is Array:
				public_entry.data["winners"] = []
				for winner in facts.winners:
					if winner is int and GameData.player_data_library.has(winner): public_entry.data.winners.append(winner)
		if entry.type == "play":
			public_entry.data = {"concealed": bool(facts.get("concealed", false))}
		elif entry.type == "command_spell_used" and GameDataManager.is_independent(public_entry.actor):
			uses.append(public_entry.actor)
		var line: String = LogFormatter.line(public_entry)
		if not line.is_empty():
			result.append(line)
	return result

## 日志元数据仅接受当前规则声明的阶段、地图区域；不向 formatter 传诊断自由文本。
static func public_phase(value: String) -> String:
	for phase in GameProgress.phases:
		if str(phase.get("name", "")) == value:
			return value
	return ""

## BUFF 只展示获准公开的来源；未解放从者的状态不暴露名称或图片。
func buff_views(source: Array, own: bool) -> Array:
	var result: Array = []
	for buff in source:
		if not buff is BaseBuff or (not own and not publicly_identifiable(buff)):
			continue
		var detail: Dictionary = identity(buff, "_buff_img", own)
		if own:
			# 与单人 BUFF 完整说明一致；只有所属方允许读取关联效果与层数。
			detail["description"] = CardDescFormatter.token_desc(buff)
		var entry := {"card": detail, "active": bool(buff._is_active)}
		if buff is DefeatBuff:
			entry["defeat"] = true
		result.append(entry)
	return result

## E01 serial + 显式生命周期；构造失败拒绝整份 view，不消耗消息或补号。
func notifications_for(observer: int, after_serial: int = -1) -> Array:
	notification_error = ""
	if _notification_epoch.is_empty():
		notification_error = "通知生命周期未配置"
		return []
	var result: Array = []
	var seen: Dictionary = {}
	for lane in ["effect_results", "messages"]:
		var queue: Array = EffectManager.get(lane)
		for notice in queue:
			if not notice is Dictionary or not notice.get("player_id") is int or not notice.get("text") is String:
				notification_error = "通知记录字段无效"
				return []
			var recipient: int = notice.player_id
			if recipient != -1 and recipient != observer: continue
			if not notice.get("serial") is int or notice.serial < 0:
				notification_error = "通知记录缺少合法 serial"
				return []
			if notice.serial <= after_serial: continue
			var id: String = "%s:%d" % [_notification_epoch, notice.serial]
			if seen.has(id):
				notification_error = "通知身份重复"
				return []
			seen[id] = true
			result.append({"id":id, "recipient":recipient, "text":notice.text})
	return result

## 候选自身的权威牌面。仅自己实际拥有的牌可读私有面，别人的仍走公开过滤。
func choice_cards(source: Array, observer: int) -> Array:
	return CardsHelper.choice_cards(ids, source, observer)

func cards(source: Array, own: bool, observer: int = -1, private_faces: bool = false) -> Array:
	return CardsHelper.cards(ids, source, own, observer, private_faces)

func card_view(card, own: bool, observer: int = -1, private_faces: bool = false) -> Dictionary:
	return CardsHelper.card_view(ids, card, own, observer, private_faces)

func servant_placeholder(servant) -> Dictionary:
	return CardsHelper.servant_placeholder(servant)

func identity(object, image_field: String, own: bool = false) -> Dictionary:
	return CardsHelper.identity(ids, object, image_field, own)

static func card_face_visible(card, own: bool, identifiable: bool = true) -> bool:
	return CardsHelper.card_face_visible(card, own, identifiable)

static func true_name_ever_released(player_id:int) -> bool:
	return CardsHelper.true_name_ever_released(player_id)

func publicly_identifiable(card) -> bool:
	return CardsHelper.publicly_identifiable(card)

static func public_description(object) -> String:
	return CardsHelper.public_description(object)

static func number(value) -> float:
	return CardsHelper.number(value)
