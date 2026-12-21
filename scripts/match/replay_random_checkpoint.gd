extends RefCounted

## 格式 9：检查点 0 对应初始表，后续检查点按根步完成顺序编号；不按动作数推算随机消费。
const RuleRandom = preload("res://scripts/match/rule_random.gd")
const KEY := "random_checkpoint"

static func capture(entropy:RandomNumberGenerator) -> Dictionary:
	return {"rule":RuleRandom.snapshot(), "action_seed":str(entropy.seed), "action_state":str(entropy.state)}

static func valid(point) -> bool:
	if not point is Dictionary or not point.get("rule") is Dictionary: return false
	for key in ["action_seed", "action_state"]:
		var value = point.get(key)
		if not value is String or str(value.to_int()) != value: return false
	var rule:Dictionary = point.rule
	if not rule.get("known") is bool: return false
	if rule.known: return RuleRandom._valid_record(rule)
	return rule.get("mode") in ["none", "unknown"] and not rule.has("seed") and not rule.has("state")

## 在撤销当前局来源之前检查整批，子步结束不能冒充可恢复的根步。
static func collect(records:Array) -> Dictionary:
	var points:Array = []
	var roots:Dictionary = {}
	for index in records.size():
		var record = records[index]
		if not record is Dictionary: return {"error":"随机检查点记录无效: %d" % index}
		var required:bool = index == 0
		if index > 0:
			var step = record.get("step")
			if record.get("kind") == "step_begin" and record.get("parent") == -1: roots[step] = true
			if record.get("kind") == "step_end": required = roots.erase(step)
		if required:
			if not valid(record.get(KEY)): return {"error":"缺少或无效的随机检查点: 第 %d 个根步" % points.size()}
			points.append(record[KEY])
		elif record.has(KEY): return {"error":"随机检查点不在根步结束位置: %d" % index}
	return {"error":"", "points":points}

static func restore_rule(rule:Dictionary) -> bool:
	if rule.known: return RuleRandom.restore(rule)
	return RuleRandom.set_capability_mode(rule.mode)

static func install(point:Dictionary, entropy:RandomNumberGenerator) -> bool:
	if not valid(point) or not restore_rule(point.rule): return false
	entropy.seed = point.action_seed.to_int()
	entropy.state = point.action_state.to_int()
	return true
