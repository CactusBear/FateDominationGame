extends RefCounted

## 一个实例对应一次只读快照。脚本常量由 Godot 进程加载，更新脚本后在新进程取快照。
const Maker = preload("res://json_maker/json_maker.gd")
const Definitions = preload("res://scripts/ai_card/definitions.gd")
const ACTIONS = {
	"使用卡牌": "例：发动未打出技能牌的阶段能力属于使用。打出也属于使用，纯被动强制发动除外。",
	"打出卡牌": "例：PlayAttack 检查出牌条件、禁令和费用，记 play，触发 PLAYED_CARD 并结算词条。",
	"加入攻击": "例：AddAttack 直接激活加入组合，默认免费，不占常规上限。记 add_to_attack，不触发 PLAYED_CARD 或打出词条。"
}
var maker = Maker.new()
var _library := {}
var _versions := {}
var _enums := {}
var _operations := {}

const Paths = preload("res://scripts/ai_card/resource_paths.gd")

static func isolated() -> bool:
	var args := OS.get_cmdline_user_args()
	return args.has("--ai-card-baseline") and args.has("--ai-card-isolated")

static func configure_library(editor:Maker) -> void:
	if not isolated(): return
	var sandbox := Paths.authoring_root().path_join("sandbox")
	for root in editor.file_kinds():
		var local := sandbox.path_join(str(editor.kind_spec(root.id).root))
		editor.schema.export_overrides[root.id] = {"root":local}

func _init() -> void:
	configure_library(maker)
	var library_hashes := {}
	for root in file_kinds():
		var rows := []
		for file in files(maker, root.id):
			var text := FileAccess.get_file_as_string(file.path)
			library_hashes[file.path] = text.sha256_text()
			var data = JSON.parse_string(text)
			if data is Dictionary:
				rows.append(data)
		_library[root.id] = rows
	_collect_rules()
	var conventions := (RuleConventions as Script).get_script_constant_map()
	var sources := [Maker.ALL_OPS_PATH, "res://scripts/system/global/board_power_query.gd", "res://scripts/system/time_points.gd", "res://scripts/system/global/rule_conventions.gd"]
	for file in maker.ops.op_files(): sources.append(Maker.OPS_DIR + file)
	var rules := [maker.types, maker.time_points, conventions, _operations, ACTIONS]
	for path in sources:
		if FileAccess.file_exists(path): rules.append(FileAccess.get_sha256(path))
	_versions = {"rules": JSON.stringify(rules).sha256_text(), "library": JSON.stringify(library_hashes).sha256_text()}

func versions() -> Dictionary:
	return _versions.duplicate()

static func data_root() -> String:
	if isolated(): return Paths.authoring_root().path_join("sandbox/data")
	return ProjectSettings.globalize_path(LoadHelper.resolve_path("data"))

func file_kinds() -> Array:
	return maker.file_kinds() + Definitions.KINDS.values().duplicate(true)

func kind_spec(kind:String) -> Dictionary:
	return Definitions.KINDS[kind].duplicate() if Definitions.KINDS.has(kind) else maker.kind_spec(kind)

static func files(editor:Maker, kind:String) -> Array:
	if Definitions.KINDS.has(kind): return Definitions.files(data_root(), kind)
	return editor.list_files(kind)

func _collect_rules() -> void:
	var kinds:Array = maker.types.get("kind_choices", {}).keys()
	kinds.append_array(["servant_class", "magic_source", "keyword", "phase_name", "phase_mids", "action_requirement", "payment_purpose", "tag_type", "builtin_effect_name", "location_target_slot", "zoom_kind", "log_type", "initial_zone"])
	for op in maker.operations:
		if op.hidden or not op.registered:
			continue
		var name:String = op.func_name
		var row:Dictionary = op.duplicate(true)
		row.returns = maker.result_of(name)
		row.deferred = AllOperations.TABLE.get(name, {}).get("deferred", [])
		row.event_root_only = maker.block_spec(name).get("event_root_only", false)
		row.power_query = maker.is_power_query_op(name)
		row.params = []
		for i in op.params.size():
			var p:Dictionary = op.params[i].duplicate(true)
			if maker.ops.is_internal_param(p): continue
			p.index = i
			p.kind = maker.param_kind(name, p.name)
			p.accept = maker.param_accept(name, p.name, p.type)
			if p.kind != "" and not kinds.has(p.kind): kinds.append(p.kind)
			row.params.append(p)
		_operations[name] = row
	for kind in kinds:
		var choices:Array = maker.kind_choices(kind)
		if not choices.is_empty(): _enums[kind] = choices
	_enums.attributes = maker.attributes

## 空宿主表示独立文件。路径不带数组下标，实际子牌由调用方精确定位。
func slots(host:String) -> Dictionary:
	return schema_slots(maker.schema, host)

static func schema_slots(schema:JsonMakerSchemaRegistry, host:String) -> Dictionary:
	var result := {}
	if host == "":
		for root in schema.file_kinds(): result[root.id] = []
		for kind in Definitions.KINDS: result[kind] = []
	elif schema.file_kinds().any(func(root): return root.id == host):
		var spec:Dictionary = schema.kind_spec(host)
		for group in [spec] + spec.get("groups", []):
			for slot in group.get("lists", []):
				var kind:String = slot.get("inline_item", slot.item)
				if schema.types.kinds.has(kind):
					result[kind] = [group.key, slot.key] if group.has("key") else [slot.key]
	return result

func query(kind:String, host := "", position := "funcs", nested := false, operation := "") -> Dictionary:
	var missing := {"status":"unknown", "versions":versions(), "kind":kind, "host":host, "position":position}
	var paths := slots(host)
	if not paths.has(kind): return missing
	if Definitions.KINDS.has(kind):
		if operation != "" or nested or position != "funcs": return missing
		return Definitions.query(maker, data_root(), kind, _library, versions())
	var effect:Dictionary = maker.item_spec("effect").duplicate(true)
	effect.blocks = effect.blocks.filter(func(b): return not b.has("only_kinds") or kind in b.only_kinds)
	if not effect.blocks.any(func(b): return b.key == position) and position not in ["option", "requirement"]:
		return missing
	var power := position == "power_query"
	var allowed := {}
	for name in _operations:
		var op:Dictionary = _operations[name]
		if operation != "" and name != operation: continue
		if power and not op.power_query: continue
		if not power and op.power_only: continue
		if op.event_root_only and (kind != "event" or nested): continue
		allowed[name] = op
	if allowed.is_empty(): return missing
	var examples := _examples(host if host != "" else kind, paths[kind], position, nested, allowed)
	return {"status":"ok", "versions":versions(), "kind":kind, "host":host, "path":paths[kind],
		"position":position, "nested":nested, "schema":maker.kind_spec(kind),
		"template":maker.blank(kind) if host == "" else maker.blank_required(kind),
		"items":{"effect":effect, "option":maker.item_spec("option"), "requirement":maker.item_spec("requirement")},
		"operations":allowed, "time_points":maker.time_points, "enums":_enums, "actions":ACTIONS,
		"examples":examples, "example_status":"unknown" if examples.is_empty() else "historical"}.duplicate(true)

func _examples(root:String, path:Array, position:String, nested:bool, allowed:Dictionary) -> Array:
	var out := []
	for source in _library[root]:
		var values = [source] if path.is_empty() else source
		for key in path:
			values = values.get(key, []) if values is Dictionary else []
		if not values is Array: continue
		for card in values:
			if not card is Dictionary: continue
			for effect in card.get("effects", []) if card.get("effects") is Array else []:
				if not effect is Dictionary: continue
				var blocks := _steps(effect, position)
				if not blocks.any(func(step): return step is Dictionary and (_contains(step.get("parameters"), allowed) if nested else allowed.has(step.get("func_name")))): continue
				out.append({"source":source.get(maker.kind_spec(root).identity), "effect":effect})
				if out.size() == 2: return out
				break
	return out

func _steps(effect:Dictionary, position:String) -> Array:
	if position not in ["option", "requirement"]:
		return effect[position] if effect.get(position) is Array else []
	var steps := []
	for option in effect.get("options", []) if effect.get("options") is Array else []:
		if not option is Dictionary: continue
		var containers = [option] if position == "option" else option.get("activation_requirements")
		if not containers is Array: continue
		for container in containers:
			if container is Dictionary and container.get("funcs") is Array:
				steps.append_array(container.funcs)
	return steps

func _contains(value, allowed:Dictionary) -> bool:
	if value is Dictionary:
		if allowed.has(value.get("func_name")): return true
		value = value.values()
	if value is Array:
		for child in value:
			if _contains(child, allowed): return true
	return false
