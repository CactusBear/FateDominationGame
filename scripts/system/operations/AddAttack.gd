class_name AddAttack
extends RefCounted

func exec(attack:BaseAttack, player_id:int = -1, power:BaseNumber = null):
	if attack == null:
		return false
	if power == null:
		power = attack._power

	#只继承已验证函数帧，入场后的亮出时点沿用同一来源。
	var source:Variant = RegisterObjectEffects.captured_context(null)
	var id = EffectManager.resolve_player_id(player_id)
	if not CardZones.enter_play(attack, id, power): return false

	#规则主参考（docs/rules/FAQ.md《加入攻击、创造并激活、打出》）：
	#加入攻击不属于“打出卡牌”，日志类型独立为 add_to_attack，不派发 PLAYED_CARD、不结算打出词条。
	GameLog.record("add_to_attack", id, -1, "", attack, ["add_to_attack"],
		{"card_name": attack._name, "card_type": "attack", "concealed": attack._is_concealed})
	TimePointChecker.card_revealed(attack, source)
	return true
