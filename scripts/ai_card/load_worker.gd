extends Node

## 由 load_check 启动。只在此进程内使用真实加载器产生的临时对象。
const Paths = preload("res://scripts/ai_card/resource_paths.gd")
const GameLoader = preload("res://scripts/system/global/load_game.gd")
var _schema := JsonMakerSchemaRegistry.new()
var _report := {"ok":false, "status":"unknown", "results":[], "diagnostics":[]}
var _row:Dictionary
var _root:String
var _pool:Array = []

func _ready() -> void:
	_run()
	get_tree().quit()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or args[0] != "--ai-card-baseline" or args[1] != "--load-check": return
	if args[2].length() != 32 or not args[2].is_valid_hex_number(false): return
	run_isolated(OS.get_temp_dir().path_join("fate_load_" + args[2]))

## 一次性 MCP 进程已经隔离。复用该进程时仍按同一清单加载，并恢复其路径和牌池。
func run_isolated(root:String) -> void:
	var previous_root := LoadHelper.session_data_dir
	var previous_pool = LoadAttack._attack_datas
	_root = root
	_load_staged()
	LoadAttack._attack_datas = previous_pool
	LoadHelper.session_data_dir = previous_root

func _load_staged() -> void:
	var input := Paths.resolve(_root, "input.json")
	if input == "" or not FileAccess.file_exists(input): return
	var request = JSON.parse_string(FileAccess.get_file_as_string(input))
	if not request is Dictionary or not request.get("cards") is Array: return
	_schema.load_types()
	_report.id = request.id
	LoadHelper.session_data_dir = _root
	for entry in request.cards:
		var folder := _folder(entry.id)
		if DirAccess.make_dir_recursive_absolute(folder) != OK: return
		if entry.kind == "attack":
			var attack:Dictionary = entry.card.duplicate(true)
			attack["_dir_path"] = folder
			_pool.append(attack)
	# 保留候选顺序，避免临时目录遍历顺序改变同属性威力的选择。
	LoadAttack._attack_datas = _pool.duplicate(true)
	for entry in request.cards:
		_row = {"id":entry.id, "kind":entry.kind, "status":"incomplete", "checked":0, "diagnostics":[]}
		_report.results.append(_row)
		var folder := _folder(entry.id)
		var data:Dictionary = entry.card.duplicate(true)
		var loaded = _build(data, entry.kind, folder)
		if loaded == null:
			_issue("load_rejected", [], "成功加载", entry.kind)
		elif not _compare(entry.card, loaded, entry.kind, [], folder):
			_issue("incomplete_result", [], "完整核对", "比较中断")
		_row.status = _status(_row.diagnostics)
	_report.status = _status(_report.diagnostics)
	_report.ok = _report.status == "passed"
	_report["structurally_complete"] = _report.status != "failed"
	var output := Paths.resolve(_root, "result.json")
	if output == "": return
	var file := FileAccess.open(output, FileAccess.WRITE)
	if file: file.store_string(JSON.stringify(_report, "", false, true))

func _folder(id:String) -> String:
	return _root.path_join(id.sha256_text())

func _status(items:Array) -> String:
	if items.any(func(d): return d.severity == "error"): return "failed"
	return "passed" if items.is_empty() else "unknown"

func _issue(code:String, path:Array, expected, actual, severity := "error") -> void:
	var item := {"stage":"load", "code":code, "path":path, "candidate_id":_row.id,
		"expected":expected, "actual":actual, "severity":severity,
		"suggestion":"核对该项声明及依赖后重新加载" if severity == "error" else "在实际对局中核实动态内容或补齐资源"}
	_row.diagnostics.append(item)
	_report.diagnostics.append(item)

func _problem(problem:Dictionary) -> void:
	_issue("native_loader_problem", [], "引擎接受声明", str(problem.get("reason", problem.get("message", "加载器拒绝"))))

func _build(data:Dictionary, kind:String, folder:String):
	match kind:
		"attack":
			data["_dir_path"] = folder
			return LoadAttack._create_attack(data, null, _problem)
		"event": return LoadEvent.build_event(data, folder, null, _problem)
		"situation": return LoadSituation.build_situation(data, folder, null, _problem)
		"command_spell":
			if data.has("card_img") and data.card_img != "" and Paths.resolve(folder, data.card_img) == "": return null
			return LoadCommandSpell.build_command_spell(data, folder, null, _problem)
		"master", "servant":
			var file := FileAccess.open(folder.path_join("candidate.json"), FileAccess.WRITE)
			if not file or not file.store_string(JSON.stringify(data, "", false, true)): return null
			file.close()
			var game := GameLoader.new()
			var model = game.load_master_file(folder, "candidate.json", _problem) if kind == "master" else game.load_servant_file(folder, "candidate.json", _problem)
			game.free()
			return model
	return null

func _equal(path:Array, expected, actual, code := "load_field_mismatch") -> void:
	if not JsonCodecEncoder.same(expected, actual): _issue(code, path, expected, actual)

func _number(value):
	if value is BaseNumber: return value.number
	if value is Dictionary and value.has("number"): return value.number
	return value

func _compare(data:Dictionary, model, kind:String, path:Array, folder:String) -> bool:
	var spec := _schema.kind_spec(kind)
	if spec.is_empty() or model == null: return false
	_equal(path + [spec.identity], data.get(spec.identity), model._name, "load_order_mismatch")
	for key in ["cost", "power", "score", "magic", "buff_level"]:
		if data.has(key): _equal(path + [key], _number(data[key]), _number(model.get("_" + key)))
	if kind == "buff":
		_equal(path + ["related_effect_names"], data.get("related_effect_names", []), model._related_effect_names)
		_equal(path + ["is_active"], data.is_active, model._is_active)
	if kind == "thing":
		_equal(path + ["relate_buff"], data.get("relate_buff", ""), "" if model._relate_buff == null else model._relate_buff._name)
	if kind == "upgrade_skill" or kind == "skill":
		_equal(path + ["is_awakened"], data.get("is_awakened", kind != "upgrade_skill"), model._is_awakened)
	for field in spec.get("fields", []):
		if field.get("control") != "image" or not data.has(field.key) or data[field.key] == "": continue
		var prop := "_" + str(field.key)
		if field.key in ["skill_card_img", "attack_card_img"]: prop = "_card_img"
		var expected := Paths.resolve(folder, data[field.key])
		var actual = model.get(prop)
		if expected == "": _issue("invalid_image", path + [field.key], "安全相对路径", data[field.key])
		elif actual != expected and not (kind == "command_spell" and actual == "" and not FileAccess.file_exists(expected)):
			_issue("image_mismatch", path + [field.key], data[field.key], str(actual).get_file())
		elif not FileAccess.file_exists(expected):
			_issue("image_unverified", path + [field.key], data[field.key], "未提供图片", "unknown")
	if not _effects(data.get("effects", []), model._effects, path + ["effects"]): return false
	if kind in ["master", "servant"]:
		for group in spec.get("groups", []):
			for slot in group.get("lists", []):
				var child:String = slot.get("inline_item", slot.item)
				if not _schema.types.kinds.has(child): continue
				var children:Array = data.get(group.key, {}).get(slot.key, [])
				if not _children(children, model._specials.get(slot.key, []), child, path + [group.key, slot.key], folder): return false
	if kind == "master":
		if not _children(data.get("upgrade_skill", []), model._upgrade_skill, "upgrade_skill", path + ["upgrade_skill"], folder): return false
		if not _children(data.get("other_master_things", []), model._other_things, "thing", path + ["other_master_things"], folder): return false
	_row.checked += 1
	return true

func _children(items:Array, loaded:Array, kind:String, path:Array, folder:String) -> bool:
	var index := 0
	for i in items.size():
		var data = items[i]
		var base := folder
		if kind == "attack" and data is String:
			var definition := LoadAttack.resolve_definition(data, _pool)
			if definition.is_empty():
				_issue("load_order_mismatch", path + [i], data, "未解析")
				index += 1
				continue
			data = definition
			base = definition._dir_path
		var count := LoadHelper.thing_count(data) if kind == "thing" else 1
		for copy in count:
			if index < loaded.size() and not _compare(data, loaded[index], kind, path + [i], base): return false
			index += 1
	_equal(path, index, loaded.size(), "load_count_mismatch")
	return true

func _effects(items:Array, loaded:Array, path:Array) -> bool:
	_equal(path, items.size(), loaded.size(), "load_count_mismatch")
	for i in mini(items.size(), loaded.size()):
		var effect:Dictionary = items[i]
		var actual = loaded[i]
		var at := path + [i]
		_equal(at + ["effect_name"], effect.effect_name, actual._name)
		for key in ["priority", "is_pure_passive", "is_residue", "once_per_game", "is_manual", "max_choices", "max_total_uses", "reset_counts_each_round", "consumes_source_resource"]:
			if effect.has(key): _equal(at + [key], effect[key], actual.get("_" + key))
		_equal(at + ["time_points"], effect.time_points, actual._time_points)
		_equal(at + ["effect_numbers"], effect.effect_numbers.map(_number), actual._using_numbers.map(_number))
		if effect.has("cost"): _equal(at + ["cost"], _number(effect.cost), _number(actual._cost))
		_equal(at + ["power_query"], effect.get("power_query", []), actual._power_query)
		_steps(effect.get("funcs", []), actual._funcs, at + ["funcs"])
		var options:Array = effect.get("options", [])
		_equal(at + ["options"], options.size(), actual._options.size(), "load_count_mismatch")
		for j in mini(options.size(), actual._options.size()):
			var opt_path := at + ["options", j]
			var loaded_option:Dictionary = actual._options[j]
			for key in ["shown_option_name", "max_uses", "quantity_range", "allow_cancel", "tags"]:
				if options[j].has(key): _equal(opt_path + [key], options[j][key], loaded_option.get(key))
			_steps(options[j].get("funcs", []), loaded_option.funcs, opt_path + ["funcs"])
			var requirements:Array = options[j].get("activation_requirements", [])
			var accepted:Array = loaded_option.get("activation_requirements", [])
			_equal(opt_path + ["activation_requirements"], requirements.size(), accepted.size(), "load_count_mismatch")
			for k in mini(requirements.size(), accepted.size()):
				_steps(requirements[k].get("funcs", []), accepted[k].funcs, opt_path + ["activation_requirements", k, "funcs"])
	return true

func _steps(items:Array, loaded:Array, path:Array) -> void:
	_equal(path, items.map(func(s):return s.func_name), loaded.map(func(s):return s._name), "load_order_mismatch")
	var area_slots := {}
	for i in mini(items.size(), loaded.size()):
		var name:String = items[i].func_name
		var params:Array = items[i].get("parameters", []).duplicate(true)
		var area := LoadHelper.MapReferences.comparison(items[i], area_slots)
		if area >= 0: params[area] = LoadHelper.MapReferences.area_key(params[area])
		_equal(path + [i, "parameters"], params, loaded[i]._parameters)
		_equal(path + [i, "condition"], items[i].get("condition"), loaded[i]._condition)
		_equal(path + [i, "var_index"], items[i].get("var_index", -1), loaded[i]._var_index)
		if not AllOperations.TABLE.get(name, {}).get("deferred", []).is_empty():
			_issue("deferred_execution", path + [i], "实际执行", name, "unknown")
