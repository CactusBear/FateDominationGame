extends Node

var _model = SessionGeneration.ModelBacking.new({
	"situations":[],
	"active_situation":null,
	"event_deck":[],
	"event_discard":[],
	"situation_discard":[],
	"areas":[]
})


const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

## 对局数据字段的统一写入口：写入后立即上报（与 GameProgress._write_progress 同一做法），字段全名为 MapData.<键>。
## 记录器拒绝写入时走「未记录报错」，带字段名与宿主上下文，不在这里悄悄丢掉。
func _write_deck(key:StringName, value) -> void:
	var before = _model.read(key, null)
	_model.write(key, value)
	if not ReplayChanges.track(self, "MapData." + str(key), before, value, "variant"):
		ReplayChanges.report_unrecorded(self, "MapData." + str(key))

var situations:Array:
	get: return _model.read(&"situations", [])
	set(value): _write_deck(&"situations", value)

#局势牌激活区(A2)：当前展示的局势牌，每回合一张
var active_situation:BaseSituation:
	get: return _model.read(&"active_situation", null)
	set(value): _write_deck(&"active_situation", value)

#事件牌库区(B1)。事件牌是全局共用的一副牌，不属于任何玩家。
#里面的牌是LoadEvent.events模板的克隆，模板本身不进场
var event_deck:Array:
	get: return _model.read(&"event_deck", [])
	set(value): _write_deck(&"event_deck", value)

#事件牌弃牌区：回合结束被弃置的事件牌进这里，供玩家回看本局出过哪些事件牌。
#不再直接 del()——销毁后历史就查不到了。里面的牌已离场、不参与任何规则判定
var event_discard:Array:
	get: return _model.read(&"event_discard", [])
	set(value): _write_deck(&"event_discard", value)

#局势牌弃牌区：同上，回合结束弃置的局势牌进这里
var situation_discard:Array:
	get: return _model.read(&"situation_discard", [])
	set(value): _write_deck(&"situation_discard", value)

var magic_workshop0:
	get: return _model.read(&"magic_workshop0", null)
	set(value): _model.write(&"magic_workshop0", value)
var magic_workshop1:
	get: return _model.read(&"magic_workshop1", null)
	set(value): _model.write(&"magic_workshop1", value)
var magic_workshop2:
	get: return _model.read(&"magic_workshop2", null)
	set(value): _model.write(&"magic_workshop2", value)
var magic_workshop3:
	get: return _model.read(&"magic_workshop3", null)
	set(value): _model.write(&"magic_workshop3", value)
#工房的额外席位：容量不限（效果放置不受人数限制），但不参与常规部署。
#常规移动本就进不来——它没有 _will_move_to 标记
var magic_workshop4:
	get: return _model.read(&"magic_workshop4", null)
	set(value): _model.write(&"magic_workshop4", value)

var magic_workshop:BaseMapArea:
	get: return _model.read(&"magic_workshop", null)
	set(value): _model.write(&"magic_workshop", value)

var miyama0:
	get: return _model.read(&"miyama0", null)
	set(value): _model.write(&"miyama0", value)
var miyama1:
	get: return _model.read(&"miyama1", null)
	set(value): _model.write(&"miyama1", value)
var miyama2:
	get: return _model.read(&"miyama2", null)
	set(value): _model.write(&"miyama2", value)

var miyama:BaseMapArea:
	get: return _model.read(&"miyama", null)
	set(value): _model.write(&"miyama", value)

var shinto0:
	get: return _model.read(&"shinto0", null)
	set(value): _model.write(&"shinto0", value)
var shinto1:
	get: return _model.read(&"shinto1", null)
	set(value): _model.write(&"shinto1", value)
var shinto2:
	get: return _model.read(&"shinto2", null)
	set(value): _model.write(&"shinto2", value)

var shinto:BaseMapArea:
	get: return _model.read(&"shinto", null)
	set(value): _model.write(&"shinto", value)

var scout0:
	get: return _model.read(&"scout0", null)
	set(value): _model.write(&"scout0", value)
#侦察的额外席位：容量不限，但不参与常规部署（侦察本来也不接受常规部署，这里把它写明确）
var scout1:
	get: return _model.read(&"scout1", null)
	set(value): _model.write(&"scout1", value)

var scout:BaseMapArea:
	get: return _model.read(&"scout", null)
	set(value): _model.write(&"scout", value)

var areas:Array:
	get: return _model.read(&"areas", [])
	set(value): _model.write(&"areas", value)

# 仅供观察视图使用，读档由档内地图重新提供，不写入规则对象图。
var map_images: Dictionary = {}

func _init():
	reset_board()


# 先完整构造，再替换回放根的固定引用。恢复入口直接安装档内对象图。
func reset_board(event_plan: Array = [], tiebreak_area_id: String = "", definition: Dictionary = {}, root: String = "") -> bool:
	if SessionGeneration.in_private_frame() or SessionGeneration.current_token().ok: return false
	const Factory = preload("res://scripts/system/map_board_factory.gd")
	if root.is_empty(): root = LoadHelper.get_data_dir()
	var prepared := Factory.original(root) if definition.is_empty() else Factory.for_session(definition)
	if not prepared.ok:
		push_error(prepared.error)
		return false
	var area_ids: Array = prepared.board.areas.map(func(area): return area._area_id)
	if not tiebreak_area_id.is_empty() and not area_ids.has(tiebreak_area_id):
		push_error("victory_tiebreak_area_id 引用了未知战区 %s" % tiebreak_area_id)
		return false
	for entry in event_plan:
		if not area_ids.has(entry.area_id):
			push_error("event_placements 引用了未知战区 %s" % entry.area_id)
			return false
	for key in prepared.board:
		_model.write(key, prepared.board[key])
	map_images = preload("res://scripts/system/map_images.gd").references(prepared.get("definition", definition))
	event_deck.clear()
	event_discard.clear()
	situations.clear()
	situation_discard.clear()
	active_situation = null
	return true

#重建事件牌库：把模板池深拷贝一份洗混，每局开始时调用。
#克隆是为了让场上的牌改不到模板，重开一局还能从模板重新发牌
func reset_event_deck(context:SessionContext = null) -> Dictionary:
	if SessionGeneration.in_private_frame(): return {"ok":false, "object":null, "context":context, "reason":&"unsupported_domain_runtime_factory"}
	var preflight:Dictionary = SessionGeneration.validate_context(context)
	if not preflight.ok: return {"ok":false, "context":context, "reason":preflight.reason}
	if not ShuffleArray.can_shuffle():
		return {"ok":false, "context":context, "reason":&"unknown_random_stream"}
	var copied:Dictionary = _copy_templates(LoadEvent.events, context)
	if not copied.ok: return copied
	var deck:Array = copied.object
	if ShuffleArray.new().exec(deck) == null:
		return {"ok":false, "context":context, "reason":&"unknown_random_stream"}
	var source:Dictionary = SessionGeneration.validate_context(context)
	if not source.ok: return {"ok":false, "context":context, "reason":source.reason}
	event_deck = deck
	#新的一局：上一局的弃牌区对象要销毁，只清数组会让它们永久残留在对象表里。
	#先清空并上报、再逐个销毁（先摘后删）：删除条目写出后弃牌区不能再引用它们
	var discarded_events:Array = event_discard.duplicate()
	event_discard.clear()
	ReplayChanges.track_container(event_discard)
	for event in discarded_events:
		if event is BaseObject:
			event.del()
	return {"ok":true, "context":context, "reason":&"current"}

#重建局势牌库：10张非高潮洗混，烧前2张，剩8张进A1。每局开始时调用。
#局势牌每张只用一次(8非高潮+3高潮=11回合)，抽走不回牌堆
func reset_situation_deck(context:SessionContext = null) -> Dictionary:
	if SessionGeneration.in_private_frame(): return {"ok":false, "object":null, "context":context, "reason":&"unsupported_domain_runtime_factory"}
	var preflight:Dictionary = SessionGeneration.validate_context(context)
	if not preflight.ok: return {"ok":false, "context":context, "reason":preflight.reason}
	if not ShuffleArray.can_shuffle():
		return {"ok":false, "context":context, "reason":&"unknown_random_stream"}
	var copied:Dictionary = _copy_templates(LoadSituation.situations, context)
	if not copied.ok: return copied
	var non_climax:Array = copied.object
	if ShuffleArray.new().exec(non_climax) == null:
		return {"ok":false, "context":context, "reason":&"unknown_random_stream"}
	if non_climax.size() > 2:
		situations = non_climax.slice(2)
	else:
		situations = non_climax
	active_situation = null
	#与事件牌弃牌区同一套：先清空并上报，再销毁上一局的弃牌
	var discarded_situations:Array = situation_discard.duplicate()
	situation_discard.clear()
	ReplayChanges.track_container(situation_discard)
	for situation in discarded_situations:
		if situation is BaseObject:
			situation.del()
	return {"ok":true, "context":context, "reason":&"current"}

# 只由此工厂从明确装载池生产；runtime 输入 C0 仍只继承/拒绝。
func _copy_templates(templates:Array, context:SessionContext) -> Dictionary:
	if SessionGeneration.in_private_frame(): return {"ok":false, "object":null, "context":context, "reason":&"unsupported_domain_runtime_factory"}
	var source:Dictionary = SessionGeneration.validate_context(context)
	if not source.ok: return {"ok":false, "object":null, "context":context, "reason":source.reason}
	for template in templates:
		if not LoadEvent.events.has(template) and not LoadSituation.situations.has(template) and not LoadSituation.climax_situations.values().has(template):
			return {"ok":false, "object":null, "context":context, "reason":&"untrusted_template"}
	var copier := CloneContext.new()
	if not copier.configure_template(context, templates):
		return {"ok":false, "object":null, "context":context, "reason":copier.failure_reason()}
	return copier.copy_result(templates, context)

func copy_event_templates(templates:Array, context:SessionContext) -> Dictionary:
	if SessionGeneration.in_private_frame(): return {"ok":false, "object":null, "context":context, "reason":&"unsupported_domain_runtime_factory"}
	for template in templates:
		if not LoadEvent.events.has(template):
			return {"ok":false, "object":null, "context":context, "reason":&"untrusted_template"}
	return _copy_templates(templates, context)


func copy_climax(template_id:String, context:SessionContext) -> Dictionary:
	if SessionGeneration.in_private_frame(): return {"ok":false, "object":null, "context":context, "reason":&"unsupported_domain_runtime_factory"}
	if not LoadSituation.climax_situations.has(template_id):
		return {"ok":false, "object":null, "context":context, "reason":&"missing_situation"}
	var copied:Dictionary = _copy_templates([LoadSituation.climax_situations[template_id]], context)
	if copied.ok: copied.object = copied.object[0]
	return copied

# 只提供原始写集 backing 与 D 映射；没有 owner install/commit。
func publication_backing() -> Dictionary:
	return _model.backing()

func bind_domain_model(domain:Variant, private_state:Dictionary) -> Dictionary:
	return _model.bind(domain, private_state)

func domain_model_status() -> Dictionary:
	return _model.resolve()
