class_name LoadSituation
extends RefCounted


#局势牌加载：从 data/situations 递归加载所有局势牌 JSON，生成 BaseSituation 实例。
#局势牌是全局共用的一副牌堆(A1)，不属于任何从者/御主，进场逻辑从池里抽牌放激活区(A2)。

#已加载的非高潮局势牌实例池(模板)
static var situations:Array = []
#已加载的高潮局势牌，按卡牌标识存 {card_name : BaseSituation}
static var climax_situations:Dictionary = {}
static var duplicate_climax_ids: Dictionary = {}


#加载 data/situations 下所有局势牌 JSON。必须在加载游戏对象之前调用。
static func load_all(problem_sink:Callable = Callable()) -> void:
	situations.clear()
	climax_situations.clear()
	duplicate_climax_ids.clear()
	_load_dir(LoadHelper.get_data_dir().path_join("situations"), problem_sink)


static func _load_dir(dir_path:String, problem_sink:Callable = Callable()) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if dir.current_is_dir():
			_load_dir(dir_path + "/" + file_name, problem_sink)
		elif file_name.ends_with(".json"):
			_load_file(dir_path, file_name, problem_sink)
		file_name = dir.get_next()


static func _load_file(dir_path:String, file_name:String, problem_sink:Callable = Callable()) -> void:
	var file := FileAccess.open(dir_path + "/" + file_name, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if !(parsed is Dictionary):
		return
	var data:Dictionary = parsed
	var situation := build_situation(data, dir_path, null, problem_sink)
	if situation == null:
		return
	# 高潮牌的展示轮次由对局规则决定。
	if data.get("is_climax", false):
		if climax_situations.has(situation._name):
			duplicate_climax_ids[situation._name] = true
			return
		climax_situations[situation._name] = situation
	else:
		situations.append(situation)


#按一份局势牌数据建牌，图片相对 dir_path，不放进任何牌堆。读文件与效果里自定义生成的牌共用这一份
static func build_situation(data:Dictionary, dir_path:String, source_context:Variant = null, problem_sink:Callable = Callable()) -> BaseSituation:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok:
		_report(data.get("card_name", ""), EffectDescriptorCheck.report_internal_problem("局势牌的加载来源已失效（%s）" % str(source.reason)), problem_sink)
		return null
	var situation := BaseSituation.new(
		data["card_name"],
		dir_path + "/" + data["card_img"],
		LoadHelper.load_number(data["magic"]),
		[],
		source.context == null
	)
	situation._shown_name = data.get("shown_name", "")
	situation._zoom_kind = LoadHelper.resolve_zoom_kind(data, "card_img")
	var declared:Array = data.get("effects", [])
	situation.set_effects(LoadHelper.load_effects(declared, situation, source_context))
	if situation._effects.size() != declared.size():
		_report(data["card_name"], EffectDescriptorCheck.describe_effects_problem(declared, source_context, situation), problem_sink)
		LoadHelper.discard_rejected_card(situation)
		return null
	var back_type := "climax_situation" if data.get("is_climax", false) else "situation"
	situation._card_back_img = LoadHelper.resolve_card_back(data.get("card_back_img", ""), dir_path, back_type)
	LoadHelper.load_object_extras(situation, data)
	if not LoadHelper.finalize_loaded_card(situation, source_context):
		return null
	return situation


static func _report(card_name:String, detail:Dictionary, problem_sink:Callable) -> void:
	if problem_sink.is_valid():
		problem_sink.call(EffectDescriptorCheck.card_problem(card_name, detail))
