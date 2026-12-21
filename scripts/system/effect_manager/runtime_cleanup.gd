extends RefCounted

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func reset_runtime() -> Dictionary:
	var generation:Dictionary = preload("res://scripts/system/session_generation.gd").begin_generation(&"EffectManager.reset_runtime")
	if not generation.ok:
		return {"ok":false, "context":null, "reason":generation.reason}
	var derived:Dictionary = preload("res://scripts/system/session_generation.gd").derive_context(generation.token, &"EffectManager.reset_runtime")
	if not derived.ok: return derived
	# 旧域已撤销才释放主体载体；同域清理不能释放仍合法的 identity。
	if rt.host.has_meta(rt.mod_payment.PAYMENT_BINDINGS_META): rt.host.remove_meta(rt.mod_payment.PAYMENT_BINDINGS_META)
	return clear_runtime_in_context(derived.context)

func clear_runtime_in_context(context:Variant) -> Dictionary:
	if not context is SessionContext:
		return {"ok":false, "context":null, "reason":&"unbound_origin"}
	var valid:Dictionary = preload("res://scripts/system/session_generation.gd").validate_context(context)
	if not valid.ok: return {"ok":false, "context":null, "reason":valid.reason}
	if not _clear_runtime_values(context, false):
		valid = preload("res://scripts/system/session_generation.gd").validate_context(context)
		return {"ok":false, "context":null, "reason":valid.reason}
	return {"ok":true, "context":context, "reason":&"current"}

func clear_runtime_after_invalidation() -> Dictionary:
	if preload("res://scripts/system/session_generation.gd").current_token().ok:
		return {"ok":false, "context":null, "reason":&"session_not_closed"}
	if rt.host.has_meta(rt.mod_payment.PAYMENT_BINDINGS_META): rt.host.remove_meta(rt.mod_payment.PAYMENT_BINDINGS_META)
	if not _clear_runtime_values(null, true):
		return {"ok":false, "context":null, "reason":&"session_changed"}
	return {"ok":true, "context":null, "reason":&"invalidated"}

func _runtime_cleanup_is_current(context:Variant, closed:bool) -> bool:
	if closed: return not preload("res://scripts/system/session_generation.gd").current_token().ok
	return preload("res://scripts/system/session_generation.gd").validate_context(context).ok

func _clear_runtime_values(context:Variant, closed:bool) -> bool:
	if not _runtime_cleanup_is_current(context, closed): return false
	GameLog.reset_fact_delivery()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.guard_transactions.clear()
	rt.rollback_requests.clear()
	rt.after_rollback_actions.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.transaction_scope = null
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.continuation_transactions.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.batch_transactions.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.runtime_guard.configure({"enabled": false, "steps": 0, "seconds": 0.0})
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.guard_run.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.guard_frames.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.resume_frames.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	AbilityRestrictions.entries.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	# 自定义属性是静态表，与禁用表同口径随整局清理，免得上一局注册的属性留到下一局（D90.19-79）。
	Attributes.custom_attributes.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.guard_continuations.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.draining_guard_continuations = false
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["effect_pool"].clear()
	ReplayChanges.track_container(rt.pub["effect_pool"])
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["activating_eff"] = null
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["decision_queue"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["activation_pool"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["waiting_effect"] = null
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["waiting_selection"] = null
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["waiting_location"] = null
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["waiting_players"] = null
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_waiting_selection_option"] = -1
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_pending_selection_choice"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_pending_location_choice"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_pending_player_choice"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_pending_choices"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_paused_runs"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_waiting_origins"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["pending_actions"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.messages.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.effect_results.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pending_announcements.clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["_queued_time_point_batches"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["matched_time_points"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["resolved_effects"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["closed_time_points"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	#时点库是运行期状态：换局/重建运行期时清空，同进程连开两局不残留上一局的窗口
	TimePointChecker.clear_library()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["countered_funcs"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["settled_phase_windows"].clear()
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.host.time_point_id = 0
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.pub["is_running"] = false
	if not _runtime_cleanup_is_current(context, closed): return false
	rt.restored_cleanup.clear()
	# 原库已被替换时也只清捕获的精确旧 owner，不让保活载体经 self_effects 反持旧 effect。
	for entry in rt.registration_owners.duplicate():
		var registered = entry.effect.get_ref()
		if registered == null:
			rt.registration_owners.erase(entry)
		else:
			# 载体字典可能已被别处清空（如读档图退役），没有 self_effects 就没有可摘的，不能因此中断整个清理。
			var owned = rt.mod_option_rules._self_effects_of(entry.subject.data)
			if owned != null:
				owned.erase(registered)
				ReplayChanges.track_container(owned)
		if not _runtime_cleanup_is_current(context, closed): return false
	for id in GameData.player_data_library.keys():
		var owned = rt.mod_option_rules._self_effects_of(GameData.player_data_library[id] as Dictionary)
		if owned != null:
			owned.clear()
			ReplayChanges.track_container(owned)
		if not _runtime_cleanup_is_current(context, closed): return false
	ActivateEffect.clear_registration_attempts()
	if not _runtime_cleanup_is_current(context, closed): return false
	return true
