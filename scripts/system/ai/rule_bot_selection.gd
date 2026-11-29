extends RefCounted

const Planner = preload("res://scripts/system/ai/effect_planner.gd")
const SeatsQuery = preload("res://scripts/match/match_seat_query.gd")
const Builder = preload("res://scripts/match/view_builder.gd")


## 等玩家挑牌：枚举声明范围内的组合，以印刷威力作 B 档启发价值。
static func resolve_card_selection(pending: Dictionary) -> void:
	var eff: BaseEffect = pending.get("effect")
	if eff == null:
		return
	var live: Dictionary = EffectManager.get_pending_card_selection()
	if live.get("effect") != eff:
		return
	pending = live
	var picks: Array = Planner.choose(pending.get("cards", []), int(pending.get("min", 1)), int(pending.get("max", 1)), pending.get("required_cards", []), func(card): return card._power.number if card is BaseHandCard else 0)
	EffectManager.submit_card_selection(eff, picks)


## 等玩家选位置：候选计算复用宿主的地图落点规则；没有合法位置时显式取消。
## 每战区只使用 UI 的一个合法落点，以地利数字作 B 档启发价值。
static func resolve_location_selection(pending: Dictionary, source_context: SessionContext) -> void:
	var eff: BaseEffect = pending.get("effect")
	if eff == null:
		return
	var query = SeatsQuery.new(Builder.new(), source_context)
	var targets: Array = query.location_candidates(pending).values()
	var picks: Array = Planner.choose(targets, 1, 1, [], func(location): return location._benefit.number)
	print("AI_EFFECT_ESTIMATE tier=B location_candidates=", targets.size())
	EffectManager.submit_location_selection(eff, picks[0] if not picks.is_empty() else null)


## 等玩家选目标：枚举声明人数范围，以当前总威力作 B 档启发价值。
static func resolve_player_selection(pending: Dictionary) -> void:
	var eff: BaseEffect = pending.get("effect")
	if eff == null:
		return
	var spec: Dictionary = pending.get("spec", {})
	var candidates: Array = pending.get("candidates", [])
	var picks: Array = Planner.choose(candidates, int(spec.get("min", 1)), int(spec.get("max", spec.get("min", 1))), [], func(id): return GetPlayerTotalPower.breakdown(id).total)
	EffectManager.submit_player_selection(eff, picks)


static func resolve_selection_async(kind: String, pending: Dictionary, source_context: SessionContext, tree: SceneTree) -> void:
	var effect: BaseEffect = pending.get("effect")
	if effect == null or not effect.runtime_source_status().ok:
		return
	var candidates: Array = []
	var required: Array = []
	var low: int = 1
	var high: int = 1
	var value: Callable
	match kind:
		"cards":
			pending = EffectManager.get_pending_card_selection()
			candidates = pending.get("cards", [])
			required = pending.get("required_cards", [])
			low = int(pending.get("min", 1))
			high = int(pending.get("max", 1))
			value = func(card): return card._power.number if card is BaseHandCard else 0
		"players":
			pending = EffectManager.get_pending_player_selection()
			candidates = pending.get("candidates", [])
			low = int(pending.get("spec", {}).get("min", 1))
			high = int(pending.get("spec", {}).get("max", low))
			value = func(id): return GetPlayerTotalPower.breakdown(id).total
		"location":
			pending = EffectManager.get_pending_location_selection()
			candidates = SeatsQuery.new(Builder.new(), source_context).location_candidates(pending).values()
			value = func(location): return location._benefit.number
		_:
			return
	if pending.get("effect") != effect:
		return
	var result: Dictionary = await Planner.choose_async(candidates, low, high, required, value, tree)
	if result.cancelled or not effect.runtime_source_status().ok:
		return
	var picks: Array = result.group.get("cards", [])
	print("AI_EFFECT_ESTIMATE tier=B selection=", kind, " nodes=", result.nodes)
	match kind:
		"cards": EffectManager.submit_card_selection(effect, picks)
		"players": EffectManager.submit_player_selection(effect, picks)
		"location": EffectManager.submit_location_selection(effect, picks[0] if not picks.is_empty() else null)
