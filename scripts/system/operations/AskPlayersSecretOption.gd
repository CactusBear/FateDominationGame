class_name AskPlayersSecretOption
extends RefCounted

const OperationRouter = preload("res://scripts/system/operation_router.gd")
const ReplayChanges = preload("res://scripts/match/change_recorder.gd")

#让多名玩家各自秘密地从同一组选项里选一项（猜拳、预测、宣言……）。
#每人一次独立的选择，按传入顺序依次询问；谁选了哪一项写进 results（{玩家id : 选项下标}），返回的也就是它，
#后面的步骤用 get_dictionary_value / match_func / compare_number 比较结果。放弃选择的玩家不在 results 里。
#选项格式与 ask_player_option 相同，选项自己的 funcs 照常结算（变量表与发起效果共用）。
#reveal 为 true 时，全员选完后公开每人的选择；为 false 时只留在规则日志里，界面不显示。
#选择过程中的"选项使用"事实带 secret_choice 标签，战报据此不公开
func exec(players:Array, options:Array, shown_name:String = "", reveal:bool = false) -> Dictionary:
	var results:Dictionary = {}
	var names:Array = []
	for opt in options:
		names.append(str(opt.get("shown_option_name", "")) if opt is Dictionary else "")
	for raw_id in players:
		var id:int = int(raw_id)
		if !GameData.player_data_library.has(id):
			continue
		var marked:Array = []
		for i in range(options.size()):
			var opt = options[i]
			var copied:Dictionary = (opt as Dictionary).duplicate(true) if opt is Dictionary else {}
			var tags:Array = (copied.get("tags", []) as Array).duplicate()
			if !tags.has("secret_choice"):
				tags.append("secret_choice")
			copied["tags"] = tags
			# 深复制选项后才接入共享结果；写回随选项一起经可信工厂创建。
			var funcs:Array = copied.get("funcs", [])
			funcs.append({"func_name":"set_dictionary_value", "parameters":[results, id, i]})
			copied["funcs"] = funcs
			marked.append(copied)
		OperationRouter.exec_registered("ask_player_option", [marked, shown_name, id])
	if reveal:
		var execution:Dictionary = EffectManager.execution_context()
		if not execution.get("ok", false): return results
		var context:SessionContext = execution.get("context")
		var declaration:Dictionary = {
			"effect_name":"secret_choice_reveal", "time_points":[], "priority":0,
			"is_pure_passive":true, "is_residue":false, "need_activate":false, "effect_numbers":[],
			"funcs":[
				{"func_name":"format_player_results", "parameters":[results,names,shown_name], "var_index":0},
				{"func_name":"show_message", "parameters":[{"self_var":0},-1]}
			]
		}
		var produced:Array = LoadHelper.load_effects([declaration], null, context)
		if produced.size() != 1:
			var hit_source:BaseEffect = EffectManager.activating_eff
			var card_name:String = str(hit_source.from._name) if hit_source != null and hit_source.from != null and "_name" in hit_source.from else ""
			var detail:Dictionary = EffectDescriptorCheck.describe_effects_problem([declaration], context)
			EffectManager.push_message(EffectDescriptorCheck.problem_text(EffectDescriptorCheck.card_problem(card_name, detail)), EffectManager.resolve_player_id(-1))
			return results
		var closing:BaseEffect = produced[0]
		closing.set_remove_after_trigger(true)
		var source:BaseEffect = EffectManager.activating_eff
		var registered:bool = EffectManager.register_effect(closing, source._trigger_player_id)
		if not (registered and EffectManager.request_choice(closing, context, false)):
			if not bool(EffectManager.runtime_guard_status().get("paused", false)):
				if registered: EffectManager.unregister_effect(closing)
				closing.discard_unpublished()
	return results
