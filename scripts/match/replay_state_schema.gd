extends RefCounted

const Policy = preload("res://scripts/match/replay_state_policy.gd")

const TYPES := Policy.TYPES
const GLOBAL_FIELDS := Policy.GLOBAL_FIELDS
const PLAYER_FIELDS := Policy.PLAYER_FIELDS
const ROOT_TYPES := Policy.ROOT_TYPES
const RUNTIME_FIELDS := Policy.RUNTIME_FIELDS
const FIELD_POLICY := Policy.FIELD_POLICY

# 事实按对象记录（D52.5）：它不是脚本对象，字段就是事实日志的九项声明名。
const FACT_TYPE := "GameLog.fact"
const FACT_FIELDS := ["round","phase","type","actor","target","place","object","tags","data"]

static func is_fact_type(name:String) -> bool:
	return name == FACT_TYPE

static func runtime_field(owner:String, name:String) -> bool:
	return RUNTIME_FIELDS.has(owner) and name in RUNTIME_FIELDS[owner]

## 容器出生条目里"可省略"的元数据字段及其默认值（唯一事实源）：记录侧等于默认就不写，读侧缺了就取默认。
## 内容字段（items / entries / key_order）不在表里，永远必须写。不在表里的字段返回 null。
const CONTAINER_DEFAULTS := Policy.CONTAINER_DEFAULTS

static func container_default(owner:String, field:String):
	if not CONTAINER_DEFAULTS.has(owner): return null
	var fields:Dictionary = CONTAINER_DEFAULTS[owner]
	return (fields[field] as Variant).duplicate() if fields.has(field) and fields[field] is Array else fields.get(field)

static func declared_fields(type_name:String) -> Array:
	var result:Array = []
	if is_fact_type(type_name):
		for name in FACT_FIELDS: result.append([type_name,name,"value"])
		return result
	if GLOBAL_FIELDS.has(type_name):
		for name in GLOBAL_FIELDS[type_name]: result.append([type_name,name,"value"])
	elif TYPES.has(type_name):
		var script = TYPES[type_name][0]
		while script != null:
			var owner:String = script_name(script)
			if owner.is_empty(): return []
			for name in TYPES[owner][1]: result.append([owner,name,"value"])
			script = script.get_base_script()
		if type_name == "BaseFunc": result.append([type_name,"operation","operation"])
	elif type_name in ["Array","Dictionary","PlayerData"]:
		result.append([type_name,"read_only","value"])
		if type_name == "Array": result.append_array([[type_name,"element_type","declaration"],[type_name,"items","list"]])
		else: result.append_array([[type_name,"key_type","declaration"],[type_name,"value_type","declaration"],[type_name,"entries","pairs"]])
		if type_name == "PlayerData": result.append([type_name,"key_order","list"])
	return result

static func global_objects() -> Dictionary:
	return {"GameData":GameData,"GameProgress":GameProgress,"MapData":MapData,"EffectManager":EffectManager,"TimePointChecker":TimePointChecker,"GameStart":GameStart}

static func script_name(script) -> String:
	for name in TYPES:
		if TYPES[name][0] == script: return name
	return ""

static func object_type(value:Object) -> String:
	for name in global_objects():
		if is_same(global_objects()[name],value): return name
	# 运行时生成的子脚本没有登记名：取最近的已声明祖先类型。
	var script = value.get_script()
	while script != null:
		var name:String = script_name(script)
		if not name.is_empty(): return name
		script = script.get_base_script()
	return ""

static func object_fields(value:Object) -> Array:
	var name:String = object_type(value)
	var result:Array = []
	if GLOBAL_FIELDS.has(name):
		for field in GLOBAL_FIELDS[name]: result.append([name + "." + field,value.get(field)])
		return result
	var script = value.get_script()
	while script != null:
		var owner:String = script_name(script)
		if owner.is_empty(): return []
		for field in TYPES[owner][1]: result.append([owner + "." + field,value.get(field)])
		script = script.get_base_script()
	return result

static func _field_type(owner:String, field:String) -> Dictionary:
	var script = TYPES[owner][0] if TYPES.has(owner) else global_objects()[owner].get_script()
	for property in script.get_script_property_list():
		if property.name == field: return property
	return {}

static func native_type(name:String) -> String:
	if TYPES.has(name): return TYPES[name][0].get_instance_base_type()
	return "Node" if GLOBAL_FIELDS.has(name) else ""

static func field_type(owner:String, field:String) -> Dictionary:
	if is_fact_type(owner): return {}
	# 集合伪类型：只有 read_only 是值字段，且固定是 bool。
	if owner in ["Array","Dictionary","PlayerData"]:
		if field == "read_only": return {"type":TYPE_BOOL}
		if owner != "PlayerData": return {}
	if not (TYPES.has(owner) or GLOBAL_FIELDS.has(owner)): return {}
	return _field_type(owner, field)

## SetProperty 只能写对象已有属性；这里把属性名映射回保存声明的归属与字段名。
static func declaring_owner(object:Object, field:String) -> String:
	if object == null: return ""
	for name in GLOBAL_FIELDS:
		if is_same(global_objects()[name], object) and (GLOBAL_FIELDS[name] as Array).has(field): return name
	var script = object.get_script() if object.get_script() != null else null
	while script != null:
		var name:String = script_name(script)
		if not name.is_empty() and (TYPES[name][1] as Array).has(field): return name
		script = script.get_base_script()
	return ""

static func inherits_type(name:String, parent:String) -> bool:
	if name == parent: return true
	if not TYPES.has(name) or not TYPES.has(parent): return false
	var script = TYPES[name][0].get_base_script()
	while script != null:
		if script == TYPES[parent][0]: return true
		script = script.get_base_script()
	return false

static func known_field(owner:String, name:String) -> bool:
	if is_fact_type(owner): return name in FACT_FIELDS
	if GLOBAL_FIELDS.has(owner): return name in GLOBAL_FIELDS[owner]
	if owner in ["Array","Dictionary","PlayerData"]:
		for declaration in declared_fields(owner):
			if declaration[1] == name: return true
		return false
	return TYPES.has(owner) and name in TYPES[owner][1]

static func roots(context:SessionContext) -> Dictionary:
	var facts:Dictionary = GameLog._journal.managed_writer_snapshot(context)
	if facts.status != "COMPLETED": return {}
	return {"game_data":GameData,"map":MapData,"progress":GameProgress,"effects":EffectManager,
		"time_points":TimePointChecker,"startup":GameStart,"facts":facts.root,
		"log_context":[GameLog.current_round,GameLog.current_phase],
		"restrictions":AbilityRestrictions.entries,"attributes":Attributes.custom_attributes,
		"attack_templates":LoadAttack._attack_datas,"event_templates":LoadEvent.events,
		"situation_templates":LoadSituation.situations,"climax_templates":LoadSituation.climax_situations,
		"spell_templates":LoadCommandSpell.command_spells,"ai":DummyBot.replay_attempts(),
		"random":preload("res://scripts/match/rule_random.gd").snapshot()}
