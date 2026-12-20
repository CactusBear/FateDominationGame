extends RefCounted

## 只供权威端本地诊断。ref 是这次采集的 objects 下标，与录制编号及网络编号无关。
const Schema = preload('res://scripts/match/replay_state_schema.gd')
const RandomCheckpoint = preload('res://scripts/match/replay_random_checkpoint.gd')
const EffectCheckpoint = preload('res://scripts/match/effect_checkpoint.gd')
const Types = preload('res://scripts/system/effect_manager/types.gd')

static func collect(session, maintenance:Callable = Callable()) -> Dictionary:
	var authority = session.match_authority if session != null else null
	if authority == null or not authority.started or not SessionGeneration.validate_context(authority._context).ok:
		return {'available':false, 'reason':'no_active_authority'}
	var roots := Schema.roots(authority._context)
	if roots.is_empty(): return {'available':false, 'reason':'state_unavailable'}
	var trace = GameLog._trace
	roots.trace = {'calls':trace.calls, 'execution_stack':trace.execution_stack,
		'call_stack':trace.call_stack, 'loop_stack':trace.loop_stack, 'loop_depths':trace.loop_depths}
	roots.execution = EffectManager.execution_runtime_snapshot()
	roots.transactions = EffectManager.capture_transaction_state(authority._context)
	roots.transaction_root = EffectManager.active_transaction_root()
	roots.guard = EffectManager.runtime_guard_status()
	roots.announcements = EffectManager.pending_announcements_snapshot()
	var graph := Graph.new()
	if not graph.ready(): return {'available':false, 'reason':'collection_identity_unavailable'}
	var report := graph.capture(roots,maintenance)
	report.round = GameProgress.current_round
	report.phase = graph.clean(str(GameProgress.get_current_phase().get('name', '')))
	report.current_player_id = GameProgress.current_player_id
	report.random_checkpoint = {'rule':roots.random}
	var recorder = authority.recorder
	if recorder != null and is_same(recorder._context, authority._context):
		var header:Dictionary = recorder.initial
		report.rules_version = header.get('engine', '')
		report.data_version = MatchJournal._digest(var_to_bytes(header.get('data', {}))).hex_encode()
		report.match_seed = str(header.get('seed', ''))
		report.random_checkpoint = RandomCheckpoint.capture(recorder._entropy)
	else:
		report.recording_unavailable = true
	return report

class Graph:
	var identity:Object
	var values:Array = []
	var instances:Dictionary = {}
	var containers:Dictionary = {}
	var omitted_types:Dictionary = {}
	var sanitized:Dictionary = {}
	var sensitive := RegEx.create_from_string('(?i)://|[a-z]:[\\\\/]|[/\\\\](users|home)[/\\\\]|bearer |private.?key|password|credential|authorization|session_id|token|cookie|api.?key|ticket|invite|passphrase|(^|_)(secret(?!_choice)|auth|pin|address|ip|room_code)(_|$)|邀请码|口令|密码|凭据')

	func ready() -> bool:
		if not ClassDB.class_exists('FateCollectionIdentity'): return false
		identity = ClassDB.instantiate('FateCollectionIdentity')
		return identity != null and identity.call('is_supported', str(Engine.get_version_info().hash))

	func clean(text:String) -> String:
		if not sanitized.has(text):
			var unsafe := text.is_absolute_path() or text.begins_with('../') or text.begins_with('..\\') or sensitive.search(text) != null
			sanitized[text] = '[filtered]' if unsafe else text
		return sanitized[text]

	## 先登记再展开，循环引用与深层嵌套都不会递归遍历。
	func capture(source:Dictionary, maintenance:Callable = Callable()) -> Dictionary:
		var roots := {}
		for key in source: roots[key] = encode(source[key])
		var objects := []
		while objects.size() < values.size():
			if objects.size() % 256 == 0 and maintenance.is_valid(): maintenance.call()
			objects.append(describe(values[objects.size()]))
		return {'available':true, 'roots':roots, 'objects':objects, 'omitted_types':omitted_types}

	func encode(value):
		match typeof(value):
			TYPE_NIL, TYPE_BOOL: return value
			TYPE_INT: return str(value) if value > 9007199254740991 or value < -9007199254740991 else value
			TYPE_FLOAT: return value if is_finite(value) else str(value)
			TYPE_STRING, TYPE_STRING_NAME: return clean(str(value))
			TYPE_CALLABLE: return {'method':clean(str(value.get_method()))}
			TYPE_OBJECT:
				if not is_instance_valid(value) or value is SessionContext or value is SessionToken: return null
				if value is WeakRef: return encode(value.get_ref())
				var id:int = value.get_instance_id()
				if not instances.has(id):
					instances[id] = values.size()
					values.append(value)
				return {'ref':instances[id]}
			TYPE_ARRAY, TYPE_DICTIONARY:
				var key:int = identity.call('candidate_key', value)
				var bucket:Array = containers.get(key, [])
				for index in bucket:
					if is_same(value, values[index]): return {'ref':index}
				bucket.append(values.size())
				containers[key] = bucket
				values.append(value)
				return {'ref':values.size() - 1}
		return omit(type_string(typeof(value)))

	func omit(kind:String) -> Dictionary:
		omitted_types[kind] = omitted_types.get(kind, 0) + 1
		return {'omitted':kind}

	func describe(value) -> Dictionary:
		if value is Array:
			var items := []
			for item in value: items.append(encode(item))
			return {'type':'Array', 'items':items}
		if value is Dictionary:
			var entries := []
			var fields := {}
			var player := false
			for candidate in GameData.player_data_library.values():
				if is_same(value, candidate):
					player = true
					break
			for key in value:
				if player:
					if key in Schema.PLAYER_FIELDS: fields[key] = encode(value[key])
				elif not (key is String or key is StringName) or clean(str(key)) == key:
					entries.append([encode(key), encode(value[key])])
			return {'type':'PlayerData', 'fields':fields} if player else {'type':'Dictionary', 'entries':entries}
		if value is EffectCheckpoint:
			return {'type':'EffectCheckpoint', 'root':encode(value.root), 'members':encode(value.members),
				'parents':encode(value.member_parents), 'settled':value.settled, 'parent_conflict':value.parent_conflict}
		if value is Types.GuardContinuation:
			return {'type':'GuardContinuation', 'origin':encode(value.origin), 'continuation':encode(value.continuation)}
		if value is Types.PaymentSubject: return {'type':'PaymentSubject', 'data':encode(value.data)}
		var owner := Schema.object_type(value)
		if owner.is_empty(): return omit(value.get_class())
		var fields := {}
		if value is BaseFunc: fields.operation = clean(str(value._name))
		for pair in Schema.object_fields(value):
			var field:String = pair[0].get_slice('.', 1)
			if not field.ends_with('_img'): fields[field] = encode(pair[1])
		return {'type':owner, 'fields':fields}
