extends RefCounted


static func perform(r, kind: String, args: Array = [], receipt: Dictionary = {}):
	if not begin_perform(r, kind, args): return null
	var serial:int = r._recording_serial
	var result = execute(r, kind, args, r._context, receipt)
	finish_perform(r, serial)
	return result


static func perform_async(r, kind:String, args:Array, tree:SceneTree):
	if kind not in ["ai_turn", "answer_effect", "answer_card", "answer_player", "answer_location"] or tree == null or tree != GameProgress.get_tree():
		r.error = "无效的分帧录制动作或场景树"
		return null
	if not begin_perform(r, kind, args): return null
	var serial:int = r._recording_serial
	var result = await execute_async(r, kind, args, tree)
	finish_perform(r, serial)
	return result


static func begin_perform(r, kind:String, args:Array) -> bool:
	if r._maintenance_busy or not r._confirm_audit(): return false
	if not SessionGeneration.validate_context(r._context).get("ok", false):
		r.error = "存档来源已失效"
		return false
	if not r._recording or not r.error.is_empty(): return false
	if r._change_step > 0: return false
	if not allowed(r, kind):
		r.error = "未知存档操作: " + kind
		return false
	# NetIds 仅属于本次运行。另存变化流中的稳定编号，未登记的引用不能猜测。
	var refs := {}
	var packed = r.ids.encode_action(args,func(id:int, obj:Object): refs[id] = r._changes._known_id(obj))
	if not r.ids.error.is_empty():
		r.error = r.ids.error
		return false
	if not close_prior_system_step(r): return false
	var action_seed:int = r._entropy.randi()
	var guard_management:bool = kind in ["guard_skip", "guard_continue"]
	if not guard_management: r.RuleRandom.start_seed(action_seed)
	var random_before:Dictionary = r.RuleRandom.snapshot()
	r._change_step = r._changes.begin_step(kind, -1, 0, {"action": kind, "args": packed, "archive_refs":refs, "seed": action_seed,
		"origin": r.get_meta('command_origin',{}), "random": random_before, "random_version": r.RuleRandom.stream_version(), "random_mode": r.RuleRandom.capability().get("mode", "unknown")})
	if r._change_step <= 0:
		if r.error.is_empty(): r.error = r._changes.error if not r._changes.error.is_empty() else "无法开始录制动作"
		return false
	return true


static func finish_perform(r, serial:int) -> void:
	if serial != r._recording_serial or not r._recording: return
	if r._change_step > 0:
		EffectManager.report_execution_scene()
		r._changes.end_step(r._change_step)
		r._change_step = 0
	r._release_written_steps()
	if not r._changes.error.is_empty() and r.error.is_empty(): r.error = r._changes.error
	r._confirm_audit()


static func execute_async(r, kind:String, args:Array, tree:SceneTree):
	if not SessionGeneration.validate_context(r._context).get("ok", false):
		r.error = "存档来源已失效"
		return null
	if not valid_args(r, kind, args):
		r.error = "存档操作参数无效: " + kind
		return null
	match kind:
		"ai_turn":
			await r.driver.run_bot_turn_async(int(args[0]), tree)
			return null
		"answer_effect": return await r.driver.answer_effect_async(EffectManager.get_pending_active_effect(), tree)
		"answer_card": return await r.driver.answer_selection_async("cards", EffectManager.get_pending_card_selection(), tree)
		"answer_player": return await r.driver.answer_selection_async("players", EffectManager.get_pending_player_selection(), tree)
		"answer_location": return await r.driver.answer_selection_async("location", EffectManager.get_pending_location_selection(), tree)
	return null


static func allowed(r, kind: String) -> bool:
	return kind in r.COMMANDS or kind in ["guard_skip", "guard_continue", "ai_turn", "answer_effect", "answer_card", "answer_player", "answer_location", "set_broadcast_enabled"]


static func subject_source(args: Array, source: SessionContext) -> SessionContext:
	if args.is_empty() or not args[0] is Object:
		return source
	var origin: Dictionary = SessionGeneration.origin_of(args[0])
	if not origin.get("ok", false):
		return source
	var own: SessionContext = origin.get("context")
	return own if own != null and is_same(own.token(), source.token()) else source


static func execute(r, kind: String, args: Array, source_context: SessionContext = null, receipt: Dictionary = {}):
	var source: SessionContext = source_context if source_context != null else r._context
	if not SessionGeneration.validate_context(source).get("ok", false):
		r.error = "存档来源已失效"
		return null
	if not valid_args(r, kind, args):
		r.error = "存档操作参数无效: " + kind
		return null
	if kind in r.COMMANDS:
		if kind == "end_current_player_action":
			return GameProgress.end_current_player_action(source, args[0] if not args.is_empty() else false)
		var forwarded: Array = args.duplicate()
		if kind in ["submit_group", "request_manual_activation", "set_card_concealed", "deploy", "move", "deploy_to_area", "submit_option_choice", "submit_active_choice", "cancel_pending_choice", "submit_card_selection", "submit_player_selection", "submit_location_selection"]:
			forwarded.append(subject_source(args, source))
		if kind == "submit_group":
			forwarded.append(receipt)
		return r.commands.callv(kind, forwarded)
	if kind in ["guard_skip", "guard_continue"]:
		var before:Dictionary = EffectManager.runtime_guard_status()
		var accepted:bool = EffectManager.skip_runtime_guard() if kind == "guard_skip" else EffectManager.resume_runtime_guard()
		if accepted and args.size() == 3:
			GameLog.record("room_management", args[0], -1, "", null, [kind],
				{"action":kind, "peer":args[1], "view_seq":args[2],
				"paused_before":before.paused, "paused_after":EffectManager.runtime_guard_status().paused})
		return accepted
	match kind:
		"set_broadcast_enabled":
			GameProgress.battle_broadcast_requires_confirm = args[0]
		"ai_turn":
			r.driver.run_bot_turn(int(args[0]))
		"answer_effect":
			return r.driver.answer_effect(EffectManager.get_pending_active_effect())
		"answer_card":
			return r.driver.answer_card(EffectManager.get_pending_card_selection())
		"answer_player":
			return r.driver.answer_player(EffectManager.get_pending_player_selection())
		"answer_location":
			return r.driver.answer_location(EffectManager.get_pending_location_selection())
	return null


static func valid_args(r, kind: String, args: Array) -> bool:
	if kind == "end_current_player_action":
		return args.is_empty() or (args.size() == 1 and args[0] is bool)
	if kind in ["guard_skip", "guard_continue"]:
		return args.is_empty() or (args.size() == 3 and args[0] is int and args[0] >= -1 and args[1] is int and args[1] > 0 and args[2] is int and args[2] >= 0)
	if kind == "ai_turn":
		return args.size() == 1 and args[0] is int and GameData.player_data_library.has(args[0])
	if kind == "set_broadcast_enabled":
		return args.size() == 1 and args[0] is bool
	if kind.begins_with("answer_"):
		return args.is_empty()
	for method in r.commands.get_method_list():
		if str(method.name) != kind:
			continue
		var declared: Array = method.args
		if args.size() > declared.size() or args.size() < declared.size() - method.default_args.size():
			return false
		for i in range(args.size()):
			var type: int = declared[i].type
			if type == TYPE_NIL:
				continue
			if type == TYPE_OBJECT:
				if args[i] == null:
					continue
				var classes := {"BaseCard": BaseCard, "BaseEffect": BaseEffect, "BaseLocation": BaseLocation, "BaseMapArea":BaseMapArea}
				if not classes.has(str(declared[i].class_name)) or not is_instance_of(args[i], classes[str(declared[i].class_name)]):
					return false
			elif typeof(args[i]) != type:
				return false
		return true
	return false


## 必须在动作种子生成前关上一系统步；普通命令与帧步使用同一边界。
static func close_prior_system_step(r) -> bool:
	r._release_written_steps()
	if r._changes.error.is_empty(): return true
	r.error = r._changes.error
	return false

static func pulse(r) -> void:
	if r._maintenance_busy or not r._confirm_audit(): return
	if not r._recording or not r.error.is_empty():
		return
	if r._change_step > 0: return
	if not close_prior_system_step(r): return
	var serial:int = r._recording_serial
	var action_seed: int = r._entropy.randi()
	var frame_random_before:Dictionary = r.RuleRandom.snapshot()
	r._change_step = r._changes.begin_step("frames", -1, 0, {"action": "frames", "seed": action_seed, "random": frame_random_before})
	r.RuleRandom.start_seed(action_seed)
	await GameProgress.get_tree().process_frame
	await GameProgress.get_tree().process_frame
	if serial != r._recording_serial or not r._recording:
		if r._change_step > 0: r._changes.end_step(r._change_step)
		r._change_step = 0
		return
	EffectManager.report_execution_scene()
	r._changes.end_step(r._change_step)
	r._change_step = 0
	r._release_written_steps()
	if not r._changes.error.is_empty() and r.error.is_empty():
		r.error = r._changes.error
	r._confirm_audit()
