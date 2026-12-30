extends RefCounted

const Schema = preload("res://scripts/match/replay_state_schema.gd")
const Waiting = preload("res://scripts/match/replay_waiting_state.gd")
const ContainerCodec = preload("res://scripts/match/replay_container_codec.gd")
const Validator = preload("res://scripts/match/replay_initial_validator.gd")
const Owner = preload("res://scripts/match/replay_object_owner.gd")
const FORMAT := Validator.FORMAT
const POSITION_BEFORE_GAME_START := "before_game_start"
const POSITION_WAITING_CHOICE := "waiting_choice"
const POSITIONS := [POSITION_BEFORE_GAME_START, POSITION_WAITING_CHOICE]
var finished:bool = false
var error:String = ""
var diagnostic:Dictionary = {}
## 捕获成功后、GAME_START 前的同步回调；录制入口在这里写初始表并安装变化记录器。
var on_captured: Callable = Callable()
var _header:Dictionary
var _table:Dictionary = {}
var _types:Dictionary = {}
var _fields:Dictionary = {}
var _values:Dictionary = {}
var _operations:Dictionary = {}
var _groups:Dictionary = {}
var _objects:Dictionary = {}
var _players:Array = []
var _next_id:int = 1
var _identity:Object
var _context:SessionContext
var context_ids:Dictionary = {}

func _init(header:Dictionary) -> void:
	_header = header.duplicate(true)

func result() -> Dictionary:
	var out:Dictionary = {"ok":finished and error.is_empty() and not _table.is_empty(),"error":error,"table":_table.duplicate(true) if error.is_empty() else {}}
	if not diagnostic.is_empty(): out["diagnostic"] = diagnostic.duplicate(true)
	return out

func _fail(message:String) -> void:
	if error.is_empty(): error = message

func capture(context:SessionContext) -> Dictionary:
	return _capture(context, POSITION_BEFORE_GAME_START)

# 当前局面＋等待现场：同一套编码，不要求开局前边界，但必须真的在等玩家选择。
func capture_current(context:SessionContext) -> Dictionary:
	if finished: return {"ok":false,"error":"捕获器只采集一次；读取已有快照请用result()，不能冒充当前保存","table":{}}
	return _capture(context, POSITION_WAITING_CHOICE)

func _capture(context:SessionContext, position:String) -> Dictionary:
	if finished:
		if not is_same(context,_context) or not SessionGeneration.validate_context(context).ok: return {"ok":false,"error":"初始表捕获器不能跨局重用","table":{}}
		if _table.get("position") != position: return {"ok":false,"error":"已有快照位置与请求不一致","table":{}}
		return result()
	finished = true
	_context = context
	if not SessionGeneration.validate_context(context).ok:
		_fail("初始表来源无效")
		return result()
	var waiting:Dictionary = {}
	if position == POSITION_BEFORE_GAME_START:
		if not _at_initial_boundary():
			_fail("不在游戏开始前的采集边界")
			return result()
	else:
		var snapshot:Dictionary = EffectManager.waiting_snapshot()
		if not snapshot.ok:
			_fail(snapshot.error)
			return result()
		waiting = snapshot.state
		var supported:Dictionary = Waiting.validate(waiting)
		if not supported.ok:
			_fail(supported.error)
			return result()
	if not _valid_header(_header):
		#旧格式/缺字段一律拒绝，提示带上读到的版本与要求版本（不推导、不补缺省）
		var found := "非字典"
		if _header is Dictionary:
			found = "format=%s rules_version=%s data_version=%s match_id=%s" % [str(_header.get("format")), str(_header.get("rules_version")), str(_header.get("data_version")), str(_header.get("match_id"))]
		_fail("初始表版本说明缺失或无效（读到 %s，需要四项非空且 format=%s）" % [found, FORMAT])
		return result()
	if not ClassDB.class_exists("FateCollectionIdentity"):
		_fail("初始表缺少集合身份扩展")
		return result()
	_identity = ClassDB.instantiate("FateCollectionIdentity")
	if _identity == null or not _identity.has_method("candidate_key") or not _identity.has_method("is_supported") or not _identity.call("is_supported",str(Engine.get_version_info().get("hash",""))):
		_fail("初始表集合身份ABI未验证")
		return result()
	_table = {"header":_header.duplicate(true),"dictionaries":{"types":[],"fields":[],"operations":[],"values":[]},"objects":[],"roots":{},"position":position,"allocation":{},"execution":{"runtime_objects":[],"context_groups":[],"waiting":null}}
	for player in GameData.player_data_library.values(): _players.append(player)
	var roots:Dictionary = Schema.roots(context)
	if roots.is_empty(): _fail("初始表根读取失败")
	for name in roots:
		_table.roots[name] = _encode(roots[name],name)
		if not error.is_empty(): break
	if position == POSITION_WAITING_CHOICE:
		_table.execution.waiting = Waiting.encode(waiting,Callable(self,"_encode"))
	_table.allocation = {"next_id":_next_id}
	if not SessionGeneration.validate_context(context).ok: _fail("初始表采集期间来源失效")
	if error.is_empty():
		var checked:Dictionary = validate(_table)
		#采集路径原先丢掉 path，出问题时不知道是哪张牌/哪个字段
		if not checked.ok: _fail("%s @ %s" % [checked.error, str(checked.get("path", "$"))])
	if not error.is_empty():
		var ids:Array = Owner.extract_object_ids(error)
		if not ids.is_empty() and not _table.is_empty():
			var split:PackedStringArray = error.split(" @ ", false, 1)
			var reason:String = split[0]
			var fail_path:String = split[1] if split.size() > 1 else ""
			diagnostic = Owner.locate(_table, ids, Owner.DEFAULT_ROLES, Owner.DEFAULT_LIMIT, {"reason":reason, "path":fail_path})
			var readable:String = Owner.text(diagnostic)
			if not readable.is_empty(): error += "\n" + readable
		_table = {}
	return result()

# 活身份索引独立于已冻结的初始表；分配新号不回写旧表。
func number_for(value, allocate:bool = false) -> int:
	if _identity == null or not error.is_empty() or not SessionGeneration.validate_context(_context).ok: return 0
	if value is Object:
		var key:int = value.get_instance_id()
		if _objects.has(key) and is_same(_objects[key][0].get_ref(),value): return _objects[key][1]
		if not allocate: return 0
		var id:int = _next_id
		_next_id += 1
		_objects[key] = [weakref(value),id]
		return id
	if not (value is Array or value is Dictionary): return 0
	var key:int = _identity.call("candidate_key",value)
	if key == 0:
		_fail("集合身份扩展返回无效句柄")
		return 0
	var bucket:Array = _groups.get(key,[])
	for item in bucket:
		if is_same(item[0],value): return item[1]
	if not allocate: return 0
	var id:int = _next_id
	_next_id += 1
	bucket.append([value,id])
	_groups[key] = bucket
	return id

## 编号→还活着的对象/容器（含已删但对象仍活着的）；撤回用它建写回器的编号表。
func live_bindings() -> Dictionary:
	var result:Dictionary = {}
	if _identity == null or not error.is_empty(): return result
	for key in _objects:
		var target = _objects[key][0].get_ref()
		if target != null: result[int(_objects[key][1])] = target
	for key in _groups:
		for item in _groups[key]: result[int(item[1])] = item[0]
	return result

## 撤回重造出新实例后，将原有编号 id 重新绑定到新对象/容器上，保证后续继续使用与录制不裂号。
func rebind(id:int, value) -> bool:
	if _identity == null or not error.is_empty() or id <= 0 or id >= _next_id or value == null:
		return false
	if value is Object:
		for key in _objects.keys():
			if int(_objects[key][1]) == id:
				_objects.erase(key)
		_objects[value.get_instance_id()] = [weakref(value), id]
		return true
	if value is Array or value is Dictionary:
		for group_key in _groups.keys():
			var old_bucket:Array = _groups[group_key]
			for index in range(old_bucket.size() - 1, -1, -1):
				if int(old_bucket[index][1]) == id:
					old_bucket.remove_at(index)
			if old_bucket.is_empty():
				_groups.erase(group_key)
		var key:int = _identity.call("candidate_key", value)
		if key == 0:
			return false
		var bucket:Array = _groups.get(key, [])
		bucket.append([value, id])
		_groups[key] = bucket
		return true
	return false

func next_id() -> int:
	return _next_id

## 号空间由初始表持有：记录器给"不是对象"的条目（事实）申请新号，只推进、不登记身份。
func allocate_number() -> int:
	if _identity == null or not error.is_empty(): return 0
	var id:int = _next_id
	_next_id += 1
	return id

static func _at_initial_boundary() -> bool:
	if GameProgress.current_round != 0 or GameProgress.current_phase_index != -1 or GameProgress.is_game_over: return false
	if EffectManager.is_running or EffectManager.is_waiting_for_choice() or GameProgress.get_tree().paused or EffectManager.runtime_guard_status().paused: return false
	var execution:Dictionary = EffectManager.execution_runtime_snapshot()
	if not execution.functions.is_empty() or not execution.runs.is_empty() or not execution.suspended_functions.is_empty() or not execution.suspended_run.is_empty(): return false
	for fact in GameLog._journal.entries:
		if fact.get("type") == "time_point" and TimePoints.GAME_START in fact.get("tags",[]): return false
	return true

func _code(table_name:String, index:Dictionary, key, entry) -> int:
	if index.has(key): return index[key]
	var table:Array = _table.dictionaries[table_name]
	table.append(entry)
	index[key] = table.size()
	return table.size()

func _field(owner:String, name:String, kind:String, content) -> Array:
	var definition:Array = [owner,name,kind]
	return [_code("fields",_fields,definition,definition),content]

func _scalar(value) -> Array:
	var tag:String
	var payload
	match typeof(value):
		TYPE_NIL: tag = "null"; payload = null
		TYPE_BOOL: tag = "bool"; payload = value
		TYPE_INT: tag = "int"; payload = str(value)
		TYPE_FLOAT: tag = "float64"; payload = PackedFloat64Array([value]).to_byte_array().hex_encode()
		TYPE_STRING: tag = "String"; payload = value
		TYPE_STRING_NAME: tag = "StringName"; payload = str(value)
		TYPE_NODE_PATH: tag = "NodePath"; payload = str(value)
		_:
			_fail("未声明的标量类型: " + type_string(typeof(value)))
			return []
	var entry:Array = [tag,payload]
	return ["v",_code("values",_values,entry,entry)]

func _declaration(builtin:int, native_name:StringName, script, path:String) -> Array:
	var declaration:Array = ContainerCodec.declaration_for(builtin, native_name, script)
	if declaration.is_empty(): _fail("容器脚本类型未声明: " + path)
	return declaration

func _encode(value, path:String) -> Array:
	if not error.is_empty(): return []
	if not (value is Array or value is Dictionary or value is Object):
		var code:Array = _scalar(value)
		if not error.is_empty(): error += " @ " + path
		return code
	var existing:int = number_for(value)
	if existing > 0: return ["r",existing]
	var name:String = "Array" if value is Array else "Dictionary"
	if value is Dictionary:
		for player in _players:
			if is_same(player,value): name = "PlayerData"; break
	if value is Object:
		name = Schema.object_type(value)
		if name.is_empty():
			_fail("对象类型未声明 @ " + path)
			return []
	var id:int = number_for(value,true)
	if id == 0: return []
	var fields:Array = []
	_table.objects.append([id,_code("types",_types,name,name),fields])
	if value is BaseObject or value is BaseFunc:
		var source:Dictionary = SessionGeneration.origin_of(value)
		if source.ok:
			if not is_same(source.context.token(),_context.token()) or ((value is BaseEffect or value is BaseFunc) and not value.runtime_source_status().ok):
				_fail("运行对象来源无效 @ " + path)
				return []
			_table.execution.runtime_objects.append(["r",id])
			if value is BaseEffect or value is BaseFunc:
				var handle:SessionContext = value.runtime_context()
				if not context_ids.has(handle): context_ids[handle] = id
				_table.execution.context_groups.append([id,context_ids[handle]])
		elif source.reason != &"unbound_origin" or ((value is BaseEffect or value is BaseFunc) and value.runtime_context() != null):
			_fail("失效来源不能降为模板 @ " + path)
			return []
	if value is Array:
		fields.append(_field(name,"element_type","declaration",_declaration(value.get_typed_builtin(),value.get_typed_class_name(),value.get_typed_script(),path)))
		fields.append(_field(name,"read_only","value",_scalar(value.is_read_only())))
		var items:Array = []
		for i in value.size(): items.append(_encode(value[i],path + "[" + str(i) + "]"))
		fields.append(_field(name,"items","list",items))
	elif value is Dictionary:
		fields.append(_field(name,"key_type","declaration",_declaration(value.get_typed_key_builtin(),value.get_typed_key_class_name(),value.get_typed_key_script(),path)))
		fields.append(_field(name,"value_type","declaration",_declaration(value.get_typed_value_builtin(),value.get_typed_value_class_name(),value.get_typed_value_script(),path)))
		fields.append(_field(name,"read_only","value",_scalar(value.is_read_only())))
		var pairs:Array = []
		var order:Array = []
		for key in value:
			var key_code:Array = _encode(key,path + ".key")
			var code:Array = _encode(value[key],path + "[" + (str(key) if key is String else type_string(typeof(key))) + "]")
			if name == "PlayerData":
				order.append(key_code)
				if key is String and key in Schema.PLAYER_FIELDS:
					fields.append(_field(name,key,"value",code))
					continue
			pairs.append([key_code,code])
		fields.append(_field(name,"entries","pairs",pairs))
		if name == "PlayerData": fields.append(_field(name,"key_order","list",order))
	else:
		if value is BaseFunc:
			if LoadHelper.registered_script(value._name) == null or not value.execution_capability_status().ok:
				_fail("操作无合法注册定义 @ " + path)
				return []
			fields.append(_field(name,"operation","operation",_code("operations",_operations,value._name,value._name)))
		for item in Schema.object_fields(value):
			var parts:PackedStringArray = item[0].split(".",false,1)
			if Schema.runtime_field(parts[0],parts[1]): continue
			fields.append(_field(parts[0],parts[1],"value",_encode(item[1],path + "." + item[0])))
	return ["r",id]

## 录制开局拍表用的版本说明：格式号/规则版本/数据版本/对局标识四项，缺一项都拒绝。
static func recording_header(rules_version:String, data_version:String, match_id:String) -> Dictionary:
	return {"format":FORMAT, "rules_version":rules_version, "data_version":data_version, "match_id":match_id}

static func _index(value, count:int) -> bool:
	return Validator._index(value, count)

static func _valid_header(header) -> bool:
	return Validator.valid_header(header)

static func validate(table) -> Dictionary:
	return Validator.validate(table)
