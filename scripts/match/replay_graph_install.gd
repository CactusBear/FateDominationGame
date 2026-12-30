extends RefCounted

## 全部声明、类型及存储槽先验；宿主与持有关系在同一个窗口里提交。

const Schema = preload("res://scripts/match/replay_state_schema.gd")
const Domain = preload("res://scripts/system/atomic_execution_domain.gd")
const SessionGeneration = preload("res://scripts/system/session_generation.gd")

const Result = preload("res://scripts/match/replay_rebuild_result.gd")
const Lifetime = preload("res://scripts/match/replay_install_lifetime.gd")
const Capture = preload("res://scripts/match/replay_initial_state.gd")
const Waiting = preload("res://scripts/match/replay_waiting_state.gd")
const FactInstall = preload("res://scripts/match/replay_fact_install.gd")

static func install(result, context:SessionContext = null) -> Dictionary:
	if not result is RefCounted or result.get_script() != Result or not result.ok:
		return _rejected("重建结果不可用")
	var ownership:Dictionary = Lifetime.publication_backing()
	if is_same(ownership.result,result): return _rejected("重建结果已安装")
	if result.objects.is_empty() or result.position not in Capture.POSITIONS: return _rejected("重建结果为空或位置不支持")
	if result.position == Capture.POSITION_WAITING_CHOICE and not SessionGeneration.validate_context(context).ok: return _rejected("等待恢复缺少合法来源")
	var hosts:Dictionary = Schema.global_objects()
	var entries:Dictionary = {}
	for id in result.globals:
		var entry = result.globals[id]
		if not entry is Dictionary or not entry.get("type") is String or not entry.get("fields") is Dictionary:
			return _rejected("宿主数据形状无效")
		if not hosts.has(entry.type) or entries.has(entry.type): return _rejected("未知或重复宿主: " + entry.type)
		entries[entry.type] = entry.fields
	if entries.size() != hosts.size(): return _rejected("宿主集合不完整")
	var writes:Array = []
	for type in Schema.GLOBAL_FIELDS:
		var fields:Dictionary = entries[type]
		var declared:Array = Schema.GLOBAL_FIELDS[type]
		var required:Array = []
		for name in declared:
			if not Schema.runtime_field(type,name): required.append(name)
		if fields.size() != required.size(): return _rejected("宿主字段集合不完整: " + type)
		var state:Dictionary = hosts[type].publication_backing()
		if state.is_empty() or state.is_typed() or state.is_read_only(): return _rejected("宿主存储不可写: " + type)
		for name in required:
			if not fields.has(name) or not state.has(name): return _rejected("宿主字段缺失: " + type + "." + name)
			if not _value_valid(type,name,fields[name]): return _rejected("宿主字段类型无效: " + type + "." + name)
			writes.append({"target":state,"key":name,"value":fields[name]})
	# 保留加载器公开容器的身份，同批接管表中与规则图共享的模板对象。
	var templates := {
		"attack_templates": LoadAttack._attack_datas,
		"event_templates": LoadEvent.events,
		"situation_templates": LoadSituation.situations,
		"climax_templates": LoadSituation.climax_situations,
		"spell_templates": LoadCommandSpell.command_spells,
	}
	for name in templates:
		var pool = result.resolve(result.roots.get(name))
		if typeof(pool) != typeof(templates[name]):
			return _rejected("模板根类型无效: " + name)
		writes.append({"target":templates[name], "container":pool, "kind":&"runtime"})
	var runtime:Dictionary = {"_waiting_origins":{},"_paused_runs":{},"decision_queue":[],"waiting_effect":null,"_pending_choices":[]}
	if result.position == Capture.POSITION_WAITING_CHOICE:
		var stored:Dictionary = entries.EffectManager
		if stored.is_running or stored.waiting_selection != null or stored.waiting_location != null or stored.waiting_players != null: return _rejected("保存的执行器不是可恢复的选项等待")
		for name in ["_pending_selection_choice","_pending_location_choice","_pending_player_choice","pending_actions"]:
			if not stored[name].is_empty(): return _rejected("尚不支持恢复的执行现场: " + name)
		var decoded:Dictionary = Waiting.decode(result.execution.get("waiting"),Callable(result,"resolve"),result.values.size())
		if not decoded.ok: return _rejected(decoded.error)
		var prepared:Dictionary = EffectManager.prepare_waiting_state(decoded.state,context,entries.GameData.player_data_library,entries.MapData.areas)
		if not prepared.ok: return _rejected(prepared.error)
		runtime = prepared.fields
	var state:Dictionary = EffectManager.publication_backing()
	if runtime.size() != Schema.RUNTIME_FIELDS.EffectManager.size(): return _rejected("等待字段集合不完整")
	for name in Schema.RUNTIME_FIELDS.EffectManager:
		if not runtime.has(name) or not state.has(name) or not _value_valid("EffectManager",name,runtime[name]): return _rejected("等待字段无效: " + name)
		writes.append({"target":state,"key":name,"value":runtime[name]})
	# 事实日志与日志上下文与本局同批：任一事实形状不过、引用悬空或目标不可写，整批拒绝。
	var facts:Dictionary = FactInstall.prepare(result)
	if not facts.ok: return _rejected(facts.error)
	writes.append_array(facts.writes)
	writes.append({"target":facts.container,"container":facts.facts,"kind":&"journal"})
	writes.append(facts.version)
	var window_result:Dictionary = Domain.acquire_publication_window()
	if window_result.get("status") != "COMPLETED":
		return _rejected("发布窗口被占用")
	var window = window_result.window
	var domain = Domain.new()
	var baseline:Array = ownership.baseline
	if ownership.result == null:
		baseline = []
		for write in writes:
			# 模板池恢复安装前内容，事实日志由 GameLog.reset 清空，受管写版本保持单调。
			if write.has("container"):
				if write.kind == &"runtime":
					baseline.append({"target":write.target, "container":write.target.duplicate(false)})
				continue
			if write.has("version"): continue
			baseline.append({"target":write.target,"key":write.key,"value":write.target[write.key]})
	var previous = ownership.result
	var fields_count:int = writes.size()
	writes.append({"target":ownership,"key":"result","value":result})
	writes.append({"target":ownership,"key":"baseline","value":baseline})
	writes.append({"target":result.ownership_backing(),"key":"handed_over","value":true})
	for write in writes:
		# 事实日志是原位容器写，其余仍是原始槽写；两者同域同批封存。
		var staged:Dictionary = domain.stage_container_contents(write.target,write.container,write.kind) if write.has("container") else domain.stage_slot(write.target,write.key,write.value,&"runtime")
		if staged.status != "COMPLETED":
			domain.discard()
			Domain.release_publication_window(window)
			return _rejected("槽登记失败: " + str(write.get("key","container")))
	# 版本计划是取窗口前的零写观察：封存前复验，期间任何受管写都让整批拒绝而不是被本批覆盖。
	if not FactInstall.version_intact(facts):
		domain.discard()
		Domain.release_publication_window(window)
		return _rejected("受管写版本在封存前漂移")
	var sealed:Dictionary = domain.seal(window)
	if sealed.get("status") != "COMPLETED":
		domain.discard()
		Domain.release_publication_window(window)
		return _rejected("封存失败: " + str(sealed.get("reason", "")))
	var installed:Dictionary = domain.install_sealed(window)
	Domain.release_publication_window(window)
	if installed.get("status") != "COMPLETED":
		# install_sealed 的显式 FAULT 在首次写入前；不能假设半写入并丢掉整图。
		return _rejected("安装失败: " + str(installed.get("reason", "")), true)
	# 所有根与持有者已同时切换，旧计划此时才可获知失效。
	SessionGeneration._invalidate_private_plans()
	if previous != null: previous.retire()
	return {"ok":true,"error":"","fault":false,"fields":fields_count,"staged":hosts.size(),"raw":0,"facts":facts.count}

static func _value_valid(owner:String, name:String, value) -> bool:
	if owner == "GameProgress" and name == "route_mode":
		return value is String and value in preload("res://scripts/system/global/default_match_rules.gd").ROUTE_MODES
	if owner == "GameProgress" and name == "battle_scoring":
		return preload("res://scripts/system/global/battle_scoring.gd").valid(value)
	if owner == "GameProgress" and name == "route_max_steps":
		return preload("res://scripts/system/global/default_match_rules.gd").valid_route_max_steps(value)
	var property:Dictionary = Schema.field_type(owner,name)
	if property.is_empty(): return false
	if property.type == TYPE_NIL and (int(property.usage) & PROPERTY_USAGE_NIL_IS_VARIANT) != 0: return true
	if property.type == TYPE_OBJECT:
		if value == null: return true
		if not value is Object: return false
		var expected:String = str(property.get("class_name",""))
		if Schema.TYPES.has(expected): return Schema.inherits_type(Schema.script_name(value.get_script()),expected)
		return expected.is_empty() or value.is_class(expected)
	return typeof(value) == property.type

static func _rejected(reason:String, fault:bool = false) -> Dictionary:
	return {"ok": false, "error": reason, "fault": fault, "fields": 0, "staged": 0, "raw": 0}
