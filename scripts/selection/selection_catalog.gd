extends RefCounted

# JSON 中的路径只作注册键，不能交给资源加载器。
const CLASS_POOL = preload("res://scripts/selection/class_pool_selection.gd")
const REGISTERED := {"res://scripts/selection/class_pool_selection.gd": CLASS_POOL}

static func registered_script(key: Variant) -> Script:
	return REGISTERED.get(key) if key is String else null


static func local_modes() -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(LoadHelper.get_data_dir().path_join("selection_modes.json"))
	if bytes.is_empty(): return _failure("无法读取选人模式")
	return resolve(bytes, "", true)


# 房间传入实际选择；只有直接建局和旧档允许从内容包取默认值。
static func resolve(bytes: PackedByteArray, selection: String, allow_default := false, legacy := false) -> Dictionary:
	var config = JSON.parse_string(bytes.get_string_from_utf8())
	if not config is Dictionary or not config.get("modes") is Array:
		return _failure("selection_modes.json 的 modes 应为数组，请检查内容包格式")
	if legacy and config.modes.size() != 1:
		return _failure("旧档缺少 match_choice，selection_modes.json 有 %d 个候选，无法唯一恢复，请用原版本打开" % config.modes.size())
	if allow_default and selection.is_empty() and config.get("default_mode") is String:
		selection = config.default_mode
	var by_id := {}
	for i in config.modes.size():
		var mode = config.modes[i]
		if not mode is Dictionary or not mode.get("id") is String or mode.id.is_empty() or mode.id.strip_edges() != mode.id:
			return _failure("请修正 selection_modes.json 的 modes[%d].id，标识不能为空或带首尾空白" % i)
		if by_id.has(mode.id):
			return _failure("selection_modes.json 的 modes[%d].id '%s' 重复，请保留唯一声明" % [i,mode.id.left(100)])
		var script := registered_script(mode.get("script"))
		if script == null:
			return _failure("selection_modes.json 的 modes[%d].script '%s' 无效，请引用已注册的选人脚本" % [i, str(mode.get("script")).left(100)])
		if script == CLASS_POOL:
			var issue := _class_pool_issue(mode)
			if not issue.is_empty(): return _failure("selection_modes.json 的 modes[%d].%s" % [i, issue])
		by_id[mode.id] = mode
	if not by_id.has(selection):
		return _failure("match_choice.selection '%s' 未在 selection_modes.json 中声明，请重新选择" % selection.left(100))
	return {"ok":true, "config":config, "mode":by_id[selection], "by_id":by_id}


static func _class_pool_issue(mode: Dictionary) -> String:
	var classes = mode.get("regular_classes")
	if not classes is Array or classes.is_empty(): return "regular_classes 请填写非空职阶数组"
	for i in classes.size():
		if not classes[i] is String or classes[i].strip_edges().is_empty():
			return "regular_classes[%d] 请填写职阶标识" % i
	for field in ["per_class_count", "special_count"]:
		var count = mode.get(field, 0)
		var minimum := 1 if field == "per_class_count" else 0
		if not (count is int or count is float) or count < minimum or count > 2147483647 or floor(count) != count:
			return "%s 请填写不小于 %d 的整数" % [field, minimum]
	if not mode.get("randomize_initial_order", false) is bool:
		return "randomize_initial_order 请填写布尔值"
	return ""


static func _failure(message: String) -> Dictionary:
	return {"ok":false, "error":message}
