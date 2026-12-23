extends RefCounted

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
		by_id[mode.id] = mode
	if not by_id.has(selection):
		return _failure("match_choice.selection '%s' 未在 selection_modes.json 中声明，请重新选择" % selection.left(100))
	return {"ok":true, "config":config, "mode":by_id[selection], "by_id":by_id}


static func _failure(message: String) -> Dictionary:
	return {"ok":false, "error":message}
