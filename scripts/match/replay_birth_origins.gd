extends RefCounted

const Origins = preload("res://scripts/match/replay_restore_origins.gd")

# 读档回放时「出生收尾」回调：给这一批新出生的规则对象（BaseObject / BaseFunc）发本局来源。
# 只做适配：从出生批次里挑出规则对象，交给 Origins.bind_objects 统一校验与绑定；发来源的规则不在这里。
# 容器、标量等其他出生物不需要来源，原样跳过；批次里没有规则对象时什么都不做。
# 返回空串＝成功，非空串＝失败原因（出生工厂会据此整批作废，读档失败关闭、不留半绑定）。
static func finish(born:Dictionary, groups:Dictionary, context:SessionContext, handles:Dictionary) -> String:
	var subjects:Dictionary = {}
	for id in born:
		var value = born[id]
		if value is BaseObject or value is BaseFunc:
			subjects[id] = value
	if subjects.is_empty():
		return ""
	var bound:Dictionary = Origins.bind_objects(subjects, context, "change_births", groups, handles)
	if bool(bound.get("ok", false)):
		return ""
	return str(bound.get("error", "出生对象来源绑定失败")) + " @ " + str(bound.get("path", "change_births"))
