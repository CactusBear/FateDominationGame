extends RefCounted

const ChoiceContinuation = preload("res://scripts/system/effect_choice_continuation.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

const EXECUTION_SOURCE_RESULT_META:StringName = &"effect_execution_source_result"

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func execution_context() -> Dictionary:
	if rt.function_frames.is_empty():
		return {"ok":false, "context":null, "reason":&"unbound_origin"}
	var frame:Dictionary = rt.function_frames.back()
	var status:Dictionary = _function_origin_status(frame.get("function"), frame.get("effect"), frame.get("context"))
	if not status.ok: return {"ok":false, "context":null, "reason":status.reason}
	if frame.get("source_rejected", false):
		return {"ok":false, "context":null, "reason":frame.get("source_reason", &"unbound_origin")}
	return {"ok":true, "context":frame.context, "reason":&"current"}

func execution_runtime_snapshot() -> Dictionary:
	return {"functions": rt.function_frames, "runs": rt.active_runs, "suspended_functions": rt.guard_frames, "suspended_run": rt.guard_run, "guard_continuations": rt.guard_continuations}

func _capture_wait_origin(effect:BaseEffect, context:SessionContext, root:BaseEffect = null, members = null, areas = null) -> Dictionary:
	if members == null: members = GameData.player_data_library
	if areas == null: areas = MapData.areas
	if not _effect_execution_status(effect, context).ok: return {}
	if effect._trigger_player_id == -1: return {}
	var owner:Dictionary = members.get(effect._trigger_player_id,{})
	if owner.is_empty() or not rt.mod_effect_registry._registration_subject_is_current(effect,effect._trigger_player_id,owner): return {}
	if root == null: root = effect
	if not _effect_execution_status(root, context).ok: return {}
	if root._trigger_player_id == -1: return {}
	var root_owner:Dictionary = members.get(root._trigger_player_id,{})
	if root_owner.is_empty() or not rt.mod_effect_registry._registration_subject_is_current(root,root._trigger_player_id,root_owner): return {}
	var topology:Array = []
	for area in areas:
		var seats:Array = []
		for location in area._locations:
			seats.append({"location":location, "players":location._players})
		topology.append({"area":area, "locations":area._locations.duplicate(), "container":area._locations, "seats":seats})
	return {"context":context, "root":root, "effect":effect, "root_trigger":root._trigger_player_id, "root_owner":root_owner,
		"owner":owner, "trigger":effect._trigger_player_id, "owner_location":owner.get("location"),
		"members":members.duplicate(), "member_container":members, "map":topology, "map_container":areas,
		"targets":effect._selected_players.duplicate(), "target":effect._selected_player,
		"location":effect._selected_location, "cards":effect._selected_cards.duplicate()}

func _wait_origin_is_current(origin:Dictionary) -> bool:
	var context:SessionContext = origin.get("context")
	if not SessionGeneration.validate_context(context).ok: return false
	var effect:BaseEffect = origin.get("effect")
	if not _effect_execution_status(effect, context).ok or not rt.mod_effect_registry._effect_entry_is_current(effect): return false
	var root:BaseEffect = origin.get("root")
	if not _effect_execution_status(root, context).ok or not rt.mod_effect_registry._effect_entry_is_current(root): return false
	if root._trigger_player_id != origin.get("root_trigger") or not is_same(origin.get("root_owner"), GameDataManager.find_player_data(root._trigger_player_id)): return false
	if not is_same(origin.get("member_container"), GameData.player_data_library): return false
	if effect._trigger_player_id == -1 or effect._trigger_player_id != origin.get("trigger"): return false
	if not is_same(origin.get("owner"), GameDataManager.find_player_data(effect._trigger_player_id)): return false
	var members:Dictionary = origin.get("members", {})
	if members.size() != GameData.player_data_library.size(): return false
	for id in members:
		if not is_same(members[id], GameDataManager.find_player_data(id)): return false
	var topology:Array = origin.get("map", [])
	if not is_same(origin.get("map_container"), MapData.areas) or topology.size() != MapData.areas.size(): return false
	for index in range(topology.size()):
		var saved:Dictionary = topology[index]
		if not is_same(saved.area, MapData.areas[index]) or not is_same(saved.container, saved.area._locations) or saved.locations != saved.area._locations: return false
		for seat in saved.seats:
			if not is_same(seat.players, seat.location._players): return false
	return true

func _waiting_source_is_current(effect:BaseEffect) -> bool:
	if effect == null or not rt.pub["_waiting_origins"].has(effect): return false
	var origin:Dictionary = rt.pub["_waiting_origins"][effect]
	if not _wait_origin_is_current(origin): return false
	if not is_same(origin.owner_location, origin.owner.get("location")): return false
	return effect._selected_player == origin.target and effect._selected_players == origin.targets and effect._selected_cards == origin.cards and is_same(effect._selected_location, origin.location)

func _discard_exact_wait(effect:BaseEffect) -> bool:
	if effect == null: return false
	var found:bool = rt.pub["waiting_effect"] == effect or rt.pub["waiting_selection"] == effect or rt.pub["waiting_players"] == effect or rt.pub["waiting_location"] == effect or rt.pub["_paused_runs"].has(effect)
	if rt.pub["waiting_effect"] == effect: rt.pub["waiting_effect"] = null
	if rt.pub["waiting_selection"] == effect:
		rt.pub["waiting_selection"] = null
		rt.pub["_waiting_selection_option"] = -1
	if rt.pub["waiting_players"] == effect: rt.pub["waiting_players"] = null
	if rt.pub["waiting_location"] == effect: rt.pub["waiting_location"] = null
	rt.pub["_pending_selection_choice"].erase(effect)
	rt.pub["_pending_player_choice"].erase(effect)
	rt.pub["_pending_location_choice"].erase(effect)
	rt.pub["_pending_choices"].erase(effect)
	if rt.pub["_paused_runs"].has(effect): ChoiceContinuation.discard(rt.pub["_paused_runs"][effect].run)
	rt.pub["_paused_runs"].erase(effect)
	rt.pub["decision_queue"].erase(effect)
	rt.pub["activation_pool"].erase(effect)
	rt.pub["_waiting_origins"].erase(effect)
	return found

func _saved_frames_are_current(frames:Array) -> bool:
	for frame in frames:
		if frame == null: continue
		if not frame is Dictionary: return false
		if not _function_origin_status(frame.get("function"), frame.get("effect"), frame.get("context")).ok: return false
		if frame.get("source_rejected", false): return false
		if frame.has("queue_origin") and not rt.mod_effect_registry._queue_registration_is_current(frame): return false
		if frame.has("loop") and not SessionGeneration.validate_context(frame.loop.get("context")).ok: return false
	return true

func _paused_source_is_current(paused:Dictionary) -> bool:
	var run:Dictionary = paused.get("run", {})
	if not ChoiceContinuation.valid(run) or not _saved_frames_are_current(ChoiceContinuation.frames(run)): return false
	if run.get("source_rejected", false) or not _effect_execution_status(run.get("effect"), run.get("context")).ok: return false
	if not _wait_origin_is_current(paused.get("origin", {})): return false
	for choice in paused.get("queue", []):
		if not _waiting_source_is_current(choice): return false
	return true

func execution_source_status() -> Dictionary:
	return rt.host.get_meta(EXECUTION_SOURCE_RESULT_META, {"ok":false, "context":null, "reason":&"unbound_origin"}).duplicate()

func _effect_execution_status(effect:BaseEffect, context:SessionContext) -> Dictionary:
	var status:Dictionary = SessionGeneration.validate_context(context)
	if not status.ok: return status
	if effect == null: return {"ok":false, "reason":&"unbound_origin"}
	status = effect.runtime_source_status()
	if not status.ok: return status
	if not is_same(effect.runtime_context().token(), context.token()):
		return {"ok":false, "reason":&"stale_session"}
	return {"ok":true, "reason":&"current"}

func _function_origin_status(f:BaseFunc, effect:BaseEffect, context:SessionContext) -> Dictionary:
	var status:Dictionary = _effect_execution_status(effect, context)
	if not status.ok: return status
	if f == null: return {"ok":false, "reason":&"unbound_origin"}
	return f.runtime_source_status(effect, context)

func _reject_execution_source(context:SessionContext, reason:StringName) -> void:
	rt.host.set_meta(EXECUTION_SOURCE_RESULT_META, {"ok":false, "context":context, "reason":reason})
	# 仅污染同一来源根，不误杀同步重入中独立创建的新局根。
	for frame in rt.function_frames:
		var original:SessionContext = frame.get("context")
		if original != null and context != null and is_same(original.token(), context.token()):
			frame["source_rejected"] = true
			frame["source_reason"] = reason
	for active in rt.active_runs:
		var original:SessionContext = active.run.get("context")
		if original != null and context != null and is_same(original.token(), context.token()):
			active.run["source_rejected"] = true
			active.run["source_reason"] = reason

func _accept_function_source(f:BaseFunc, effect:BaseEffect, context:SessionContext) -> bool:
	var status:Dictionary = _function_origin_status(f, effect, context)
	# 来源先验；能力门复用 BaseFunc，不另造动态方法许可或白名单。
	if status.ok: status = f.execution_capability_status()
	if not status.ok:
		_reject_execution_source(context, status.reason)
		return false
	for frame in rt.function_frames:
		if frame.get("source_rejected", false) and frame.get("context") != null and is_same(frame.context.token(), context.token()): return false
	return true

func _accept_run_source(run:Dictionary) -> bool:
	var context:SessionContext = run.get("context")
	var status:Dictionary = _effect_execution_status(run.get("effect"), context)
	if run.get("source_rejected", false) or not status.ok:
		var reason:StringName = run.get("source_reason", status.reason)
		run["source_rejected"] = true
		run["source_reason"] = reason
		_reject_execution_source(context, reason)
		return false
	return true

func _captured_function_context(context:SessionContext) -> SessionContext:
	if context != null: return context
	return rt.function_frames.back().get("context") if not rt.function_frames.is_empty() else null

func _loop_frame_owner(frame:Dictionary) -> Object:
	var f:BaseFunc = frame.get("function")
	return f._instance if f != null and f._instance != null else frame.get("callable", Callable()).get_object()

func record_loop_state(state:Dictionary, owner:Object) -> Dictionary:
	var captured:Dictionary = execution_context()
	if not captured.ok: return {}
	state["context"] = captured.context
	if not rt.function_frames.is_empty():
		var frame:Dictionary = rt.function_frames.back()
		# 辅助对象没有独立调用帧，不能覆盖或领取原生调用者的续行游标。
		if _loop_frame_owner(frame) != owner:
			return state
		if frame.get("resuming", false) and frame.has("loop"):
			var valid:Dictionary = SessionGeneration.validate_context(frame.loop.get("context"))
			if not valid.ok:
				_reject_execution_source(frame.loop.get("context"), valid.reason)
				return {}
			return frame.loop
		frame["loop_owner"] = owner
		frame["loop"] = state
	return state

func loop_choice_pending() -> bool:
	return not rt.active_runs.is_empty() and not rt.function_frames.is_empty() and ChoiceContinuation.owns_frame(rt.active_runs.back().run, rt.function_frames.back())

func pause_loop_for_choice(state:Dictionary) -> bool:
	if rt.pub["_pending_choices"].is_empty() or rt.active_runs.is_empty() or rt.function_frames.is_empty() or rt.runtime_guard.paused or not rt.pub["pending_actions"].is_empty(): return false
	if not is_same(rt.function_frames.back().get("loop"), state): return false
	var run:Dictionary = rt.active_runs.back().run
	if not _accept_run_source(run) or not _saved_frames_are_current(rt.function_frames): return false
	for frame in rt.function_frames:
		if not frame.has("loop") or not is_same(frame.get("loop_owner"), _loop_frame_owner(frame)): return false
	return ChoiceContinuation.capture(run, rt.function_frames)
