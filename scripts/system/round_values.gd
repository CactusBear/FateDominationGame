extends RefCounted

const Changes = preload("res://scripts/match/change_recorder.gd")

const DURATION_ROUND := "round"
const DURATION_PERMANENT := "permanent"


# 归一化期限参数：空值/未知值回退到调用方声明的默认期限，不把异常输入变成崩点。
static func normalize_duration(duration:Variant, default_duration:String) -> String:
	if duration == null:
		return default_duration
	var text := str(duration).strip_edges().to_lower()
	if text == DURATION_ROUND or text == DURATION_PERMANENT:
		return text
	return default_duration


# 登记一次数值改动（支持覆盖与叠加，以及回合改动期间穿插永久增量/永久覆盖）：
# - 每个 (target, field) 在全对局至多保留一条基线记录 {target, field, base}。
# - duration == "round"：首次变动记下修改前的持久基线 base；后续回合覆盖/叠加沿用同一 base。
# - duration == "permanent"：若存在活跃回合条目：
#     * 带覆盖 (has_set == true)：本次永久覆写取代旧回合改动，移除该条目；
#     * 纯增量 (has_set == false)：将本次实际增量同步累加进持久基线 base。
static func record(target:Object, field:String, old_val, new_val, has_set:bool, duration:Variant, default_duration:String, player_id:int = -1) -> void:
	if target == null or field.is_empty():
		return
	var current = target.get(field)
	if not (current is BaseNumber) or not current.can_change:
		return
	var mode := normalize_duration(duration, default_duration)
	var existing := _find_entry(target, field)
	if mode == DURATION_PERMANENT:
		if existing.is_empty():
			return
		var entries:Array = existing["entries"]
		var index:int = int(existing["index"])
		if has_set:
			entries.remove_at(index)
			Changes.track_container(entries)
			return
		var delta = new_val - old_val
		if delta == 0:
			return
		var old_entry:Dictionary = entries[index]
		# 替换条目字典而非就地改嵌套字典，确保 ReplayChanges.track_container(entries) 完整记录新基线。
		entries[index] = {
			"target": target,
			"field": field,
			"base": old_entry["base"] + delta
		}
		Changes.track_container(entries)
		return
	# mode == DURATION_ROUND
	if not existing.is_empty():
		return
	if old_val == new_val:
		return
	var host_entries = _resolve_host_entries(target, player_id)
	if host_entries == null:
		return
	host_entries.append({
		"target": target,
		"field": field,
		"base": old_val
	})
	Changes.track_container(host_entries)


# 回合结束时调用：按确定性玩家顺序将所有登记的回合数值还原回持久基线并清空账本。
# 仅还原数值本身（原位 set_num，不替换 BaseNumber 引用），调用方随后按既有流程 sync_power。
static func restore() -> int:
	var restored:int = 0
	for pid in _sorted_player_ids():
		var data:Dictionary = GameData.player_data_library[pid]
		var entries = data.get("round_values")
		if not (entries is Array) or entries.is_empty():
			continue
		for item in entries:
			if not (item is Dictionary):
				continue
			var target = item.get("target")
			var field := str(item.get("field", ""))
			if not (target is Object) or field.is_empty() or not item.has("base"):
				continue
			var current = target.get(field)
			if not (current is BaseNumber) or not current.can_change:
				continue
			var base = item["base"]
			if current.number != base:
				current.set_num(BaseNumber.new(base))
				restored += 1
		entries.clear()
		Changes.track_container(entries)
	return restored


static func _sorted_player_ids() -> Array:
	var ids:Array = []
	for raw_id in GameData.player_data_library.keys():
		ids.append(int(raw_id))
	ids.sort()
	return ids


static func _find_entry(target:Object, field:String) -> Dictionary:
	for pid in _sorted_player_ids():
		var data:Dictionary = GameData.player_data_library[pid]
		var entries = data.get("round_values")
		if not (entries is Array):
			continue
		for i in range(entries.size()):
			var item = entries[i]
			if item is Dictionary and is_same(item.get("target"), target) and str(item.get("field", "")) == field:
				return {"player_id": pid, "entries": entries, "index": i}
	return {}


static func _resolve_host_entries(target:Object, player_id:int) -> Variant:
	var candidate:Variant = _entries_for_player(player_id)
	if candidate != null:
		return candidate
	if target is BaseHandCard:
		candidate = _entries_for_player(CardZones.owner_of(target))
		if candidate != null:
			return candidate
	if EffectManager != null:
		var resolved_id:int = EffectManager.resolve_player_id(-1)
		candidate = _entries_for_player(resolved_id)
		if candidate != null:
			return candidate
	for pid in _sorted_player_ids():
		candidate = _entries_for_player(pid)
		if candidate != null:
			return candidate
	return null


static func _entries_for_player(player_id:int) -> Variant:
	if player_id < 0 or not GameData.player_data_library.has(player_id):
		return null
	var data:Dictionary = GameData.player_data_library[player_id]
	var entries = data.get("round_values")
	return entries if entries is Array else null
