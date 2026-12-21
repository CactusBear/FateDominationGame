class_name AskPlayerOption
extends RefCounted
const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

#效果执行到这一步时，让一名玩家从几个选项里选。
#只负责「建立这次选择并交给 EffectManager 暂停等待」：选完后做什么写在每个选项自己的 funcs 里，
#选项字段与效果自带 options 完全同一份解析（max_uses、select_cards、activation_requirements……都能用）。
#选项里的步骤与发起它的效果共用变量表和效果数字：能读前面算出的结果，后面的步骤也能读选项里算出的结果。
#返回建好的选择效果，调用方一般不用管它。
#player_id 为 -1 时是发动这条效果的玩家；max_choices 与效果的同名字段含义一致（1 单选，-1 不限）。
func exec(options:Array, shown_name:String = "", player_id:int = -1, max_choices:int = 1) -> BaseEffect:
	# 只承接已验函数帧的原来源；activating_eff 只提供父效果数据，不能签发来源。
	var execution:Dictionary = EffectManager.execution_context()
	if not execution.get("ok", false):
		return null
	var context:SessionContext = execution.get("context") as SessionContext
	if context == null:
		return null
	var source:BaseEffect = EffectManager.activating_eff
	var id:int = EffectManager.resolve_player_id(player_id)
	#构造会写入对象总表；未知成员必须在建立选择及解析选项前拒绝。
	if id != -1 and GameDataManager.find_player_data(id).is_empty():
		return null
	# 复用可信工厂，只改变来源接线；所有选择字段仍沿原来的赋值与解析路径。
	var declaration:Dictionary = {
		"effect_name": source._name + "_choice" if source != null else "ask_player_option",
		"shown_effect_name": shown_name if shown_name != "" else (str(source._shown_name) if source != null else ""),
		"time_points": [], "priority": 0, "is_pure_passive": false, "is_residue": false,
		"effect_numbers": [], "funcs": []
	}
	var produced:Array = LoadHelper.load_effects([declaration], null, context)
	if produced.size() != 1:
		return null
	var choice:BaseEffect = produced[0]

	choice.set_need_activate(false)
	choice.set_remove_after_trigger(true)
	choice._max_choices = max_choices
	if source != null:
		choice.from = source.from
		choice.set_using_numbers(source._using_numbers)
		choice.set_numbers(source.numbers)
		choice.set_trigger_time_points(source._trigger_time_points.duplicate())
	choice._options.assign(LoadHelper.load_effect_options(options, choice, context))
	ReplayChanges.track_container(choice._options)
	if choice._options.size() != options.size():
		#选项解析不出来等于这次选择无法建立：该步失败并提示，不能弹出“零个选项”。
		_report_choice_rejection(choice, [{"effect_name":choice._name, "options":options}], context, id)
		if not bool(EffectManager.runtime_guard_status().get("paused", false)):
			choice.discard_unpublished()
		return null
	if not EffectManager.register_effect(choice, id):
		#审计暂停保留恢复所需对象；普通拒绝只清理此次尚未发布的选择。
		if not bool(EffectManager.runtime_guard_status().get("paused", false)):
			choice.discard_unpublished()
		return null
	if not EffectManager.request_choice(choice, context):
		# 请求拒绝不等于已建立等待；沿用审计暂停的对象保留约定。
		if not bool(EffectManager.runtime_guard_status().get("paused", false)):
			EffectManager.unregister_effect(choice)
			choice.discard_unpublished()
		return null
	return choice


#建选择被拒时给触发玩家一条文案：卡名/效果名/选项名/操作名由共享描述层给出。
func _report_choice_rejection(choice:BaseEffect, declared:Array, context:SessionContext, player_id:int) -> void:
	var card_name:String = str(choice.from._name) if choice.from != null and "_name" in choice.from else ""
	var detail:Dictionary = EffectDescriptorCheck.describe_effects_problem(declared, context, choice)
	EffectManager.push_message(EffectDescriptorCheck.problem_text(EffectDescriptorCheck.card_problem(card_name, detail)), player_id)
