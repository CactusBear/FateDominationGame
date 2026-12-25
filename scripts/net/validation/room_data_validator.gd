class_name RoomDataValidator
extends RefCounted

var errors: Array = []
var selected_mode:Dictionary = {}
var max_json_depth: int = 128
var max_file_bytes: int = 64 * 1024 * 1024
## 本机执行预算；只并行独立文件I/O、哈希及纯JSON解析。
var file_worker_count:int = 20
## 可选本机观测；累计文件 CPU/I/O 时间不等于并行墙钟，不保存内容。
var profile_enabled:bool = false
var performance:Dictionary = {}

## JSON 只定义一种数字类型；只转换已经证明为预算内整数的大小字段。
func parse_manifest(text: String):
	var parsed := JSON.new()
	if parsed.parse(text) != OK or not parsed.data is Array:
		return null
	for item in parsed.data:
		if not item is Dictionary:
			return null
		var size = item.get("size")
		if not (size is int or size is float) or not is_finite(float(size)) or size < 0 or size > max_file_bytes or floor(float(size)) != float(size):
			return null
		item.size = int(size)
	return parsed.data

func validate(directory: String, files: Array, mode_id: String = "standard", player_count: int = 0, restore_choice: Dictionary = {}) -> bool:
	errors.clear()
	selected_mode = {}
	performance.clear()
	var started_usec:int = Time.get_ticks_usec() if profile_enabled else 0
	if file_worker_count <= 0:
		errors.append("文件校验线程预算必须大于零")
		return false
	var assembler = preload("res://scripts/net/content/room_data_assembler.gd").new()
	if not assembler.validate(files, max_file_bytes):
		errors.append(assembler.error)
		return false
	var selected:Array = files.duplicate(true)
	var results:Array = []
	results.resize(selected.size())
	if file_worker_count == 1 or selected.size() <= 1:
		for index in range(selected.size()): results[index] = _read_file_result(directory, selected[index])
	else:
		var lock := Mutex.new()
		var task:int = WorkerThreadPool.add_group_task(_read_group_file.bind(directory, selected, results, lock), selected.size(), mini(file_worker_count, selected.size()), false, "Room file validation")
		if task < 0:
			errors.append("无法创建文件校验任务")
			return false
		WorkerThreadPool.wait_for_group_task_completion(task)
	# 线程任务不访问全局规则对象；引用检查与错误汇总保持原顺序。
	var references_usec:int = Time.get_ticks_usec() if profile_enabled else 0
	var documents := {}
	var jsons := {}
	if profile_enabled:
		performance = {"file_phase_wall_usec":references_usec-started_usec,"read_sum_usec":0,"hash_sum_usec":0,"json_sum_usec":0}
	for index in range(selected.size()):
		var result:Dictionary = results[index]
		if profile_enabled:
			for key in ["read_sum_usec","hash_sum_usec","json_sum_usec"]: performance[key] += result.get(key,0)
		if not result.error.is_empty(): errors.append(result.error)
		elif result.document != null:
			documents[selected[index].path] = result.document
			if not restore_choice.is_empty(): jsons[selected[index].path] = result.bytes
			check_value(result.document, selected[index].path)
	if errors.is_empty():
		var resolved: Dictionary
		if not restore_choice.is_empty() and mode_id == "standard" and not documents.has("game_modes/standard.json"):
			resolved = _legacy_mode(jsons, restore_choice, player_count)
		else:
			resolved = preload("res://scripts/system/match_mode_definition.gd").resolve(documents, mode_id, player_count)
		if resolved.ok: selected_mode = resolved
		else: errors.append(resolved.error)
	if profile_enabled: performance.references_wall_usec = Time.get_ticks_usec() - references_usec
	return errors.is_empty()

# 仅恢复固定副本时使用旧档判定。以原局席位数锁定人数，不从当前目录补模式文件。
static func _legacy_mode(jsons: Dictionary, choice: Dictionary, count: int) -> Dictionary:
	const Header = preload("res://scripts/match/match_archive_header.gd")
	if choice.get("mode") != "standard": return {"ok":false,"error":"旧档必须能唯一确定原版模式"}
	var identity := Header.resolve_mode(jsons, choice.mode, choice.selection, count, {}, true) \
		if choice.get("selection") is String else Header.resolve({}, jsons)
	if not identity.ok: return identity
	var expected: Dictionary = identity.value.duplicate()
	if not choice.has("selection"): expected.erase("selection")
	if count < 1 or choice != expected:
		return {"ok":false,"error":"旧档人数或模式无效"}
	return {"ok":true,"mode":{"id":identity.value.mode,"selection":identity.value.selection,
		"card_pool":"all","players":{"min":count,"max":count}}}

func _read_group_file(index:int, directory:String, files:Array, results:Array, lock:Mutex) -> void:
	var result:Dictionary = _read_file_result(directory, files[index])
	lock.lock()
	results[index] = result
	lock.unlock()

func _read_file_result(directory:String, item:Dictionary) -> Dictionary:
	var rejected:Dictionary = {"error":"批准文件校验失败：" + item.path, "document":null}
	var started_usec:int = Time.get_ticks_usec() if profile_enabled else 0
	var file := FileAccess.open(directory.path_join(item.path), FileAccess.READ)
	if file == null: return rejected
	if file.get_length() != item.size:
		file.close()
		return rejected
	var content:PackedByteArray = file.get_buffer(item.size)
	var read_error:Error = file.get_error()
	file.close()
	var hash_usec:int = Time.get_ticks_usec() if profile_enabled else 0
	if read_error != OK or content.size() != item.size or preload("res://scripts/net/content/content_cache.gd").digest(content) != item.hash: return rejected
	var json_usec:int = Time.get_ticks_usec() if profile_enabled else 0
	var result:Dictionary = {"error":"", "document":null}
	if profile_enabled:
		result.read_sum_usec = hash_usec - started_usec
		result.hash_sum_usec = json_usec - hash_usec
		result.json_sum_usec = 0
	if item.path.get_extension().to_lower() != "json": return result
	var parsed := JSON.new()
	if parsed.parse(content.get_string_from_utf8()) != OK:
		return {"error":"JSON 解析失败：%s:%d %s" % [item.path, parsed.get_error_line(), parsed.get_error_message()], "document":null}
	if not (parsed.data is Dictionary or parsed.data is Array):
		return {"error":"JSON 根节点不是对象或数组：" + item.path, "document":null}
	result.document = parsed.data
	result.bytes = content
	if profile_enabled: result.json_sum_usec = Time.get_ticks_usec() - json_usec
	return result

## 只检验可执行操作引用，不把普通字符串或角色名字推断为依赖。
func check_value(value, source: String, depth: int = 0, query_scope: bool = false, effect_name: String = "") -> bool:
	if depth > max_json_depth:
		errors.append("JSON 嵌套超过校验预算：" + source)
		return false
	var valid := true
	if value is Dictionary:
		var scope_effect: String = str(value.effect_name) if value.get("effect_name") is String else effect_name
		if value.has("func_name"):
			var supported: bool = value.func_name is String
			if supported:
				supported = BoardPowerQuery.supports_descriptor(value.func_name) if query_scope else AllOperations.TABLE.has(value.func_name)
			if not supported:
				#提示带上效果名与操作名（共享描述层的文案），内容仍由本校验整份拒绝。
				var detail:Dictionary = {
					"effect":scope_effect,
					"operation":str(value.func_name),
					"reason":"威力计算里的这个操作不认识" if query_scope else "游戏不认识这个操作"
				}
				errors.append("未登记的操作：%s %s" % [source, EffectDescriptorCheck.problem_text(EffectDescriptorCheck.card_problem("", detail))])
				valid = false
		for key in value:
			if not check_value(value[key], source, depth + 1, query_scope or key is String and key == "power_query", scope_effect):
				valid = false
	elif value is Array:
		for item in value:
			if not check_value(item, source, depth + 1, query_scope, effect_name):
				valid = false
	return valid
