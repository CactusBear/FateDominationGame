extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")
const Types = preload("res://scripts/system/effect_manager/types.gd")

const REGISTRATION_SUBJECT_META:StringName = &"effect_registration_subject"

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func _effect_origin_is_current(effect:BaseEffect) -> bool:
	return effect != null and effect.runtime_source_status().ok

func _effect_entry_is_current(effect:BaseEffect) -> bool:
	if not _effect_origin_is_current(effect): return false
	if effect.has_meta(REGISTRATION_SUBJECT_META) and effect.get_meta(REGISTRATION_SUBJECT_META).id != effect._trigger_player_id: return false
	return can_register_effect(effect, effect._trigger_player_id)

func _retain_registration_owner(effect:BaseEffect, subject:Types.PaymentSubject) -> void:
	for entry in rt.registration_owners.duplicate():
		if entry.effect.get_ref() == null: rt.registration_owners.erase(entry)
	rt.registration_owners.append({"effect":weakref(effect), "subject":subject})

func _registration_subject_is_current(effect:BaseEffect, player_id:int, data:Dictionary) -> bool:
	if rt.mod_payment._payment_session_token() == null: return false
	if not effect.has_meta(REGISTRATION_SUBJECT_META): return true
	var binding:Dictionary = effect.get_meta(REGISTRATION_SUBJECT_META)
	var subject = binding.subject.get_ref()
	return preload("res://scripts/system/session_generation.gd").validate_token(binding.session).ok and binding.id == player_id and subject != null and is_same(subject.data, data)

func can_register_effect(effect:BaseEffect, player_id:int) -> bool:
	if not _effect_origin_is_current(effect): return false
	var id:int = player_id
	if id == -1:
		id = int(effect.get_meta(REGISTRATION_SUBJECT_META).id) if effect.has_meta(REGISTRATION_SUBJECT_META) else effect._trigger_player_id
	var data:Dictionary = GameDataManager.find_player_data(id) if id != -1 else {}
	if id != -1 and data.is_empty(): return false
	return _registration_subject_is_current(effect, id, data)

func register_effect(effect:BaseEffect, player_id:int = -1) -> bool:
	if not can_register_effect(effect, player_id): return false
	if not rt.mod_guard_transactions._inherit_guard_transaction(effect): return false
	# 审计/同步回调返回后复验原来源，不用 current 刷新。
	if not can_register_effect(effect, player_id): return false
	var id:int = player_id if player_id != -1 else (int(effect.get_meta(REGISTRATION_SUBJECT_META).id) if effect.has_meta(REGISTRATION_SUBJECT_META) else effect._trigger_player_id)
	if id != -1 and not effect.has_meta(REGISTRATION_SUBJECT_META):
		var data:Dictionary = GameDataManager.find_player_data(id)
		var subject := Types.PaymentSubject.new(data)
		rt.mod_payment._payment_subject_bindings().append(subject)
		_retain_registration_owner(effect, subject)
		if not can_register_effect(effect, player_id): return false
		effect.set_meta(REGISTRATION_SUBJECT_META, {"session":effect.runtime_context().token(), "id":id, "subject":weakref(subject)})
	if player_id != -1:
		effect.set_trigger_player_id(player_id)
	if !rt.pub["effect_pool"].has(effect):
		rt.pub["effect_pool"].append(effect)
		ReplayChanges.track_container(rt.pub["effect_pool"])
	if player_id != -1:
		var pl_data:Dictionary = GameDataManager.find_player_data(player_id)
		var self_effects = pl_data["self_effects"] as Array
		if !self_effects.has(effect):
			self_effects.append(effect)
			ReplayChanges.track_container(self_effects)
	return true

func register_native_effect_result(effect:BaseEffect, player_id:int) -> Dictionary:
	var execution:Dictionary = rt.mod_execution_origin.execution_context()
	var context:SessionContext = execution.get("context")
	var frame:Dictionary = rt.function_frames.back() if execution.ok else {}
	var f:BaseFunc = frame.get("function")
	var supported:bool = f != null and f._instance != null and f._instance.get_script() == preload("res://scripts/system/operations/QueueOptionalEffectForPlayers.gd") and frame.has("loop") and frame.get("loop_owner") == f._instance and not rt.active_runs.is_empty() and rt.transaction_scope != null and rt.pub["pending_actions"].is_empty()
	# 不能用 Queue 的一张票给未知原生祖先或没有独立游标的 helper 背书。
	for ancestor in rt.function_frames:
		if is_same(ancestor, frame): break
		if rt.mod_native_guard_adapter._native_guard_adapter(ancestor) == &"" and (not ancestor.has("loop") or ancestor.get("loop_owner") != rt.mod_execution_origin._loop_frame_owner(ancestor)):
			supported = false
	if not supported:
		var accepted:bool = register_effect(effect, player_id)
		return {"status":"COMPLETED" if accepted else "REJECTED", "original_context":context, "reason":"" if accepted else "registration_refused", "continuation":null}
	if not frame.has("queue_origin"):
		frame["queue_origin"] = rt.mod_execution_origin._capture_wait_origin(frame.effect, context, rt.transaction_scope.root)
		frame["queue_scope"] = rt.transaction_scope
	if not _queue_registration_is_current(frame):
		rt.mod_native_guard_adapter._set_native_guard_outcome(frame, "REJECTED", "stale_queue_owner")
		rt.mod_execution_origin._reject_execution_source(context, &"stale_queue_owner")
		return frame.control
	var pending:Dictionary = frame.get("native_registration", {})
	if pending.is_empty():
		pending = {"effect":effect, "player_id":player_id, "retry_child":false,
			"parent":rt.active_runs.back().run.effect}
		frame["native_registration"] = pending
	if not is_same(pending.effect, effect) or pending.player_id != player_id or not can_register_effect(effect, player_id):
		frame.erase("native_registration")
		return {"status":"REJECTED", "original_context":context, "reason":"registration_refused", "continuation":null}
	var accepted:bool = true
	# inherit 已保留原 checkpoint 绑定，但失败的 child 审计必须以同一原 parent 重试。
	if pending.retry_child:
		accepted = rt.transaction_scope.audit("child", effect, "", pending.parent)
		if not accepted: rt.mod_guard_transactions._guard_audit_failed(effect)
	if accepted:
		pending.retry_child = false
		accepted = register_effect(effect, player_id)
	if accepted:
		if not _queue_registration_is_current(frame):
			rt.mod_native_guard_adapter._set_native_guard_outcome(frame, "REJECTED", "stale_queue_owner")
			rt.mod_execution_origin._reject_execution_source(context, &"stale_queue_owner")
			return frame.control
		frame.erase("native_registration")
		return {"status":"COMPLETED", "original_context":context, "reason":"", "continuation":null}
	if rt.runtime_guard.paused and rt.runtime_guard.reason == "audit_write_failed":
		pending.retry_child = is_same(rt.guard_transactions.get(effect), rt.transaction_scope)
		rt.mod_native_guard_adapter._set_native_guard_outcome(frame, "PENDING", "audit_write_failed")
		return frame.control
	frame.erase("native_registration")
	return {"status":"REJECTED", "original_context":context, "reason":"registration_refused", "continuation":null}

func _queue_registration_is_current(frame:Dictionary) -> bool:
	if not rt.mod_execution_origin._wait_origin_is_current(frame.get("queue_origin", {})): return false
	var scope = frame.get("queue_scope")
	if scope == null or scope.settled or not is_same(rt.guard_transactions.get(frame.effect), scope) or not is_same(scope.root, frame.queue_origin.root): return false
	var pending:Dictionary = frame.get("native_registration", {})
	if not pending.is_empty():
		if not rt.mod_execution_origin._effect_execution_status(pending.effect, frame.context).ok or not can_register_effect(pending.effect, pending.player_id): return false
		if pending.retry_child and not is_same(rt.guard_transactions.get(pending.effect), scope): return false
	return true

func register_effects(effects:Array, player_id:int = -1) -> bool:
	# 成员/身份拒绝在任何子项副作用之前发生；审计失败仍由原恢复门负责。
	for effect in effects:
		if effect is BaseEffect and not can_register_effect(effect, player_id): return false
	if player_id != -1 and GameDataManager.find_player_data(player_id).is_empty(): return false
	for effect in effects:
		if effect is BaseEffect and not register_effect(effect, player_id): return false
	return true

func capture_restored_cleanup(bindings:Dictionary, context:SessionContext) -> void:
	if not preload("res://scripts/system/session_generation.gd").validate_context(context).ok: return
	var objects:Dictionary = {}
	var arrays:Array = []
	for value in bindings.values():
		if value is BaseEffect: objects[value] = true
		elif value is Array: arrays.append(value)
	rt.restored_cleanup.clear()
	for data in GameData.player_data_library.values():
		if not data is Dictionary: continue
		var owned = data.get("self_effects")
		if not owned is Array: continue
		var found := false
		for array in arrays:
			if is_same(array, owned):
				found = true
				break
		if not found: continue
		for effect in owned:
			if effect is BaseEffect and objects.has(effect):
				if not rt.restored_cleanup.has(effect): rt.restored_cleanup[effect] = []
				var owners:Array = rt.restored_cleanup[effect]
				var duplicate := false
				for old in owners:
					if is_same(old, owned): duplicate = true
				if not duplicate: owners.append(owned)

func unregister_effect(effect:BaseEffect):
	if effect == null:
		return
	if rt.pub["effect_pool"].has(effect):
		rt.pub["effect_pool"].erase(effect)
		ReplayChanges.track_container(rt.pub["effect_pool"])
	rt.pub["_waiting_origins"].erase(effect)
	rt.pub["decision_queue"].erase(effect)
	rt.pub["activation_pool"].erase(effect)
	rt.pub["matched_time_points"].erase(effect)
	if rt.pub["waiting_effect"] == effect:
		rt.pub["waiting_effect"] = null
	if rt.pub["waiting_selection"] == effect:
		rt.pub["waiting_selection"] = null
		rt.pub["_waiting_selection_option"] = -1
		rt.pub["_pending_selection_choice"].erase(effect)
	if rt.pub["waiting_location"] == effect:
		rt.pub["waiting_location"] = null
		rt.pub["_pending_location_choice"].erase(effect)
	if rt.pub["waiting_players"] == effect:
		rt.pub["waiting_players"] = null
		rt.pub["_pending_player_choice"].erase(effect)
	# 注销是精确对象清理，不要求旧来源有效；不查当前同 ID，也不擦绑定以便重登记洗票。
	var restored:Array = rt.restored_cleanup.get(effect, [])
	rt.restored_cleanup.erase(effect)
	for owned in restored:
		if owned.has(effect):
			owned.erase(effect)
			ReplayChanges.track_container(owned)
	if effect.has_meta(REGISTRATION_SUBJECT_META):
		var binding:Dictionary = effect.get_meta(REGISTRATION_SUBJECT_META)
		var subject = binding.subject.get_ref()
		if subject != null:
			var owned:Array = subject.data["self_effects"] as Array
			if owned.has(effect):
				owned.erase(effect)
				ReplayChanges.track_container(owned)

func can_transfer_effect(effect:BaseEffect, player_id:int) -> bool:
	if not _effect_origin_is_current(effect) or rt.mod_payment._payment_session_token() == null: return false
	if GameDataManager.find_player_data(player_id).is_empty(): return false
	if not effect.has_meta(REGISTRATION_SUBJECT_META): return true
	var binding:Dictionary = effect.get_meta(REGISTRATION_SUBJECT_META)
	return preload("res://scripts/system/session_generation.gd").validate_token(binding.session).ok

func transfer_effect(effect:BaseEffect, player_id:int) -> bool:
	if not can_transfer_effect(effect, player_id): return false
	unregister_effect(effect)
	effect.remove_meta(REGISTRATION_SUBJECT_META)
	return register_effect(effect, player_id)

func sync_loaded_effect_pool():
	# 模板池不是资格；批量复用预检，避免混合旧来源时先登记前项。
	register_effects(GameData.effects)
