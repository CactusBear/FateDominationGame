extends RefCounted
## 纯只读条件卡面解析：根据卡牌声明的 faces[].active_when 判断当前公开生效的面。
## 不修改规则对象状态、不消耗随机种子、不触发 EffectManager。

static func resolve(card: BaseCard) -> Dictionary:
	if card == null or card._faces.is_empty():
		return {}
	var base_dir := str(card._card_img).get_base_dir()
	for i in range(card._faces.size()):
		var face = card._faces[i]
		if not face is Dictionary:
			continue
		var cond = face.get("active_when", null)
		if not cond is Dictionary:
			continue
		if not matches_condition(cond):
			continue
		var raw_img := str(face.get("card_img", ""))
		var resolved_img := raw_img
		if not raw_img.is_empty() and not raw_img.contains("/") and not base_dir.is_empty():
			resolved_img = base_dir + "/" + raw_img
		var notes: Array[String] = []
		var raw_notes = face.get("shown_notes", [])
		if raw_notes is Array:
			for n in raw_notes:
				if n is String and not n.is_empty():
					notes.append(n)
		return {
			"index": i,
			"image": resolved_img,
			"name": str(face.get("shown_thing_name", face.get("shown_name", ""))),
			"notes": notes,
		}
	return {}


static func matches_condition(cond: Dictionary) -> bool:
	var negate := bool(cond.get("negate", false))
	var matched := false
	if cond.has("master_present"):
		var target := str(cond.get("master_present", ""))
		var include_out := bool(cond.get("include_out", false))
		matched = _has_player_object("master", target, include_out)
	elif cond.has("servant_present"):
		var target := str(cond.get("servant_present", ""))
		var include_out := bool(cond.get("include_out", false))
		matched = _has_player_object("servant", target, include_out)
	else:
		return false
	return (not matched) if negate else matched


static func _has_player_object(field: String, target_name: String, include_out: bool) -> bool:
	if target_name.is_empty() or GameData == null or GameDataManager == null:
		return false
	var ids: Array = GameData.player_data_library.keys() if include_out else GameDataManager.get_active_player_ids()
	for id in ids:
		var data: Dictionary = GameDataManager.get_player_data(int(id))
		var obj = data.get(field)
		if obj == null:
			continue
		if str(obj.get("_name")) == target_name:
			return true
		var aliases = obj.get("_alias_names")
		if aliases is Array and aliases.has(target_name):
			return true
	return false
