class_name LoadAttack
extends RefCounted


#攻击牌加载与查找。整合原 attack_pool.gd 的功能：
#1. 从 data/attacks 递归加载所有攻击牌 JSON，只存原始数据，不直接生成实例，
#   避免多个从者共享同一张卡实例。
#2. 牌库构成引用（"attribute:power" / "special:name"）在 resolve 时按数据新建独立实例，
#   与原 attack_pool 每次 new 的语义一致：每个从者的牌库各自持有独立卡实例。

#已加载的攻击牌原始数据。每项是 JSON 解析出的 Dictionary，额外带 _dir_path 用于拼图片路径。
static var _attack_datas:Array = []


#加载 data/attacks 下所有攻击牌 JSON。必须在加载从者牌库之前调用。
static func load_all() -> void:
	_attack_datas.clear()
	_load_dir(LoadHelper.get_data_dir().path_join("attacks"))


static func _load_dir(dir_path:String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if dir.current_is_dir():
			_load_dir(dir_path + "/" + file_name)
		elif file_name.ends_with(".json"):
			var data:Dictionary = _load_json(dir_path + "/" + file_name)
			if !data.is_empty():
				data["_dir_path"] = dir_path
				_attack_datas.append(data)
		file_name = dir.get_next()


static func _load_json(full_path:String) -> Dictionary:
	var file := FileAccess.open(full_path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		return parsed
	return {}


#按数据新建攻击牌实例。图片路径取 JSON 文件所在目录，与从者/御主卡牌的相对图片约定一致。
#problem_sink：可选的问题收集回调；效果加载不了时这张牌不进本局，并把卡名/效果名/操作名交出去。
static func _create_attack(data:Dictionary, source_context:Variant = null, problem_sink:Callable = Callable()) -> BaseAttack:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok:
		_report(data.get("attack_name", ""), EffectDescriptorCheck.report_internal_problem("攻击牌的加载来源已失效（%s）" % str(source.reason)), problem_sink)
		return null
	var register_object:bool = source.context == null
	var attack := BaseAttack.new(
		data["attack_name"],
		data["_dir_path"] + "/" + data["attack_card_img"],
		data["attributes"],
		LoadHelper.load_number(data["cost"]),
		LoadHelper.load_number(data["power"]),
		[],
		register_object
	)
	attack._shown_name = data.get("shown_attack_name", "")
	attack._zoom_kind = LoadHelper.resolve_zoom_kind(data, "attack_card_img")
	attack._category = data.get("category", BaseAttack.CATEGORY_NON_BASIC)
	var declared:Array = data.get("effects", [])
	attack.set_effects(LoadHelper.load_effects(declared, attack, source_context))
	if attack._effects.size() != declared.size():
		_report(data["attack_name"], EffectDescriptorCheck.describe_effects_problem(declared, source_context, attack), problem_sink)
		LoadHelper.discard_rejected_card(attack)
		return null
	attack._card_back_img = LoadHelper.resolve_card_back(data.get("card_back_img", ""), data["_dir_path"], "attack")
	LoadHelper.load_object_extras(attack, data)
	if not LoadHelper.finalize_loaded_card(attack, source_context):
		return null
	return attack


static func _report(card_name:String, detail:Dictionary, problem_sink:Callable) -> void:
	if problem_sink.is_valid():
		problem_sink.call(EffectDescriptorCheck.card_problem(card_name, detail))


#按属性+威力查找攻击卡（力量/迅捷/魔术）。基础牌优先于职阶牌，
#与牌库引用"attribute:power"的原语义一致（如 magic:4 匹配基础高位魔术而非月之癌）。
static func find_by_attribute_power(attribute:String, power:int, source_context:Variant = null, problem_sink:Callable = Callable()) -> BaseAttack:
	var data := _attribute_definition(_attack_datas, attribute, power)
	return null if data.is_empty() else _create_attack(data, source_context, problem_sink)

static func _attribute_definition(pool:Array, attribute:String, power:int) -> Dictionary:
	for basic in [true, false]:
		for data:Dictionary in pool:
			if (data.get("category") == BaseAttack.CATEGORY_BASIC) != basic:
				continue
			var attrs:Variant = data.get("attributes")
			var value:Variant = data.get("power")
			if not attrs is Array or attribute not in attrs or not value is Dictionary:
				continue
			var number:Variant = value.get("number")
			if (number is float or number is int or number is String) and int(number) == power:
				return data
	return {}


#按内部名查找特殊攻击卡（如 surveil / luck / preparation）。找不到返回 null。
static func find_special(attack_name:String, source_context:Variant = null, problem_sink:Callable = Callable()) -> BaseAttack:
	var data := _named_definition(_attack_datas, attack_name)
	return null if data.is_empty() else _create_attack(data, source_context, problem_sink)

static func _named_definition(pool:Array, attack_name:String) -> Dictionary:
	for data:Dictionary in pool:
		if data.get("attack_name") == attack_name:
			return data
	return {}


#解析牌库构成条目："attribute:power"（如 strength:2）或 "special:name"（如 special:surveil）。
static func resolve(entry:String, source_context:Variant = null, problem_sink:Callable = Callable()) -> BaseAttack:
	var data := resolve_definition(entry, _attack_datas)
	return null if data.is_empty() else _create_attack(data, source_context, problem_sink)

# 图鉴只查声明，不创建对局实例，也不修改已加载的攻击牌池。
static func resolve_definition(entry:String, pool:Array) -> Dictionary:
	var parts:Array = entry.split(":")
	if parts.size() != 2:
		return {}
	if parts[0] == "special":
		return _named_definition(pool, parts[1])
	return _attribute_definition(pool, parts[0], int(parts[1]))
