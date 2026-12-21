extends RefCounted

## 阶段被 skip_phase 跳过时留的那条规则事实（只展示、不影响规则）。
## 读档/回放把它当普通事实原样带回，不据此改任何局面。
## 本类只管「组装参数并写一条事实」，不读也不改 GameProgress 的任何字段，输入全由调用方传入。
## 被跳阶段没有开始，日志上下文里没有它的名字，所以回合号与阶段名放进事实内容。

const FACT_TYPE := "phase_skipped"


## round_num：被跳阶段所在回合；phase_name：被跳阶段名。
## 成功写入返回 true；事实服务不可用或写入被拒返回 false，调用方据此决定要不要报错，本类不吞也不重试。
static func record(round_num: int, phase_name: String) -> bool:
	var fact: Dictionary = GameLog.record(FACT_TYPE, -1, -1, "", null, [FACT_TYPE],
		{"round": round_num, "phase": phase_name})
	return not fact.is_empty()
