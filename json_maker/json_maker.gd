class_name JsonMaker
extends RefCounted

## JSON 编辑器核心顶层门面：组合 schema / ops / catalog / exporter / validator 四个子模块，
## 保持既有对外 API 100% 兼容，并承接新手教程数据加载与步骤判定引擎。

const TYPES_PATH := JsonMakerSchemaRegistry.TYPES_PATH
const OPS_DIR := JsonMakerReflectionOps.OPS_DIR
const IMAGE_EXTS := JsonMakerExportPackager.IMAGE_EXTS
const EXPORT_CFG := JsonMakerSchemaRegistry.EXPORT_CFG
const EXPORT_KEYS := JsonMakerSchemaRegistry.EXPORT_KEYS
const ZIP_LAYOUTS := JsonMakerSchemaRegistry.ZIP_LAYOUTS
const ALL_OPS_PATH := JsonMakerReflectionOps.ALL_OPS_PATH
const UNREGISTERED := JsonMakerReflectionOps.UNREGISTERED
const TUTORIAL_DIR := "res://json_maker/tutorials"

var schema:JsonMakerSchemaRegistry
var ops:JsonMakerReflectionOps
var catalog:JsonMakerReflectionCatalog
var exporter:JsonMakerExportPackager
var validator:JsonMakerCardValidator

var types:Dictionary:
	get:
		return schema.types
var operations:Array:
	get:
		return ops.operations
var time_points:Array:
	get:
		return catalog.time_points
var attributes:Array:
	get:
		return catalog.attributes
var player_keys:Array:
	get:
		return catalog.player_keys
var player_key_types:Dictionary:
	get:
		return catalog.player_key_types
var export_overrides:Dictionary:
	get:
		return schema.export_overrides
	set(v):
		schema.export_overrides = v
var issues:Array = []


func _init() -> void:
	schema = JsonMakerSchemaRegistry.new()
	ops = JsonMakerReflectionOps.new(self)
	catalog = JsonMakerReflectionCatalog.new(self)
	exporter = JsonMakerExportPackager.new(self)
	validator = JsonMakerCardValidator.new(self)
	load_catalog()


func load_catalog() -> void:
	schema.load_types()
	schema.load_export_settings()
	ops.load_operations()
	catalog.load_all()
	validator.invalidate_identity_index()


func reload_catalog() -> void:
	load_catalog()


func catalog_signature() -> String:
	return ops.catalog_signature()


# =============== Schema & 模板 ===============

func kind_spec(kind_id:String) -> Dictionary: return schema.kind_spec(kind_id)
func item_spec(item_id:String) -> Dictionary: return schema.item_spec(item_id)
func file_kinds() -> Array: return schema.file_kinds()
func blank(kind_id:String) -> Dictionary: return schema.blank(kind_id)
func blank_required(item_id:String) -> Dictionary: return schema.blank_required(item_id)
func default_zoom_for(spec:Dictionary, field_key:String) -> String: return schema.default_zoom_for(spec, field_key)
func custom_card_kind(type_id:String) -> String: return schema.custom_card_kind(type_id)
func custom_cards(value, out:Array = []) -> Array: return schema.custom_cards(value, ops, out)
func export_spec(item_id:String) -> Dictionary: return schema.export_spec(item_id)
func export_fields(item_id:String) -> Dictionary: return schema.export_fields(item_id)
func export_kinds() -> Array: return schema.export_kinds()
func set_export(item_id:String, key:String, value) -> void: schema.set_export(item_id, key, value)
func set_export_image(item_id:String, field_key:String, pattern) -> void: schema.set_export_image(item_id, field_key, pattern)
func reset_export(item_id:String) -> void: schema.reset_export(item_id)
func global_export(key:String, fallback): return schema.global_export(key, fallback)
func load_export_settings(cfg_path := EXPORT_CFG) -> void: schema.load_export_settings(cfg_path)
func save_export_settings(cfg_path := EXPORT_CFG) -> bool: return schema.save_export_settings(cfg_path)


# =============== 校验与联机预检 ===============

func validate(data, kind_id:String, source_path:String = "") -> Array:
	if kind_id == "map":
		var result := preload("res://scripts/system/map_definition.gd").validate(data, source_path if not source_path.is_empty() else "地图")
		issues = [] if result.ok else [result.error]
		return issues
	if kind_id == "ruleset":
		var result := preload("res://scripts/system/global/initial_match_resources.gd").validate_definition(data, source_path if not source_path.is_empty() else "规则集")
		issues = [] if result.ok else [result.error]
		return issues
	if kind_id == "game_mode":
		issues = _validate_game_mode_shape(data, source_path if not source_path.is_empty() else "对局模式")
		return issues
	issues = validator.validate(data, kind_id, source_path)
	return issues


func _validate_game_mode_shape(data, label: String) -> Array:
	if not data is Dictionary: return [label + ": 对局模式必须为对象"]
	if data.get("version") != 1: return [label + ".version: 版本必须为 1"]
	var mid = data.get("id")
	if not mid is String or not mid.is_valid_identifier(): return [label + ".id: 模式标识无效"]
	var mname = data.get("name")
	if not mname is String or mname.strip_edges().is_empty(): return [label + ".name: 显示名称不能为空"]
	for k in ["map", "ruleset", "selection", "card_pool"]:
		var v = data.get(k)
		if not v is String or not v.is_valid_identifier(): return [label + "." + k + ": 引用标识无效"]
	var p = data.get("players")
	if not p is Dictionary or not (p.get("min") is int or p.get("min") is float) or not (p.get("max") is int or p.get("max") is float) or int(p.min) < 1 or int(p.min) > int(p.max):
		return [label + ".players: 人数范围无效"]
	if not data.get("area_roles") is Dictionary: return [label + ".area_roles: 需要战区角色表"]
	return []


func validate_detailed(data, kind_id:String, source_path:String = "") -> Dictionary:
	var res := validator.validate_detailed(data, kind_id, source_path)
	issues = res.errors
	return res


func warnings_of(data, kind_id:String, source_path:String = "") -> Array:
	return validator.warnings_of(data, kind_id, source_path)


func lobby_precheck(data, kind_id:String, source_path:String = "") -> Dictionary:
	return validator.lobby_precheck(data, kind_id, source_path)


func identity_conflicts(key:String, value:String, source_path:String, object_path:Array) -> Array:
	return validator.identity_conflicts(key, value, source_path, object_path)


func identity_issues(data, source_path:String = "") -> Array:
	return validator.identity_issues(data, source_path)


# =============== 读写、路径与图片导出 ===============

func list_files(kind_id:String) -> Array: return exporter.list_files(kind_id)
func read_json(path:String): return exporter.read_json(path)
func load_file(path:String) -> Dictionary:
	var d = exporter.read_json(path)
	if d == null:
		return {"ok": false, "error": "无法读取或解析 JSON：" + path}
	return {"ok": true, "data": d, "style": exporter.text_style(path)}
func format_json(data, style:Dictionary = {}) -> String: return exporter.export_text(data, style)
func export_text(data, style:Dictionary = {}) -> String: return exporter.export_text(data, style)
func text_style(path:String) -> Dictionary: return exporter.text_style(path)
func save_file(target:String, payload, kind:String, style:Dictionary = {}) -> Dictionary: return exporter.save_file(target, payload, kind, style)
func infer_pack(kind_id:String, json_path:String) -> String: return exporter.infer_pack(kind_id, json_path)
func suggest_path(kind_id:String, data:Dictionary, pack_override:String = "") -> String: return exporter.suggest_path(kind_id, data, pack_override)
func folder_for(kind_id:String, data:Dictionary, pack_override:String = "") -> String: return exporter.folder_for(kind_id, data, pack_override)
func fill_pattern(pattern:String, values:Dictionary) -> String: return exporter.fill_pattern(pattern, values)
func serial_for(root:String, identity:String, digits:int) -> String: return exporter.serial_for(root, identity, digits)
func place_images(data, kind_id:String, folder:String, from_folder:String, _original = null) -> Dictionary: return exporter.place_images(data, kind_id, folder, from_folder)
func images_of(data, kind_id:String) -> Array: return exporter.images_of(data, kind_id)
func card_files(data, kind_id:String, json_path:String) -> Array: return exporter.card_files(data, kind_id, json_path)
func zip_files(files:Array, zip_path:String, base:String) -> Dictionary: return exporter.zip_files(files, zip_path, base)
func zip_base(kind_id:String, json_path:String) -> String: return exporter.zip_base(kind_id, json_path)
func images_near(path:String) -> Array: return exporter.images_near(path)
func copy_image(source:String, folder:String, slot_tag:String = "") -> Dictionary: return exporter.copy_image(source, folder, slot_tag)


# =============== 操作反射与动态候选 ===============

func param_shown(name:String) -> String: return ops.param_shown(name)
func block_spec(func_name:String) -> Dictionary: return ops.block_spec(func_name)
func categories() -> Array: return ops.categories()
func category_of(category_shown:String) -> Dictionary: return ops.category_of(category_shown)
func container_params() -> Dictionary: return ops.container_params()
func option_params() -> Dictionary: return ops.option_params()
func param_kind(func_name:String, param_name:String) -> String: return ops.param_kind(func_name, param_name)
func param_accept(func_name:String, param_name:String, type_name:String) -> String: return ops.param_accept(func_name, param_name, type_name)
func result_of(func_name:String) -> String: return ops.result_of(func_name)
func has_result(func_name:String) -> bool: return ops.has_result(func_name)
func type_fits(accept:String, result:String) -> bool: return ops.type_fits(accept, result)
func operation_of(func_name:String) -> Dictionary: return ops.operation_of(func_name)
func visible_params(func_name:String) -> Array: return ops.visible_params(func_name)
func is_hidden_op(func_name:String) -> bool: return ops.is_hidden_op(func_name)
func is_power_only_op(func_name:String) -> bool: return ops.is_power_only_op(func_name)
func is_power_query_op(func_name:String) -> bool: return ops.is_power_query_op(func_name)
func say_of(func_name:String) -> String: return ops.say_of(func_name)
func help_of(func_name:String) -> String: return ops.help_of(func_name)

func kind_choices(kind:String) -> Array: return catalog.kind_choices(kind)
func kind_choice_groups(kind:String) -> Array: return catalog.kind_choice_groups(kind)
func card_back_groups() -> Array: return catalog.card_back_groups()
func used_value_groups(func_name:String, param_name:String) -> Array: return catalog.used_value_groups(func_name, param_name)
func internal_name_groups(data, source:String = "") -> Array: return catalog.internal_name_groups(data, source)
func library_name_groups() -> Array: return catalog.library_name_groups()
func object_property_groups(kind:String = "") -> Array: return catalog.object_property_groups(kind)
func object_writable_property_groups(kind:String = "") -> Array: return catalog.object_property_groups("object_writable_property" if kind == "" else kind)
func tag_type_groups() -> Array: return catalog.kind_choice_groups("tag_type")
func _whole_numbers(v): return catalog._whole_num(v)
func property_source_groups(kind:String) -> Array: return catalog.property_source_groups(kind)
func script_property_groups(scripts:Dictionary, want_types:Array = []) -> Array: return catalog.script_property_groups(scripts, want_types)
func player_key_groups(kind:String = "") -> Array: return catalog.player_key_groups(kind)
func value_source_groups(kind:String) -> Array: return catalog.value_source_groups(kind)
func time_point_shown(point_id:String) -> String: return catalog.time_point_shown(point_id)
func time_point_groups() -> Array: return catalog.time_point_groups()


# =============== 新手教程 ===============

func list_tutorials(folder := TUTORIAL_DIR) -> Array:
	var out:Array = []
	var dir := DirAccess.open(folder)
	if dir == null:
		return out
	for name in dir.get_files():
		if name.get_extension().to_lower() != "json":
			continue
		var file_path := folder.path_join(name)
		var loaded = read_json(file_path)
		if not loaded is Dictionary or not loaded.get("steps") is Array:
			continue
		out.append({"path": file_path, "title": str(loaded.get("title", name.get_basename())), "order": float(loaded.get("order", 0)), "data": loaded})
	out.sort_custom(func(a, b): return a.order < b.order if a.order != b.order else str(a.path) < str(b.path))
	return out


func tutorial_check(check:Dictionary, data, state:Dictionary) -> bool:
	var value = state if str(check.get("from", "data")) == "state" else data
	for part in check.get("path", []):
		value = _step_into(value, part)
	if check.has("counts"):
		if not value is Array:
			return false
		var counts := {}
		for item in value:
			if not item is String:
				return false
			counts[item] = counts.get(item, 0) + 1
		return counts.size() == check.counts.size() and value_has(counts, check.counts)
	if check.has("has"):
		return value_has(value, check.has)
	if bool(check.get("not_empty", false)):
		return not _is_blank(value)
	return value != null


func _step_into(value, part):
	if part is Dictionary:
		if value is Array:
			for item in value:
				if value_has(item, part):
					return item
		return null
	if value is Dictionary:
		return value.get(str(part))
	if value is Array and (part is int or part is float) and int(part) >= 0 and int(part) < value.size():
		return value[int(part)]
	return null


func value_has(actual, expected) -> bool:
	if expected is Dictionary:
		if not actual is Dictionary:
			return false
		for key in expected:
			if not actual.has(key) or not value_has(actual[key], expected[key]):
				return false
		return true
	if expected is Array:
		if not actual is Array:
			return false
		for want in expected:
			if not actual.any(func(got): return value_has(got, want)):
				return false
		return true
	if (expected is int or expected is float) and (actual is int or actual is float):
		return float(expected) == float(actual)
	return typeof(actual) == typeof(expected) and actual == expected


func _is_blank(value) -> bool:
	if value == null:
		return true
	if value is String:
		return value.strip_edges() == ""
	if value is Array or value is Dictionary:
		return value.is_empty()
	return false
