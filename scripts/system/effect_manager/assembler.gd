extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

static func build(owner: Object) -> RuntimeState:
	var rt := RuntimeState.new(owner)
	rt.mod_runtime_cleanup = preload("res://scripts/system/effect_manager/runtime_cleanup.gd").new(rt)
	rt.mod_announcements = preload("res://scripts/system/effect_manager/announcements.gd").new(rt)
	rt.mod_execution_origin = preload("res://scripts/system/effect_manager/execution_origin.gd").new(rt)
	rt.mod_guard_transactions = preload("res://scripts/system/effect_manager/guard_transactions.gd").new(rt)
	rt.mod_runtime_guard_runner = preload("res://scripts/system/effect_manager/runtime_guard_runner.gd").new(rt)
	rt.mod_native_guard_adapter = preload("res://scripts/system/effect_manager/native_guard_adapter.gd").new(rt)
	rt.mod_effect_registry = preload("res://scripts/system/effect_manager/effect_registry.gd").new(rt)
	rt.mod_option_rules = preload("res://scripts/system/effect_manager/option_rules.gd").new(rt)
	rt.mod_time_point_dispatch = preload("res://scripts/system/effect_manager/time_point_dispatch.gd").new(rt)
	rt.mod_matching_filter = preload("res://scripts/system/effect_manager/matching_filter.gd").new(rt)
	rt.mod_payment = preload("res://scripts/system/effect_manager/payment.gd").new(rt)
	rt.mod_choice_queries = preload("res://scripts/system/effect_manager/choice_queries.gd").new(rt)
	rt.mod_choice_submissions = preload("res://scripts/system/effect_manager/choice_submissions.gd").new(rt)
	rt.mod_active_choice_and_manual = preload("res://scripts/system/effect_manager/active_choice_and_manual.gd").new(rt)
	rt.mod_pipeline_runner = preload("res://scripts/system/effect_manager/pipeline_runner.gd").new(rt)
	rt.mod_effect_activation = preload("res://scripts/system/effect_manager/effect_activation.gd").new(rt)
	rt.mod_func_executor = preload("res://scripts/system/effect_manager/func_executor.gd").new(rt)
	return rt
