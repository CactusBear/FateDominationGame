class_name PlayRules
extends RefCounted

#卡面声明的"能不能打出"，PlayAttack / PlaySkill 共用同一套判断。
#条件类型与说明文案都由卡自己的数据给出：新增一种条件只要在这里加一个分支，
#出牌入口与卡的数据结构都不用动。未识别的条件类型一律放行——
#缺声明不给行为，免得以后新增字段悄悄拦住老卡。
#不引用任何 autoload：玩家的数据由调用方传进来，保持纯函数好复用


static func can_play(card, player_data:Dictionary) -> bool:
	if card == null or not board_allows(card, player_data):
		return false
	#"_need_extra_play"（仅限作为常规出牌批次的追加牌打出）由 RegularPlay 批次层校验，
	#不在单卡入口一刀切拦截，避免误拒效果内通过 PlayAttack / PlaySkill 打出的卡牌。
	var reqs = card.get("_play_requirements")
	if !(reqs is Array) or (reqs as Array).is_empty():
		return true
	if player_data == null or player_data.is_empty():
		return false
	for req in reqs:
		if req is Dictionary and !_meets(req, player_data):
			return false
	return true


#场面出牌禁令只读查询，明置/暗置、常规/效果内打出共用。
#宝具禁止使用为全局；特殊攻击事件禁令限定所在战区，局势声明仍全局。
static func board_allows(card, player_data:Dictionary) -> bool:
	if not (card is BaseHandCard):
		return false
	if card._attributes.has(Attributes.NOBLE_PHANTASM) and BoardHasEffect.new().exec(ForbidNoblePhantasmEffect.EFFECT_NAME):
		return false
	if card._attributes.has(Attributes.SPECIAL):
		var loc = player_data.get("location")
		var area:BaseMapArea = loc.get_from() as BaseMapArea if loc is BaseLocation else null
		if MapAreaHasEffect.new().exec(area, ForbidSpecialAttackEffect.EFFECT_NAME):
			return false
		if MapData.active_situation != null:
			for effect in MapData.active_situation._effects:
				if effect._name == ForbidSpecialAttackEffect.EFFECT_NAME:
					return false
	return true


#场面能力禁令只读查询，与 board_allows 成对收拢“禁止使用”类局面禁令。
#宝具禁止（forbid_noble_phantasm）不仅禁止打出宝具属性牌，也禁止发动其阶段能力
#（含已残留宝具的阶段能力，以及手牌/技能区中宝具牌的【被动/XX阶段】能力）；
#纯被动维持或非阶段窗口能力不受影响（规则主参考：docs/rules/FAQ.md《宝具禁止》）。
static func board_allows_effect(effect:BaseEffect) -> bool:
	if effect == null:
		return false
	var owner = effect.from.get_ref() if effect.from is WeakRef else effect.from
	if not (owner is BaseHandCard):
		return true
	if not owner._attributes.has(Attributes.NOBLE_PHANTASM):
		return true
	var has_phase_window:bool = false
	for phase in GameProgress.phases:
		for prefix in [TimePoints.SELF_PREFIX, TimePoints.OTHERS_PREFIX, ""]:
			if effect._time_points.has(prefix + str(phase["mid"])):
				has_phase_window = true
				break
		if has_phase_window:
			break
	if not has_phase_window:
		return true
	return not BoardHasEffect.new().exec(ForbidNoblePhantasmEffect.EFFECT_NAME)


#本回合已经常规打出了几张某类牌（card_type 传 "attack"/"skill"）。
#出牌入口与界面提示共用这一个口径——两处各写一份 filter 的话，
#改条件时漏掉一处就会出现"界面显示能点、引擎却拒绝"这种不一致
static func played_count(player_id:int, card_type:String) -> int:
	return GameLog.query({"type": "play", "actor": player_id,
		"data": {"card_type": card_type, "extra": false}}, 0).size()


static func _meets(req:Dictionary, player_data:Dictionary) -> bool:
	match str(req.get("type", "")):
		"min_magic":
			var magic = player_data.get("magic")
			return magic is BaseNumber and magic.number >= int(req.get("value", 0))
		_:
			return true
