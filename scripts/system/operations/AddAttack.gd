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
	var player_data = GameDataManager.get_player_data(id)

	attack.set_if_activating(true)

	var playered_cards_arr = player_data["played_cards"] as Array
	playered_cards_arr.append(attack)
	SetLocation.ReplayChanges.track_container(playered_cards_arr)
	#加入攻击时明置牌同样向他人展示，永久标记曾暴露
	if not attack._is_concealed:
		attack.mark_revealed()

	#是否计入合计威力交给CardCountsPower判定，必须在入场后再判定
	if CardCountsPower.new().exec(attack, id):
		var pl_power = player_data["power"] as BaseNumber
		pl_power.add(power)

	#规则主参考（docs/rules/FAQ.md《加入攻击、创造并激活、打出》）：
	#加入攻击不属于“打出卡牌”，日志类型独立为 add_to_attack，不派发 PLAYED_CARD、不结算打出词条。
	GameLog.record("add_to_attack", id, -1, "", attack, ["add_to_attack"],
		{"card_name": attack._name, "card_type": "attack", "concealed": attack._is_concealed})
	TimePointChecker.card_revealed(attack, source)
	return true
