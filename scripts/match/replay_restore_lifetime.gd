extends RefCounted

const Initial = preload("res://scripts/match/replay_initial_state.gd")

# 只检查编号图结构，不创建运行对象；采集格式允许的数据不一定都能安全恢复。
# 只读容器环不做检测或拒绝（D76.1，2026-10-25 用户裁定）：运行时无已知产生路径，环一旦造出引擎无法清除（D39 实测），
# 若将来有操作会往自己的字段里放只读容器，再回到这里补检测。
static func check_table(table) -> Dictionary:
	var checked:Dictionary = Initial.validate(table)
	if not checked.ok:
		var rejected:Dictionary = _result(false,checked.error)
		rejected.merge(checked)
		return rejected
	return _result(true,"")

static func _result(ok:bool, error:String) -> Dictionary:
	return {"ok":ok,"error":error}
