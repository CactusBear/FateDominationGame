extends RefCounted

## F02 分层选择与帕累托非劣候选比较器（纯函数，无副作用）。
## 终局优先夺冠、淘汰局优先晋级、普通局以常规净收益为主；
## 多情景下先看是否严格支配，否则比较常规结论 -> 压力表现 -> 净收益 -> 低耗 -> 稳定顺序。

const RANK_NORMAL := {
	"normal": 0,
}
const RANK_CLIMAX := {
	"eliminated": 0,
	"uncertain": 1,
	"protected": 2,
	"kept": 2,
}
const RANK_FINAL := {
	"lose": 0,
	"uncertain": 1,
	"win": 2,
}


static func status_rank(status: String, mode: String) -> int:
	if mode == "final":
		return int(RANK_FINAL.get(status, 0))
	if mode == "climax":
		return int(RANK_CLIMAX.get(status, 0))
	return int(RANK_NORMAL.get(status, 0))


## 判断候选 a 是否在全部情景结论与净收益上均不劣于 b，且至少一项严格更优。
static func dominates(a: Dictionary, b: Dictionary, mode: String) -> bool:
	var an := status_rank(str(a.get("status_normal", "normal")), mode)
	var bn := status_rank(str(b.get("status_normal", "normal")), mode)
	var ap := status_rank(str(a.get("status_pressure", "normal")), mode)
	var bp := status_rank(str(b.get("status_pressure", "normal")), mode)
	var net_an := float(a.get("net_normal", -INF))
	var net_bn := float(b.get("net_normal", -INF))
	var net_ap := float(a.get("net_pressure", -INF))
	var net_bp := float(b.get("net_pressure", -INF))
	var cost_a := float(a.get("resource_cost", 0.0))
	var cost_b := float(b.get("resource_cost", 0.0))
	if an < bn or ap < bp or net_an < net_bn or net_ap < net_bp or cost_a > cost_b:
		return false
	return an > bn or ap > bp or net_an > net_bn or net_ap > net_bp or cost_a < cost_b


## 返回 true 表示候选 a 严格优于 b（全序，保证跨环境与重复执行结果稳定）。
static func is_better(a: Dictionary, b: Dictionary, mode: String) -> bool:
	if mode == "final" or mode == "climax":
		var an := status_rank(str(a.get("status_normal", "normal")), mode)
		var bn := status_rank(str(b.get("status_normal", "normal")), mode)
		if an != bn:
			return an > bn
		var ap := status_rank(str(a.get("status_pressure", "normal")), mode)
		var bp := status_rank(str(b.get("status_pressure", "normal")), mode)
		if ap != bp:
			return ap > bp
	var net_an := float(a.get("net_normal", -INF))
	var net_bn := float(b.get("net_normal", -INF))
	if not is_equal_approx(net_an, net_bn):
		return net_an > net_bn
	var net_ap := float(a.get("net_pressure", -INF))
	var net_bp := float(b.get("net_pressure", -INF))
	if not is_equal_approx(net_ap, net_bp):
		return net_ap > net_bp
	var cost_a := float(a.get("resource_cost", 0.0))
	var cost_b := float(b.get("resource_cost", 0.0))
	if not is_equal_approx(cost_a, cost_b):
		return cost_a < cost_b
	return str(a.get("key", "")) < str(b.get("key", ""))


## 维护非劣候选集合（保留可夺冠/可晋级/常规最优/压力最优/低耗基准等关键代表，避免只取单一浮点最高分）。
static func update_frontier(frontier: Array, candidate: Dictionary, mode: String, max_size: int = 8) -> Array:
	var kept: Array = []
	var candidate_dominated := false
	for existing in frontier:
		if dominates(existing, candidate, mode):
			candidate_dominated = true
			break
		if not dominates(candidate, existing, mode):
			kept.append(existing)
	if candidate_dominated:
		return frontier
	kept.append(candidate)
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return is_better(a, b, mode)
	)
	if max_size > 0 and kept.size() > max_size:
		var trimmed: Array = kept.slice(0, max_size - 1)
		# 确保压力情景最优候选不被端点排序误删
		var best_pressure: Dictionary = kept[0]
		for item in kept:
			if float(item.get("net_pressure", -INF)) > float(best_pressure.get("net_pressure", -INF)):
				best_pressure = item
		if not trimmed.has(best_pressure):
			trimmed.append(best_pressure)
		else:
			trimmed.append(kept[max_size - 1])
		return trimmed
	return kept


static func pick_best(candidates: Array, mode: String) -> Dictionary:
	if candidates.is_empty():
		return {}
	var best: Dictionary = candidates[0]
	for i in range(1, candidates.size()):
		if is_better(candidates[i], best, mode):
			best = candidates[i]
	return best
