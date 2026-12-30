extends RefCounted

## 撤回模块的装配（D90.19-56/-105）：ReplayUndo 本身不碰任何全局单例，这里把本项目的随机流、凭据容器、日志读写、
## 撤回后的善后接进去。MatchReplay 装录制器时调 build() 拿一个配好的实例，装进 ReplayUndoSlot；别处不重复接线。
const Undo = preload("res://scripts/match/replay_undo.gd")
const RuleRandom = preload("res://scripts/match/rule_random.gd")
const Schema = preload("res://scripts/match/replay_state_schema.gd")
const BirthOrigins = preload("res://scripts/match/replay_birth_origins.gd")

static func build(context: SessionContext = null) -> Object:
	var undo = Undo.new()
	undo.random_snapshot = func() -> Dictionary: return RuleRandom.snapshot()
	undo.random_restore = func(record: Dictionary) -> bool: return RuleRandom.restore(record)
	# 凭据容器：值里带本局凭据、不进变化表（replay_state_schema 标为 credential），靠打标记时浅复制、撤回时原地换回。
	# 通过 Schema 声明与 EffectManager.publication_backing() 解耦读取，不直接访问 EffectManager 私有属性。
	undo.credentials = func() -> Dictionary:
		var held: Dictionary = {}
		var backing: Dictionary = EffectManager.publication_backing()
		for policy_key in Schema.FIELD_POLICY:
			if str(Schema.FIELD_POLICY[policy_key]) != "credential":
				continue
			var key_str: String = str(policy_key)
			if not key_str.begins_with("EffectManager."):
				continue
			var field: String = key_str.substr("EffectManager.".length())
			if backing.has(field):
				held[field] = backing[field]
		return held
	attach_context(undo, context)
	undo.facts_reader = func() -> Array: return GameLog.query({}, null)
	undo.fact_boundary = func() -> int:
		var service = GameLog.fact_service_view()
		return -1 if service == null else service.journal.entries.size()
	undo.fact_writer = func(fact: Dictionary) -> bool: return GameLog.restore_fact(fact)
	# 撤回前：执行现场（is_running/activating_eff 等）在标记之后可能已改、步末核对还没到，先统一上报再倒写。
	undo.before_undo = func() -> void: EffectManager.report_execution_scene()
	# 撤回后：执行现场上报的比对起点对齐到撤回后的局面；撤回前发出去的战斗播报批次不能再被确认。
	undo.after_undo = func() -> void:
		EffectManager.seed_execution_scene()
		GameProgress.renew_battle_broadcast_batch()
	return undo

static func attach_context(undo, context: SessionContext) -> void:
	if undo == null:
		return
	if context != null and SessionGeneration.validate_context(context).ok:
		undo.birth_finish = func(born:Dictionary, groups:Dictionary, recorder) -> String:
			var handles:Dictionary = {}
			for handle in recorder.context_ids: handles[recorder.context_ids[handle]] = handle
			return BirthOrigins.finish(born, groups, context, handles)
