extends RefCounted

# 手牌/技能牌（BaseHandCard）的牌区与暗置/关闭态只读门禁。
# 规则基准：
# 1. 手牌区、技能区（含已觉醒升华技）与场上未关闭区为有效区；牌库、弃牌堆、游戏外为非有效区。
# 2. 暗置在场且未关闭的牌仍可触发规则书定义的【被动：】/【被动/XX阶段：】（not _need_activate）
#    或显式声明 _allow_while_concealed 的能力；需要明置激活的非被动能力在暗置时拦截。
# 3. 明确的离场/关闭/牌区迁移时点（CARD_CLOSED、CARD_TO_DISCARD、CARD_REMOVED 等）与
#    独立规则/延迟/选择效果（如 ScheduleEffectOnTimePoint、AskPlayerOption）保持放行。

const CLOSED_TRIGGER_POINTS := [
	TimePoints.CARD_CLOSED,
	TimePoints.BEFORE_CARD_CLOSE,
]

const DISCARD_TRIGGER_POINTS := [
	TimePoints.CARD_TO_DISCARD,
	TimePoints.CARD_CLOSED,
	TimePoints.BEFORE_CARD_CLOSE,
]

const REMOVED_TRIGGER_POINTS := [
	TimePoints.CARD_REMOVED,
	TimePoints.BEFORE_CARD_REMOVE,
	TimePoints.CARD_CLOSED,
]

const DECK_TRIGGER_POINTS := [
	TimePoints.CARD_TO_DECK,
	TimePoints.CARD_LEAVE_DECK,
]

const UNPLACED_TRIGGER_POINTS := [
	TimePoints.CARD_CLOSED,
	TimePoints.BEFORE_CARD_CLOSE,
	TimePoints.CARD_TO_DISCARD,
	TimePoints.CARD_TO_DECK,
	TimePoints.CARD_REMOVED,
	TimePoints.BEFORE_CARD_REMOVE,
	TimePoints.CARD_LEAVE_DECK,
	TimePoints.SKILL_AWAKENED,
]


# 识别独立规则/延迟/子选择载体：不归属卡牌自身 _effects 的一次性或限时临时效果，
# 例如 ScheduleEffectOnTimePoint（scheduled_effect）与 AskPlayerOption（空时点子选择）。
# ActivateEffect 克隆的他方卡牌效果带有原效果名与时点，仍遵守原卡的牌区与状态门禁。
static func is_detached_rule_effect(effect:BaseEffect, owner) -> bool:
	if effect == null:
		return false
	if owner == null or not (owner is BaseHandCard):
		return true
	var card:BaseHandCard = owner as BaseHandCard
	if card._effects.has(effect):
		return false
	if effect._name == "scheduled_effect":
		# 有到期时点的重复监听也独立于原牌，直到时点派发器将其注销。
		return effect._remove_after_trigger or not effect._expire_time_points.is_empty()
	return effect._remove_after_trigger and effect._time_points.is_empty()


# 只读定位 BaseHandCard 的当前牌区，绝不调用创建式 get_player_data。
# 优先检查显式牌区容器（played / active_hold / inactive），最后才回退已觉醒的 master._upgrade_skill，
# 避免已进入弃牌堆或游戏外的升华技凭借旧引用绕过非有效区门禁。
static func locate_hand_card_zone(card:BaseHandCard, preferred_player_id:int = -1) -> Dictionary:
	if card == null:
		return {"player_id": -1, "zone": "", "category": "unplaced"}
	if preferred_player_id >= 0:
		var preferred_data:Dictionary = GameDataManager.find_player_data(preferred_player_id)
		if not preferred_data.is_empty():
			var found:Dictionary = _locate_in_player(card, preferred_player_id, preferred_data)
			if str(found.get("category", "unplaced")) != "unplaced":
				return found
	for raw_id in GameData.player_data_library.keys():
		var pid:int = int(raw_id)
		if pid == preferred_player_id:
			continue
		var pl:Dictionary = GameDataManager.find_player_data(pid)
		if pl.is_empty():
			continue
		var found:Dictionary = _locate_in_player(card, pid, pl)
		if str(found.get("category", "unplaced")) != "unplaced":
			return found
	return {"player_id": -1, "zone": "", "category": "unplaced"}


static func _locate_in_player(card:BaseHandCard, player_id:int, pl:Dictionary) -> Dictionary:
	if _array_has(pl.get("played_cards"), card):
		return {"player_id": player_id, "zone": "played_cards", "category": "played"}
	for zone_key in ["hand_cards", "servant_skills", "master_skills"]:
		if _array_has(pl.get(zone_key), card):
			return {"player_id": player_id, "zone": zone_key, "category": "active_hold"}
	var side = pl.get("side")
	if side is Dictionary:
		if _array_has(side.get("skills"), card):
			return {"player_id": player_id, "zone": "side/skills", "category": "active_hold"}
		if _array_has(side.get("hand_cards"), card):
			return {"player_id": player_id, "zone": "side/hand_cards", "category": "active_hold"}
	for zone_key in ["deck", "discard"]:
		if _array_has(pl.get(zone_key), card):
			return {"player_id": player_id, "zone": zone_key, "category": "inactive"}
	if side is Dictionary:
		for sub_key in ["deck", "discard"]:
			if _array_has(side.get(sub_key), card):
				return {"player_id": player_id, "zone": "side/" + sub_key, "category": "inactive"}
	var oog = pl.get("out_of_game")
	if oog is Dictionary:
		for key in oog.keys():
			if _array_has(oog.get(key), card):
				return {"player_id": player_id, "zone": "out_of_game/" + str(key), "category": "inactive"}
	var extra = pl.get("extra_zones")
	if extra is Dictionary:
		var play_zones:Array = pl.get("regular_play_zones", []) if pl.get("regular_play_zones") is Array else []
		for key in extra.keys():
			if _array_has(extra.get(key), card):
				var slash_path:String = "extra_zones/" + str(key)
				var dot_path:String = "extra_zones." + str(key)
				var category:String = "active_hold" if (play_zones.has(slash_path) or play_zones.has(dot_path)) else "inactive"
				return {"player_id": player_id, "zone": slash_path, "category": category}
	if card is BaseSkill:
		var master = pl.get("master")
		if master is BaseMaster and master._upgrade_skill.has(card):
			return {"player_id": player_id, "zone": "upgrade_skill", "category": "upgrade_skill"}
	return {"player_id": -1, "zone": "", "category": "unplaced"}


static func _array_has(value, item) -> bool:
	return value is Array and (value as Array).has(item)


static func _strip_perspective_prefix(point:String) -> String:
	if point.begins_with(TimePoints.SELF_PREFIX):
		return point.substr(TimePoints.SELF_PREFIX.length())
	if point.begins_with(TimePoints.OTHERS_PREFIX):
		return point.substr(TimePoints.OTHERS_PREFIX.length())
	return point


static func _matches_any_base_point(points:Array, allowed_bases:Array) -> bool:
	for tp in points:
		if allowed_bases.has(_strip_perspective_prefix(str(tp))):
			return true
	return false


# 判断效果是否命中了与当前关闭/离场牌区对应的明确离场触发例外。
# 手动阶段效果（_is_manual）在无离场时点命中时自然返回 false。
static func allows_off_board_trigger(effect:BaseEffect, zone_info:Dictionary, card:BaseHandCard, matched_time_points:Array = []) -> bool:
	if effect == null or card == null:
		return false
	var points:Array = matched_time_points
	if points.is_empty():
		return false
	if card._is_closed:
		return _matches_any_base_point(points, CLOSED_TRIGGER_POINTS)
	var zone:String = str(zone_info.get("zone", ""))
	if zone == "discard" or zone == "side/discard":
		return _matches_any_base_point(points, DISCARD_TRIGGER_POINTS)
	if zone.begins_with("out_of_game"):
		return _matches_any_base_point(points, REMOVED_TRIGGER_POINTS)
	if zone == "deck" or zone == "side/deck":
		return _matches_any_base_point(points, DECK_TRIGGER_POINTS)
	if str(zone_info.get("category", "")) == "unplaced":
		return _matches_any_base_point(points, UNPLACED_TRIGGER_POINTS)
	return false


# 手牌/技能牌的牌区与暗置/关闭状态裁决入口。
static func hand_card_allows(effect:BaseEffect, card:BaseHandCard, matched_time_points:Array = []) -> bool:
	if is_detached_rule_effect(effect, card):
		return true
	var zone_info:Dictionary = locate_hand_card_zone(card, effect._trigger_player_id)
	if card._is_closed:
		return allows_off_board_trigger(effect, zone_info, card, matched_time_points)
	match str(zone_info.get("category", "unplaced")):
		"played":
			if not card._is_concealed:
				return card._is_activating if effect._need_activate else true
			# 暗置在场且未关闭（规则书：暗置牌上的「被动：」/「被动/XX阶段：」或显式允许暗置的能力可生效）
			if not effect._need_activate or effect._allow_while_concealed:
				return true
			return false
		"active_hold", "upgrade_skill":
			if effect._need_activate:
				return card._is_activating
			return true
		_:
			return allows_off_board_trigger(effect, zone_info, card, matched_time_points)


# 判定纯被动效果是否来自尚未暴露的隐藏牌：
# 仅在合法生效隐藏位（手牌、技能区/升华区技能、场上未关闭的暗置牌、暗置事件）返回源卡，
# 牌库/弃牌堆/游戏外与已明置在场的牌不作为隐藏被动展示源。
static func hidden_passive_source(effect:BaseEffect) -> BaseCard:
	if effect == null or effect._is_manual or not effect._is_pure_passive:
		return null
	if effect._need_activate and not effect._allow_while_concealed:
		return null
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	if not (owner is BaseCard):
		return null
	var card:BaseCard = owner as BaseCard
	if card._is_revealed:
		return null
	if card is BaseHandCard:
		var hand_card:BaseHandCard = card as BaseHandCard
		if is_detached_rule_effect(effect, hand_card):
			return null
		var zone_info:Dictionary = locate_hand_card_zone(hand_card, effect._trigger_player_id)
		match str(zone_info.get("category", "unplaced")):
			"played":
				return hand_card if (hand_card._is_concealed and not hand_card._is_closed) else null
			"active_hold", "upgrade_skill":
				var zone:String = str(zone_info.get("zone", ""))
				if hand_card._is_concealed or hand_card is BaseSkill or zone == "hand_cards" or zone == "side/hand_cards":
					return hand_card
				return null
			_:
				return null
	return card if card._is_concealed else null
