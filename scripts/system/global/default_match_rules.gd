extends RefCounted

# P1 仅声明随引擎提供的原版组合，供无独立模式定义的内容包使用。
const IDENTITY := {"mode":"standard", "map":"fuyuki", "ruleset":"standard"}
const ROUTE_MODE_PLAYER := "player"
const ROUTE_MODE_AUTO := "auto"
const ROUTE_MODES := [ROUTE_MODE_PLAYER, ROUTE_MODE_AUTO]
# 隐式按步移动也会构造完整边序列，限制单次操作的遍历和记录规模。
const MAX_CONFIGURED_ROUTE_STEPS := 4096

static func valid_route_max_steps(value: Variant) -> bool:
	return value is int and value >= 0 and value <= MAX_CONFIGURED_ROUTE_STEPS

# 新开局和初次初始化共用。深拷贝容器仍会共享内部的 BaseNumber。
static func create() -> Dictionary:
	return {
		"total_rounds": BaseNumber.new(11),
		"climax_keep_counts": {
			8: BaseNumber.new(4),
			9: BaseNumber.new(3),
			10: BaseNumber.new(2)
		},
		"card_deal_rules": [
			{"special_key":"ATTACKS", "area":"deck", "shuffle":true, "concealed":false},
			{"special_key":"SKILLS", "area":"servant_skills", "shuffle":false, "concealed":false}
		],
		"event_placements": [
			{"area_name":"深山町", "concealed":false},
			{"area_name":"新都", "concealed":true}
		],
		"phases": [
			{"name":"prepare", "start":TimePoints.PREPARE_PHASE_START, "mid":TimePoints.PREPARE_PHASE, "end":TimePoints.PREPARE_PHASE_END},
			{"name":"outpost", "start":TimePoints.OUTPOST_PHASE_START, "mid":TimePoints.OUTPOST_PHASE, "end":TimePoints.OUTPOST_PHASE_END},
			{"name":"action", "start":TimePoints.ACTION_PHASE_START, "mid":TimePoints.ACTION_PHASE, "end":TimePoints.ACTION_PHASE_END},
			{"name":"battle", "start":TimePoints.BATTLE_PHASE_START, "mid":TimePoints.BATTLE_PHASE, "end":TimePoints.BATTLE_PHASE_END}
		],
		"route_mode": ROUTE_MODE_PLAYER,
		"route_max_steps": 0
	}
