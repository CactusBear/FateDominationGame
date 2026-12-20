extends RefCounted

## 给刚构造的效果填入声明字段；出生登记由调用方在前后自行负责。
static func apply(effect, eff: Dictionary, is_pure_passive: bool) -> void:
	# 强制结算与来源牌激活是独立条件；未声明时保持原有纯被动语义。
	effect._need_activate = bool(eff.get("need_activate", not is_pure_passive))
	effect._allow_while_concealed = bool(eff.get("allow_while_concealed", false))
	effect._reveal_source_on_effect = bool(eff.get("reveal_source_on_effect", true))
	effect._activation_prompt = str(eff.get("activation_prompt", "auto"))
	effect._source_bound = bool(eff.get("source_bound", false))
	effect._expire_time_points.assign(eff.get("expire_time_points", []) as Array)
	effect._shown_name = eff.get("shown_effect_name", "")
	effect._power_query.assign(eff.get("power_query", []).duplicate(true))
	# time_points 默认 OR（命中任一即触发）；require_all_time_points:true 改为 AND。
	effect._time_points_require_all = eff.get("require_all_time_points", false)
