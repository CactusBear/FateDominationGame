extends RefCounted

## 根效果被回退后留的那条规则事实（S3，用户定名 root_rolled_back）。
## 只展示、不影响规则：读档/回放把它当普通事实原样带回，不据此改任何局面。
## 本类只管「组装参数并写一条事实」，不读也不改 EffectManager 的任何内部字段，输入全由调用方传入。
## 必须在倒写成功之后调用：撤回会把标记之后追加的事实整段收回，先写会被一起倒掉。

const FACT_TYPE := "root_rolled_back"


## reason：谁触发的回退（调用方自己起名，例如 "host_skip"、"end_current_phase"）。
## transaction_id：被回退根的事务编号；effect_name：被回退根的效果名；player_id：根效果的触发玩家（没有填 -1）。
## 成功写入返回 true；事实服务不可用或写入被拒返回 false，调用方据此决定要不要报错，本类不吞也不重试。
static func record(reason: String, transaction_id: int, effect_name: String, player_id: int = -1) -> bool:
	var fact: Dictionary = GameLog.record(FACT_TYPE, player_id, -1, "", null, [FACT_TYPE],
		{"reason": reason, "transaction_id": transaction_id, "effect_name": effect_name})
	return not fact.is_empty()
