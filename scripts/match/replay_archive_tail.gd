extends RefCounted

## 选择完整根步之后、下一个规则记录之前的元记录；不安装局面，也不读写文件。
const GUARD := "guard_root_stop_v1"
const VISIBILITY := "visibility_node"
const RULE := ["step_begin", "change", "step_end"]

static func last_rule(rows: Array) -> Dictionary:
	for i in range(rows.size() - 1, -1, -1):
		if rows[i].get("kind") in RULE: return rows[i]
	return {}

## discard_next_rule 仅用于已确认未闭合的尾根步：在该步开始处截止，不丢弃前面的守卫。
static func select(rows: Array, boundary: Dictionary, discard_next_rule := false) -> Dictionary:
	var selected := {"error":"", "before":[], "guard":{}, "after":[]}
	# 没有完整根步时，以文件头为边界；调用方仍会拒绝不属于根步的守卫。
	var index := -1
	if not boundary.is_empty():
		index = rows.size() - 1
		while index >= 0 and not is_same(rows[index], boundary):
			index -= 1
		if index < 0:
			return {"error":"存档元记录找不到已恢复的完整根步"}
	for i in range(index + 1, rows.size()):
		var row: Dictionary = rows[i]
		var kind = row.get("kind")
		if kind in RULE:
			if discard_next_rule:
				if kind != "step_begin" or row.get("parent") != -1: return {"error":"截去的规则尾部不是从根步开始"}
				break
			# 后面已有规则记录：旧守卫不再是当前停点；仍保留新规则步之前的亮出。
			selected.before.append_array(selected.after)
			selected.after.clear()
			selected.guard = {}
			break
		match kind:
			VISIBILITY:
				if not _valid_visibility(row): return {"error":"根步之后的亮出记录无效：第 %d 条" % (i + 1)}
				selected["before" if selected.guard.is_empty() else "after"].append(row)
			GUARD:
				if not selected.guard.is_empty(): return {"error":"同一完整根步之后有重复守卫记录"}
				selected.guard = row
			"restore_identity":
				# 房间层读取并在续档重新登记身份，不把来源房间的身份记录复制过去。
				pass
			_:
				return {"error":"完整根步之后含未知附属记录：" + str(kind)}
	return selected

static func _valid_visibility(row: Dictionary) -> bool:
	if row.size() != 4 or not row.get("observer") is int or row.observer < -1 or not row.get("view_seq") is int or row.view_seq < 0 or not row.get("objects") is Array:
		return false
	var previous := 0
	for id in row.objects:
		if not id is int or id <= previous: return false
		previous = id
	return true
