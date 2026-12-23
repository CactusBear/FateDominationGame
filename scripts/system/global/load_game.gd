extends Node


var masters_path := ""
var servants_path := ""
var tag_list_path := ""
var tag_list:Array
var temp_stored_jsons_arr:Array#[String]
var load_masters_finished:bool = false
var load_servants_finished:bool = false
var roster_catalog = preload("res://scripts/selection/roster_catalog.gd").new()
#最近一次加载收集到的“卡牌问题”（非阻断）：{card, effect, option, operation, path, reason, blocking}。
#大厅报告与单机选人界面读同一份；blocking=false 表示只影响这张卡/这个角色，不影响开局。
var card_problems:Array = []

const ProcessBootstrap = preload("res://server/scripts/server_bootstrap.gd")
const EntityLoader = preload("res://scripts/system/global/load_game_entities.gd")
var _load_on_ready:bool = true

static func is_server_worker_process(arguments:PackedStringArray = OS.get_cmdline_user_args()) -> bool:
	return ProcessBootstrap.is_background_process(arguments)

func _enter_tree() -> void:
	ProcessBootstrap.prepare_loader(self)

func _ready():
	# AI 制卡基线是只读职责。它复用工程 autoload，但必须跳过会写
	# tag_list.json 和 user://game_data/stored_jsons.dat 的正式加载流程。
	if OS.get_cmdline_user_args().has("--ai-card-baseline"):
		_load_on_ready = false
		return
	if _load_on_ready:
		load_game()

#problem_sink：可选的问题收集回调（与 error_sink 同一 Callable 惯例）。卡被拒是非阻断信息，
#与 error_sink 承载的“整份数据不可用”分开；缺省时只进 card_problems，供选人界面读取。
func load_game(error_sink:Callable = Callable(), problem_sink:Callable = Callable()):
	var data_dir := LoadHelper.get_data_dir()
	masters_path = data_dir.path_join("masters")
	servants_path = data_dir.path_join("servants")
	tag_list_path = data_dir
	card_problems.clear()
	var sink := func(problem:Dictionary): _record_problem(problem, problem_sink)
	LoadAttack.load_all()
	LoadEvent.load_all(sink)
	LoadSituation.load_all(sink)
	LoadCommandSpell.load_all(sink)
	load_masters_from_jsons(masters_path, error_sink, sink)
	load_servants_from_jsons(servants_path, error_sink, sink)
	write_tag_list()
	load_stored_jsons()
	store_jsons()
	roster_catalog.seed(GameData.loaded_masters, GameData.loaded_servants)


func _record_problem(problem:Dictionary, problem_sink:Callable = Callable()) -> void:
	card_problems.append(problem)
	if problem_sink.is_valid():
		problem_sink.call(problem)


#加载器只把问题交给收集方；是否保存、显示在哪由调用方决定（共享层不持有全局表）。
func _emit_problem(problem:Dictionary, problem_sink:Callable) -> void:
	if problem_sink.is_valid():
		problem_sink.call(problem)


#热加载（roster_catalog.refresh）用的问题出口：与整局加载共用同一份 card_problems。
func record_card_problem(problem:Dictionary) -> void:
	_record_problem(problem)


#中途结束对局后重新加载全部模板。load_game 依赖的递归扫描标志与标签/缓存累加器
#都是启动时一次性的状态，不复位就会跳过扫描或把标签重复追加，所以先清再加载
func reload_game(error_sink:Callable = Callable(), problem_sink:Callable = Callable()):
	load_masters_finished = false
	load_servants_finished = false
	tag_list.clear()
	temp_stored_jsons_arr.clear()
	load_game(error_sink, problem_sink)


## 仅在未开局时同步角色模板，不重跑全局加载与游戏初始化。
func refresh_roster() -> bool:
	if GameStart._started:
		return false
	return roster_catalog.refresh(self)


func write_tag_list():
	var tag_list_file = FileAccess.open(tag_list_path + "/" + "tag_list.json", FileAccess.WRITE)
	#data 目录在导出后是外部目录，可能因安装位置无写权限而打不开。
	#写不了只是少一份缓存清单，不该让整个加载流程崩掉
	if tag_list_file == null:
		push_warning("tag_list.json 写入失败，跳过：" + tag_list_path)
		return
	var tags = tag_list.duplicate(true)
	for tag:Dictionary in tags:
		tag.erase("from")
	
	var tag_list_json = JSON.stringify(tags)
	tag_list_file.store_string(tag_list_json)
	tag_list_file.close()

func load_tags(need_check:bool = false):
	for object in GameData.objects:
		if object is BaseAttack:
			for t in tag_list:
				if t["type"] != "attack_tag": continue
				for n in t["name_list"]:
					var o = object as BaseAttack
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseBuff:
			for t in tag_list:
				if t["type"] != "buff_tag": continue
				for n in t["name_list"]:
					var o = object as BaseBuff
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseEffect:
			for t in tag_list:
				if t["type"] != "effect_tag": continue
				for n in t["name_list"]:
					var o = object as BaseEffect
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseEvent:
			for t in tag_list:
				if t["type"] != "event_tag": continue
				for n in t["name_list"]:
					var o = object as BaseEvent
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseMaster:
			for t in tag_list:
				if t["type"] != "master_tag": continue
				for n in t["name_list"]:
					var o = object as BaseMaster
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseSituation:
			for t in tag_list:
				if t["type"] != "situation_tag": continue
				for n in t["name_list"]:
					var o = object as BaseSituation
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseSkill:
			for t in tag_list:
				if t["type"] != "skill_tag": continue
				for n in t["name_list"]:
					var o = object as BaseSkill
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		elif object is BaseServant:
			for t in tag_list:
				if t["type"] != "servant_tag": continue
				for n in t["name_list"]:
					var o = object as BaseServant
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
		else :
			for t in tag_list:
				if t["type"] != "others_tag": continue
				for n in t["name_list"]:
					var o = object as BaseObject
					if o._name == n:
						var tags = o.tags as Array
						tags.append({
							"tag_name" : t["tag"],
							"from" : t["from"]
						})
	#check_tag(need_check)


func load_masters_from_jsons(load_path:String, error_sink:Callable = Callable(), problem_sink:Callable = Callable()):
	var files: Dictionary = {}
	roster_catalog.error = ""
	roster_catalog._scan(load_path, files)
	if not roster_catalog.error.is_empty():
		if error_sink.is_valid():
			error_sink.call(roster_catalog.error)
		else:
			push_error(roster_catalog.error)
		return
	for path in files:
		var master = load_master_file(path.get_base_dir(), path.get_file(), problem_sink)
		if master != null:
			GameData.loaded_masters.append(master)
	load_masters_finished = true


func load_servants_from_jsons(load_path:String, error_sink:Callable = Callable(), problem_sink:Callable = Callable()):
	var files: Dictionary = {}
	roster_catalog.error = ""
	roster_catalog._scan(load_path, files)
	if not roster_catalog.error.is_empty():
		if error_sink.is_valid():
			error_sink.call(roster_catalog.error)
		else:
			push_error(roster_catalog.error)
		return
	for path in files:
		var servant = load_servant_file(path.get_base_dir(), path.get_file(), problem_sink)
		if servant != null:
			GameData.loaded_servants.append(servant)
	load_servants_finished = true


#JSON 内容快照的存放路径。必须是 user://：res:// 导出后是只读的 pck，写不进去。
#这只是一份"卡数据有没有变过"的缓存，放用户数据目录即可
const STORED_JSONS_PATH := "user://game_data/stored_jsons.dat"
var stored_jsons_path: String = STORED_JSONS_PATH
var max_snapshot_cache_bytes: int = 64 * 1024 * 1024


func store_jsons():
	if DirAccess.make_dir_recursive_absolute(stored_jsons_path.get_base_dir()) != OK:
		push_warning("stored_jsons.dat 写入失败，跳过缓存")
		return
	var bytes := JSON.stringify(temp_stored_jsons_arr).to_utf8_buffer()
	if bytes.size() > max_snapshot_cache_bytes:
		push_warning("JSON 快照超过缓存预算，跳过缓存")
		return
	var temporary := stored_jsons_path + ".%s.tmp" % OS.get_process_id()
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		push_warning("stored_jsons.dat 写入失败，跳过缓存")
		return
	file.store_buffer(bytes)
	file.flush()
	var result := file.get_error()
	file.close()
	if result != OK or read_json_snapshot(temporary) != temp_stored_jsons_arr:
		DirAccess.remove_absolute(temporary)
		push_warning("JSON 快照写入不完整，保留原缓存")
		return
	if DirAccess.rename_absolute(temporary, stored_jsons_path) != OK:
		DirAccess.remove_absolute(temporary)
		push_warning("JSON 快照替换失败，保留原缓存")


func read_json_snapshot(path: String):
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() <= 0 or file.get_length() > max_snapshot_cache_bytes:
		return null
	# 旧二进制是可重建缓存，不调用 get_var 解码损坏或过时的文件。
	if file.get_8() != 91:
		file.close()
		return null
	file.seek(0)
	var parser := JSON.new()
	var result := parser.parse(file.get_as_text())
	file.close()
	if result != OK or not parser.data is Array:
		return null
	var snapshot: Array = parser.data
	for entry in snapshot:
		if not entry is String:
			return null
	return snapshot

func same_json_snapshot(previous: Array, current: Array) -> bool:
	var old := previous.duplicate()
	var fresh := current.duplicate()
	old.sort()
	fresh.sort()
	return old == fresh

func load_stored_jsons():
	var previous = read_json_snapshot(stored_jsons_path)
	load_tags(previous == null or not same_json_snapshot(previous, temp_stored_jsons_arr))

func load_master_file(path:String, master_file_name:String, problem_sink:Callable = Callable()):
	var master_file = FileAccess.open(path + "/" + master_file_name, FileAccess.READ)
	var json = master_file.get_as_text()
	master_file.close()
	temp_stored_jsons_arr.append(json)
	
	var data = JSON.parse_string(json)
	var master_name = data["master_name"]
	var shown_master_name = data["shown_master_name"]
	var header_img = path + "/" + data["header_img"]
	var master_card_img = path + "/" + data["master_card_img"]
	var command_spell_img = path + "/" + data["command_spell_img"]
	
	
	var master = BaseMaster.new(master_name, shown_master_name, header_img, master_card_img, command_spell_img)
	master._card_back_img = LoadHelper.resolve_card_back(data.get("card_back_img", ""), path, "master")
	#御主同时有头像/御主卡/令咒卡三张图，用途不同，各自按JSON声明记一档
	master._zoom_kinds = {
		"_header_img" : LoadHelper.resolve_zoom_kind(data, "header_img"),
		"_master_card_img" : LoadHelper.resolve_zoom_kind(data, "master_card_img"),
		"_command_spell_img" : LoadHelper.resolve_zoom_kind(data, "command_spell_img")
	}
	master._zoom_kind = str(master._zoom_kinds["_master_card_img"])
	LoadHelper.load_object_extras(master, data)
	var declared:Array = data["effects"]
	var effects = load_effects(declared, master)
	if effects.size() != declared.size():
		_emit_problem(EffectDescriptorCheck.card_problem(master_name, EffectDescriptorCheck.describe_effects_problem(declared, null, master)), problem_sink)
		LoadHelper.discard_rejected_card(master)
		return null
	var specials = data["specials"] as Dictionary
	var upgrade_skill = load_skills(data.get("upgrade_skill", []), path, master, "upgrade_skill", null, problem_sink)
	var other_things = load_other_master_things(data.get("other_master_things", []), path, master, null, problem_sink)
	if specials.has("SKILLS") :
		specials["SKILLS"] = load_skills(specials["SKILLS"], path, master, "skill", null, problem_sink)
	if specials.has("ATTACKS") :
		#御主附带攻击牌的卡背要按"这张卡最终去哪"分类，搬进牌库的声明写在御主效果里，
		#所以把御主效果原始数据传进去一起判定
		specials["ATTACKS"] = load_attacks(specials["ATTACKS"], path, master, data.get("effects", []), null, problem_sink)
	if specials.has("BUFFS") :
		specials["BUFFS"] = load_buffs(specials["BUFFS"], path, master, problem_sink)
		#御主物品卡(黑泥、宝石等)是某个buff的卡面形态：接上buff实例，
		#渲染时才能按它此刻的激活状态给卡面加深红遮罩。对应关系写在数据的relate_buff里
		LoadHelper.bind_things_to_buffs(data.get("other_master_things", []), other_things, specials["BUFFS"])
	if specials.has("MAP_AREAS") :
		specials["MAP_AREAS"] = load_map_areas(specials["MAP_AREAS"], master)
	if specials.has("LOCATIONS") :
		specials["LOCATIONS"] = load_locations(specials["LOCATIONS"], master)
	if specials.has("EVENTS") :
		specials["EVENTS"] = load_events(specials["EVENTS"], path, master, null, problem_sink)
	if specials.has("NPCS") :
		specials["NPCS"]
	#令咒：声明本角色专属令咒(card_name，或数组按顺序取)，界面按名从 LoadCommandSpell 池取用，
	#未声明时回退通用常规令咒，这里无需额外处理
	if specials.has("COMMAND_SPELLS") :
		pass
	if specials.has("MASTERS") :
		specials["MASTERS"]
	if specials.has("SERVANTS") :
		specials["SERVANTS"]
	master.set_effects(effects)
	master._specials = specials
	master._upgrade_skill = upgrade_skill
	master._other_things = other_things
	
	var tags = data["tags"] as Array
	#存名字而不是对象本身。master.tags里的字典再指回master会形成循环引用，对象永远不释放
	for tag in tags:
		tag["from"] = master._name
	tag_list.append_array(tags)
	
	return master


func load_servant_file(path:String, servant_file_name:String, problem_sink:Callable = Callable()):
	var servant_file = FileAccess.open(path + "/" + servant_file_name, FileAccess.READ)
	var json = servant_file.get_as_text()
	servant_file.close()
	temp_stored_jsons_arr.append(json)

	var data = JSON.parse_string(json)
	var servant_name = data["servant_name"]
	var shown_servant_name = data["shown_servant_name"]
	var servant_class = data["servant_class"]
	var header_file = data.get("header_img", "")
	var header_img:String = path + "/" + str(header_file) if header_file is String and header_file != "" else ""
	var servant_card_img = path + "/" + data["servant_card_img"]

	var servant = BaseServant.new(servant_name, shown_servant_name, servant_class, header_img, servant_card_img)
	servant._card_back_img = LoadHelper.resolve_card_back(data.get("card_back_img", ""), path, "servant")
	#从者有头像与概览卡两张图，各自按JSON声明记一档
	servant._zoom_kinds = {
		"_header_img" : LoadHelper.resolve_zoom_kind(data, "header_img"),
		"_servant_card_img" : LoadHelper.resolve_zoom_kind(data, "servant_card_img")
	}
	servant._zoom_kind = str(servant._zoom_kinds["_servant_card_img"])
	LoadHelper.load_object_extras(servant, data)
	var declared:Array = data["effects"]
	var effects = load_effects(declared, servant)
	if effects.size() != declared.size():
		_emit_problem(EffectDescriptorCheck.card_problem(servant_name, EffectDescriptorCheck.describe_effects_problem(declared, null, servant)), problem_sink)
		LoadHelper.discard_rejected_card(servant)
		return null
	var specials = data["specials"] as Dictionary
	if specials.has("SKILLS") :
		specials["SKILLS"] = load_skills(specials["SKILLS"], path, servant, "skill", null, problem_sink)
	if specials.has("ATTACKS") :
		specials["ATTACKS"] = load_attacks(specials["ATTACKS"], path, servant, [], null, problem_sink)
	if specials.has("BUFFS") :
		specials["BUFFS"] = load_buffs(specials["BUFFS"], path, servant, problem_sink)
	servant.set_effects(effects)
	servant._specials = specials

	var tags = data["tags"] as Array
	#同上，存名字避免循环引用
	for tag in tags:
		tag["from"] = servant._name
	tag_list.append_array(tags)

	return servant


func load_effects(effects:Array, from, source_context:Variant = null):
	return LoadHelper.load_effects(effects, from, source_context)


func load_number(number:Dictionary):
	return LoadHelper.load_number(number)


func load_skills(skills:Array, pic_path:String, from, type_name:String = "skill", source_context:Variant = null, problem_sink:Callable = Callable()):
	return EntityLoader.load_skills(self, skills, pic_path, from, type_name, source_context, problem_sink)

func load_attacks(attacks:Array, pic_path:String, from, owner_effects_data:Array = [], source_context:Variant = null, problem_sink:Callable = Callable()):
	return EntityLoader.load_attacks(self, attacks, pic_path, from, owner_effects_data, source_context, problem_sink)

func load_buffs(buffs:Array, pic_path:String, from, problem_sink:Callable = Callable()):
	return EntityLoader.load_buffs(self, buffs, pic_path, from, problem_sink)

func load_other_master_things(things:Array, pic_path:String, from, source_context:Variant = null, problem_sink:Callable = Callable()):
	return EntityLoader.load_other_master_things(self, things, pic_path, from, source_context, problem_sink)

func load_map_areas(map_areas:Array, from):
	return EntityLoader.load_map_areas(self, map_areas, from)

func load_locations(locations:Array, from):
	return EntityLoader.load_locations(self, locations, from)

func load_events(events:Array, pic_path:String, from, source_context:Variant = null, problem_sink:Callable = Callable()):
	return EntityLoader.load_events(self, events, pic_path, from, source_context, problem_sink)

func load_masters(masters:Array, pic_path:String, from):
	return EntityLoader.load_masters(self, masters, pic_path, from)
