class_name AddSkill
extends RefCounted

func exec(skill:BaseSkill, player_id:int = -1, ignore_limit:bool = false, power:BaseNumber = null):
	if skill == null:
		return false
	if power == null:
		power = skill._power

	#只继承已验证函数帧，入场后的亮出时点沿用同一来源。
	var source:Variant = RegisterObjectEffects.captured_context(null)
	var id = EffectManager.resolve_player_id(player_id)
	if not CardZones.can_enter(skill, id): return false
	var player_data = GameDataManager.find_player_data(id)
	var pl_magic = player_data["magic"] as BaseNumber
	if pl_magic.number < GameData.skill_zone_magic_limit.number:
		if !ignore_limit and !skill._ignore_limit:
			return false
	if not CardZones.enter_play(skill, id, power): return false

	#规则主参考（docs/rules/FAQ.md《加入攻击、创造并激活、打出》）：
	#加入攻击不属于“打出卡牌”，日志类型独立为 add_to_attack，不派发 PLAYED_CARD、不结算打出词条。
	GameLog.record("add_to_attack", id, -1, "", skill, ["add_to_attack"],
		{"card_name": skill._name, "card_type": "skill", "concealed": skill._is_concealed})
	TimePointChecker.card_revealed(skill, source)
	return true
