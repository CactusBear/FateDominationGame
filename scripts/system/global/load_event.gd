class_name LoadEvent
extends RefCounted


#事件牌加载：从 data/events 递归加载所有事件牌 JSON，生成 BaseEvent 实例。
#事件牌不像攻击牌有牌库引用，直接生成实例池即可；进场逻辑从池里取牌挂到战场。

#已加载的事件牌实例池
static var events:Array = []


static func load_all(problem_sink:Callable = Callable()) -> void:
	events.clear()
	_load_dir(LoadHelper.get_data_dir().path_join("events"), problem_sink)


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
			var event:BaseEvent = load_event_file(dir_path, file_name, null, problem_sink)
			if event != null:
				events.append(event)
		file_name = dir.get_next()


static func load_event_file(dir_path:String, file_name:String, source_context:Variant = null, problem_sink:Callable = Callable()) -> BaseEvent:
	var file := FileAccess.open(dir_path + "/" + file_name, FileAccess.READ)
	if file == null:
		return null
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if !(parsed is Dictionary):
		return null
	return build_event(parsed, dir_path, source_context, problem_sink)


#按一份事件牌数据建牌，图片相对 dir_path。读文件与效果里自定义生成的牌共用这一份
static func build_event(data:Dictionary, dir_path:String, source_context:Variant = null, problem_sink:Callable = Callable(), from = null) -> BaseEvent:
	var source:Dictionary = LoadHelper.validate_source_context(source_context)
	if not source.ok:
		_report(data.get("card_name", ""), EffectDescriptorCheck.report_internal_problem("事件牌的加载来源已失效（%s）" % str(source.reason)), problem_sink)
		return null
	var event := BaseEvent.new(
		data["card_name"],
		dir_path + "/" + data["card_img"],
		LoadHelper.load_number(data["score"]),
		[],
		source.context == null
	)
	event._shown_name = data.get("shown_name", "")
	event._zoom_kind = LoadHelper.resolve_zoom_kind(data, "card_img")
	var declared:Array = data.get("effects", [])
	event.set_effects(LoadHelper.load_effects(declared, event, source_context))
	if event._effects.size() != declared.size():
		_report(data["card_name"], EffectDescriptorCheck.describe_effects_problem(declared, source_context, event), problem_sink)
		LoadHelper.discard_rejected_card(event)
		return null
	event.from = from
	event._card_back_img = LoadHelper.resolve_card_back(data.get("card_back_img", ""), dir_path, "event")
	LoadHelper.load_object_extras(event, data)
	if not LoadHelper.finalize_loaded_card(event, source_context):
		return null
	return event


static func _report(card_name:String, detail:Dictionary, problem_sink:Callable) -> void:
	if problem_sink.is_valid():
		problem_sink.call(EffectDescriptorCheck.card_problem(card_name, detail))
