extends RefCounted

const PLAYER_NUMERIC_FIELDS:Dictionary = {
	"magic": "魔力", "score": "战果", "command_spell_count": "令咒",
	"power": "合计威力", "total_power_bonus": "合计威力加成",
}
const OBJECT_NUMERIC_FIELDS:Dictionary = {
	"_power": "威力", "_cost": "魔力消耗", "_buff_level": "层数", "_benefit": "地利",
}
const ZONE_FIELD:String = "zone"
const ZONE_SEGMENT_SHOWN:Dictionary = {
	"hand_cards": "手牌", "discard": "弃牌堆", "deck": "牌库", "played_cards": "打出区",
	"servant_skills": "从者技能区", "master_skills": "御主技能区", "command_spell": "令咒",
	"buffs": "状态", "out_of_game": "游戏外", "others": "附带物",
	"attacks": "攻击牌", "skills": "技能牌",
}
static func capture_rule_state() -> Dictionary:
	var snapshot:Dictionary = {}
	var indexes:Array = _card_zone_indexes()
	var owners:Dictionary = indexes[0] as Dictionary
	for id in GameData.player_data_library.keys():
		var data:Dictionary = GameData.player_data_library[id] as Dictionary
		for field in PLAYER_NUMERIC_FIELDS.keys():
			var value = data.get(field)
			if value is BaseNumber:
				snapshot["p%d|%s" % [int(id), field]] = {
					"player_id": int(id), "object_name": "", "field": field, "value": value.number}
	for obj in GameData.objects:
		if obj == null:
			continue
		var object_name:String = str(obj.get_shown_name()) if obj is BaseObject else ""
		var owner_id:int = int(owners.get(obj.get_instance_id(), -1))
		for field in OBJECT_NUMERIC_FIELDS.keys():
			var value = obj.get(field)
			if value is BaseNumber:
				snapshot["o%d|%s" % [obj.get_instance_id(), field]] = {
					"player_id": owner_id, "object_name": object_name, "field": field, "value": value.number}
	#牌区归属：同一张牌在这两次快照里"属于谁、落在哪个区"。只在前后都存在的同一张牌上比较
	#（与数值字段同一口径），所以结算中新建的克隆牌不会冒充一次搬运
	var zones:Dictionary = indexes[1] as Dictionary
	for instance_id in zones.keys():
		var info:Dictionary = zones[instance_id] as Dictionary
		snapshot["z%d" % int(instance_id)] = {
			"player_id": int(info["player_id"]), "object_name": "", "field": ZONE_FIELD,
			"zone_path": str(info["zone"]),
			"value": "%d|%s" % [int(info["player_id"]), str(info["zone"])]}
	return snapshot

static func _card_zone_indexes() -> Array:
	var owners:Dictionary = {}
	var zones:Dictionary = {}
	for id in GameData.player_data_library.keys():
		var data:Dictionary = GameData.player_data_library[id] as Dictionary
		for key in data.keys():
			if GameDataManager.is_shared_with_controller(int(id), key):
				continue
			_collect_zone_cards(data[key], owners, int(id), zones, str(key))
	return [owners, zones]

static func _collect_zone_cards(value, owners:Dictionary, player_id:int, zones:Dictionary, zone_path:String) -> void:
	if value is Array:
		for item in value:
			if item is BaseObject:
				owners[item.get_instance_id()] = player_id
				if item is BaseCard:
					zones[item.get_instance_id()] = {"player_id": player_id, "zone": zone_path}
			elif item is Array or item is Dictionary:
				_collect_zone_cards(item, owners, player_id, zones, zone_path)
	elif value is Dictionary:
		for key in value.keys():
			_collect_zone_cards(value[key], owners, player_id, zones, "%s/%s" % [zone_path, str(key)])

static func diff_rule_state(before:Dictionary, after:Dictionary) -> Array:
	var changes:Array = []
	var transfers:Dictionary = {}
	for key in before.keys():
		if !after.has(key):
			continue
		var old:Dictionary = before[key]
		var now:Dictionary = after[key]
		if str(now.get("field", "")) == ZONE_FIELD:
			#同一张牌换了牌区：按 (来源|去向) 聚合成一条，不逐张刷屏。
			#分组键只是两张快照里的归属描述；跨玩家的搬运照样表达得出来（目标玩家写进明细）
			if str(old.get("value")) == str(now.get("value")):
				continue
			var group_key:String = "%s>%s" % [str(old.get("value")), str(now.get("value"))]
			if !transfers.has(group_key):
				transfers[group_key] = {
					"player_id": int(old.get("player_id", -1)), "from_zone": str(old.get("zone_path", "")),
					"to_player": int(now.get("player_id", -1)), "to_zone": str(now.get("zone_path", "")),
					"count": 0}
			transfers[group_key]["count"] = int(transfers[group_key]["count"]) + 1
			continue
		if old.get("value") == now.get("value"):
			continue
		changes.append({
			"player_id": int(now.get("player_id", -1)),
			"object_name": str(now.get("object_name", "")),
			"field": str(now.get("field", "")),
			"before": old.get("value"),
			"after": now.get("value"),
		})
	changes.sort_custom(func(a, b):
		if int(a["player_id"]) != int(b["player_id"]):
			return int(a["player_id"]) < int(b["player_id"])
		if str(a["object_name"]) != str(b["object_name"]):
			return str(a["object_name"]) < str(b["object_name"])
		return str(a["field"]) < str(b["field"]))
	var lines:Array = []
	for group_key in transfers.keys():
		var transfer:Dictionary = transfers[group_key]
		lines.append({
			"kind": "zone_move", "player_id": int(transfer["player_id"]), "object_name": "",
			"field": ZONE_FIELD, "from_zone": str(transfer["from_zone"]),
			"to_player": int(transfer["to_player"]), "to_zone": str(transfer["to_zone"]),
			"count": int(transfer["count"])})
	lines.sort_custom(func(a, b):
		if str(a["from_zone"]) != str(b["from_zone"]):
			return str(a["from_zone"]) < str(b["from_zone"])
		return str(a["to_zone"]) < str(b["to_zone"]))
	lines.append_array(changes)
	return lines

static func format_rule_change(change:Dictionary) -> String:
	if str(change.get("kind", "")) == "zone_move":
		return _format_zone_move(change)
	var field:String = str(change.get("field", ""))
	var shown_field:String = str(OBJECT_NUMERIC_FIELDS.get(field, PLAYER_NUMERIC_FIELDS.get(field, field)))
	var owner:String = ""
	var id:int = int(change.get("player_id", -1))
	if id >= 0:
		owner = player_shown_name(id)
	var object_name:String = str(change.get("object_name", ""))
	if object_name != "":
		owner += "【%s】" % object_name
	var prefix:String = (owner + " ") if owner != "" else ""
	return "%s%s %s → %s" % [prefix, shown_field, _format_change_value(change.get("before")), _format_change_value(change.get("after"))]

static func _format_change_value(value) -> String:
	if value is BaseNumber or value is int or value is float:
		return BaseNumber.display_text(value)
	return str(value)

static func _format_zone_move(change:Dictionary) -> String:
	var from_player:int = int(change.get("player_id", -1))
	var to_player:int = int(change.get("to_player", -1))
	var from_zone:String = _zone_shown_name(str(change.get("from_zone", "")))
	var to_zone:String = _zone_shown_name(str(change.get("to_zone", "")))
	var from_part:String = from_zone
	if from_player >= 0:
		from_part = "%s %s" % [player_shown_name(from_player), from_zone]
	var to_part:String = to_zone
	if to_player >= 0 and to_player != from_player:
		to_part = "%s %s" % [player_shown_name(to_player), to_zone]
	return "%s → %s ×%d" % [from_part, to_part, int(change.get("count", 0))]

static func _zone_shown_name(zone_path:String) -> String:
	if zone_path == "":
		return ""
	var shown:Array = []
	for part in zone_path.split("/"):
		shown.append(str(ZONE_SEGMENT_SHOWN.get(str(part), str(part))))
	return "".join(shown)

static func player_shown_name(player_id:int) -> String:
	if !GameData.player_data_library.has(player_id):
		return "玩家 %d" % player_id
	var master = GameDataManager.find_player_data(player_id).get("master")
	if master != null:
		var shown:String = str(master.get_shown_name())
		if shown != "":
			return shown
		var internal_name:String = str(master.get("_name"))
		if internal_name != "":
			return internal_name
	return "玩家 %d" % player_id
