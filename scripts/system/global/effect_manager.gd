extends Node

const ReplayChanges = preload("res://scripts/match/change_recorder.gd")
const ExecutionScene = preload("res://scripts/match/execution_scene_report.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")
const Assembler = preload("res://scripts/system/effect_manager/assembler.gd")
const RuleDiffFormatter = preload("res://scripts/system/effect_manager/rule_diff_formatter.gd")
const TimePointDispatch = preload("res://scripts/system/effect_manager/time_point_dispatch.gd")

const CARD_SELECTION_OWNER_TARGET := "target_player"
const PAYMENT_COMPLETED: String = "completed"
const PAYMENT_PENDING: String = "pending"
const PAYMENT_REJECTED: String = "rejected"

func _init() -> void:
	set_meta(&"replay_publication_backing", {
		"effect_pool": [], "activating_eff": null, "decision_queue": [], "activation_pool": [],
		"waiting_effect": null, "waiting_selection": null, "_waiting_selection_option": -1,
		"_pending_selection_choice": {}, "waiting_location": null, "_pending_location_choice": {},
		"waiting_players": null, "_pending_player_choice": {}, "matched_time_points": {},
		"resolved_effects": {}, "closed_time_points": {}, "countered_funcs": {},
		"time_point_id": 0, "is_running": false, "_queued_time_point_batches": [],
		"_pending_choices": [], "_paused_runs": {}, "_waiting_origins": {},
		"pending_actions": [], "settled_phase_windows": {}
	})
	set_meta(&"effect_runtime_state", Assembler.build(self))

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and has_meta(&"effect_runtime_state"):
		_rt().release_modules()

func _rt() -> RuntimeState:
	return get_meta(&"effect_runtime_state")

func publication_backing() -> Dictionary:
	return get_meta(&"replay_publication_backing")

func report_execution_scene() -> void:
	ExecutionScene.report(self)

func seed_execution_scene() -> void:
	ExecutionScene.begin_from(self)

var _paused_runs:Dictionary:
	get: return publication_backing()["_paused_runs"]
	set(value): publication_backing()["_paused_runs"] = value
var _pending_choices:Array:
	get: return publication_backing()["_pending_choices"]
	set(value): publication_backing()["_pending_choices"] = value
var _pending_location_choice:Dictionary:
	get: return publication_backing()["_pending_location_choice"]
	set(value): publication_backing()["_pending_location_choice"] = value
var _pending_player_choice:Dictionary:
	get: return publication_backing()["_pending_player_choice"]
	set(value): publication_backing()["_pending_player_choice"] = value
var _pending_selection_choice:Dictionary:
	get: return publication_backing()["_pending_selection_choice"]
	set(value): publication_backing()["_pending_selection_choice"] = value
var _queued_time_point_batches:Array:
	get: return publication_backing()["_queued_time_point_batches"]
	set(value): publication_backing()["_queued_time_point_batches"] = value
var _waiting_origins:Dictionary:
	get: return publication_backing()["_waiting_origins"]
	set(value): publication_backing()["_waiting_origins"] = value
var _waiting_selection_option:int:
	get: return publication_backing()["_waiting_selection_option"]
	set(value): publication_backing()["_waiting_selection_option"] = value
var activating_eff:BaseEffect:
	get: return publication_backing()["activating_eff"]
	set(value): publication_backing()["activating_eff"] = value
var activation_pool:Array:
	get: return publication_backing()["activation_pool"]
	set(value): publication_backing()["activation_pool"] = value
var closed_time_points:Dictionary:
	get: return publication_backing()["closed_time_points"]
	set(value): publication_backing()["closed_time_points"] = value
var countered_funcs:Dictionary:
	get: return publication_backing()["countered_funcs"]
	set(value): publication_backing()["countered_funcs"] = value
var decision_queue:Array:
	get: return publication_backing()["decision_queue"]
	set(value): publication_backing()["decision_queue"] = value
var effect_pool:Array:
	get: return publication_backing()["effect_pool"]
	set(value): publication_backing()["effect_pool"] = value
var is_running:bool:
	get: return publication_backing()["is_running"]
	set(value): publication_backing()["is_running"] = value
var matched_time_points:Dictionary:
	get: return publication_backing()["matched_time_points"]
	set(value): publication_backing()["matched_time_points"] = value
var pending_actions:Array:
	get: return publication_backing()["pending_actions"]
	set(value): publication_backing()["pending_actions"] = value
var resolved_effects:Dictionary:
	get: return publication_backing()["resolved_effects"]
	set(value): publication_backing()["resolved_effects"] = value
var settled_phase_windows:Dictionary:
	get: return publication_backing()["settled_phase_windows"]
	set(value): publication_backing()["settled_phase_windows"] = value
var time_point_id: int:
	get: return publication_backing()["time_point_id"]
	set(value):
		var before: int = time_point_id
		publication_backing()["time_point_id"] = value
		ReplayChanges.track(self, "EffectManager.time_point_id", before, value, "int")
var waiting_effect:BaseEffect:
	get: return publication_backing()["waiting_effect"]
	set(value): publication_backing()["waiting_effect"] = value
var waiting_location:BaseEffect:
	get: return publication_backing()["waiting_location"]
	set(value): publication_backing()["waiting_location"] = value
var waiting_players:BaseEffect:
	get: return publication_backing()["waiting_players"]
	set(value): publication_backing()["waiting_players"] = value
var waiting_selection:BaseEffect:
	get: return publication_backing()["waiting_selection"]
	set(value): publication_backing()["waiting_selection"] = value
var messages: Array:
	get: return _rt().messages
	set(value): _rt().messages = value
var effect_results: Array:
	get: return _rt().effect_results
	set(value): _rt().effect_results = value

func activate_effect(effect:BaseEffect):
	return _rt().mod_effect_activation.activate_effect(effect)
func activating_source_info() -> Dictionary:
	return _rt().mod_time_point_dispatch.activating_source_info()
func active_transaction_root() -> BaseEffect:
	return _rt().active_transaction_root()
func add_to_activation_pool(effect:BaseEffect):
	return _rt().mod_pipeline_runner.add_to_activation_pool(effect)
func begin_pending_action(time_point:String, player_id:int = -1, values:Dictionary = {}, source = null) -> Dictionary:
	return _rt().mod_time_point_dispatch.begin_pending_action(time_point, player_id, values, source)
func can_manual_activate(effect:BaseEffect, player_id:int) -> bool:
	return _rt().mod_active_choice_and_manual.can_manual_activate(effect, player_id)
func can_pay_effect_cost(effect:BaseEffect) -> bool:
	return _rt().mod_payment.can_pay_effect_cost(effect)
func can_register_effect(effect:BaseEffect, player_id:int) -> bool:
	return _rt().mod_effect_registry.can_register_effect(effect, player_id)
func can_rollback_runtime_guard() -> bool:
	return _rt().mod_guard_transactions.can_rollback_runtime_guard()
func can_transfer_effect(effect:BaseEffect, player_id:int) -> bool:
	return _rt().mod_effect_registry.can_transfer_effect(effect, player_id)
func cancel_pending_choice(effect: BaseEffect) -> bool:
	return _rt().mod_choice_submissions.cancel_pending_choice(effect)
func capture_transaction_state(context:SessionContext = null) -> Dictionary:
	return _rt().capture_transaction_state(context)
func card_state_allows(effect:BaseEffect) -> bool:
	return _rt().mod_matching_filter.card_state_allows(effect)
func choice_allows_cancel(effect:BaseEffect, option_index:int = -1) -> bool:
	return _rt().mod_choice_submissions.choice_allows_cancel(effect, option_index)
func clear_runtime_after_invalidation() -> Dictionary:
	return _rt().mod_runtime_cleanup.clear_runtime_after_invalidation()
func clear_runtime_in_context(context:Variant) -> Dictionary:
	return _rt().mod_runtime_cleanup.clear_runtime_in_context(context)
func close_time_point(time_point:String, player_id:int = -1):
	return _rt().mod_time_point_dispatch.close_time_point(time_point, player_id)
func configure_runtime_guard(config:Dictionary) -> bool:
	return _rt().mod_runtime_guard_runner.configure_runtime_guard(config)
func counter_effect(effect:BaseEffect, countered_func:BaseFunc = null):
	return _rt().mod_time_point_dispatch.counter_effect(effect, countered_func)
func current_pending_action() -> Dictionary:
	return _rt().mod_time_point_dispatch.current_pending_action()
func defer_until_runtime_guard_complete(continuation:Callable, context:SessionContext = null) -> bool:
	return _rt().mod_runtime_guard_runner.defer_until_runtime_guard_complete(continuation, context)
func effect_fact_actor_id(effect:BaseEffect) -> int:
	return _rt().mod_announcements.effect_fact_actor_id(effect)
func effect_source_name(effect:BaseEffect) -> String:
	return _rt().mod_announcements.effect_source_name(effect)
func execution_context() -> Dictionary:
	return _rt().mod_execution_origin.execution_context()
func execution_runtime_snapshot() -> Dictionary:
	return _rt().mod_execution_origin.execution_runtime_snapshot()
func get_all_players_id():
	return _rt().mod_option_rules.get_all_players_id()
func get_option_use_count(effect:BaseEffect, option_index:int) -> int:
	return _rt().mod_option_rules.get_option_use_count(effect, option_index)
func get_pending_active_effect() -> BaseEffect:
	return _rt().mod_pipeline_runner.get_pending_active_effect()
func get_pending_card_selection() -> Dictionary:
	return _rt().mod_choice_queries.get_pending_card_selection()
func get_pending_location_selection() -> Dictionary:
	return _rt().mod_choice_queries.get_pending_location_selection()
func get_pending_player_selection() -> Dictionary:
	return _rt().mod_choice_queries.get_pending_player_selection()
func get_player_order_ids() -> Array:
	return _rt().mod_option_rules.get_player_order_ids()
func get_player_order_index(player_id:int) -> int:
	return _rt().mod_option_rules.get_player_order_index(player_id)
func get_source_resource_level(effect:BaseEffect) -> int:
	return _rt().mod_option_rules.get_source_resource_level(effect)
func get_total_use_count(effect:BaseEffect) -> int:
	return _rt().mod_option_rules.get_total_use_count(effect)
func has_available_options(effect:BaseEffect) -> bool:
	return _rt().mod_option_rules.has_available_options(effect)
func has_player_time_point_listener(base_time_point:String) -> bool:
	return _rt().mod_time_point_dispatch.has_player_time_point_listener(base_time_point)
func is_card_selection_valid(spec:Dictionary, source:Array, cards:Array, required:Array = []) -> bool:
	return _rt().mod_choice_queries.is_card_selection_valid(spec, source, cards, required)
func is_option_available(effect:BaseEffect, option_index:int, extra_count:int = 1) -> bool:
	return _rt().mod_option_rules.is_option_available(effect, option_index, extra_count)
func is_waiting_for_card_selection() -> bool:
	return _rt().mod_choice_queries.is_waiting_for_card_selection()
func is_waiting_for_choice() -> bool:
	return _rt().mod_choice_submissions.is_waiting_for_choice()
func latest_allocated_message_serial() -> int:
	return _rt().mod_announcements.latest_allocated_message_serial()
func location_option_origin_allowed(effect:BaseEffect, spec:Dictionary) -> bool:
	return _rt().mod_option_rules.location_option_origin_allowed(effect, spec)
func loop_choice_pending() -> bool:
	return _rt().mod_execution_origin.loop_choice_pending()
func manual_activations(player_id:int) -> Array:
	return _rt().mod_active_choice_and_manual.manual_activations(player_id)
func mark_guard_audit_failed(effect:BaseEffect) -> bool:
	return _rt().mod_guard_transactions.mark_guard_audit_failed(effect)
static func object_source_kind(owner) -> String:
	return TimePointDispatch.object_source_kind(owner)
func pause_loop_for_choice(state:Dictionary) -> bool:
	return _rt().mod_execution_origin.pause_loop_for_choice(state)
func paused_runs_snapshot() -> Dictionary:
	return _rt().paused_runs_snapshot()
func archive_guard_list_description() -> Dictionary:
	return preload("res://scripts/system/effect_manager/guard_archive_list_runtime.gd").capture(_rt())
func install_archive_guard_list_read_only(effect:BaseEffect, index:int, applied:bool, budget:Dictionary, context:SessionContext) -> String:
	return preload("res://scripts/system/effect_manager/guard_archive_list_runtime.gd").install(_rt(), effect, index, applied, budget, context, false)

func restore_archive_guard_list(effect:BaseEffect, index:int, applied:bool, budget:Dictionary, context:SessionContext, adopt:Callable) -> String:
	return preload("res://scripts/system/effect_manager/guard_archive_list_runtime.gd").install(_rt(), effect, index, applied, budget, context, true, adopt)
func archive_pending_description() -> Dictionary:
	return preload("res://scripts/system/effect_manager/pending_archive_runtime.gd").capture(_rt())
func install_archive_pending(desc:Dictionary, context:SessionContext) -> String:
	return preload("res://scripts/system/effect_manager/pending_archive_runtime.gd").install(_rt(), desc, context)
func pay_effect_cost(effect:BaseEffect) -> bool:
	return _rt().mod_payment.pay_effect_cost(effect)
func pending_announcements_snapshot() -> Dictionary:
	return _rt().mod_announcements.pending_announcements_snapshot()
func player_shown_name(player_id:int) -> String:
	return RuleDiffFormatter.player_shown_name(player_id)
func pop_effect_results(player_id:int) -> Array:
	return _rt().mod_announcements.pop_effect_results(player_id)
func pop_messages(player_id:int) -> Array:
	return _rt().mod_announcements.pop_messages(player_id)
func prepare_waiting_state(state:Dictionary, context:SessionContext, members:Dictionary, areas:Array) -> Dictionary:
	return _rt().prepare_waiting_state(state, context, members, areas)
func push_message(text:String, player_id:int = -1):
	return _rt().mod_announcements.push_message(text, player_id)
func record_loop_state(state:Dictionary, owner:Object) -> Dictionary:
	return _rt().mod_execution_origin.record_loop_state(state, owner)
func register_effect(effect:BaseEffect, player_id:int = -1) -> bool:
	return _rt().mod_effect_registry.register_effect(effect, player_id)
func register_effects(effects:Array, player_id:int = -1) -> bool:
	return _rt().mod_effect_registry.register_effects(effects, player_id)
func register_native_effect_result(effect:BaseEffect, player_id:int) -> Dictionary:
	return _rt().mod_effect_registry.register_native_effect_result(effect, player_id)
func request_choice(choice:BaseEffect, context:SessionContext = null, share_variables:bool = true) -> bool:
	return _rt().mod_effect_activation.request_choice(choice, context, share_variables)
func request_manual_activation(effect:BaseEffect, player_id:int) -> bool:
	return _rt().mod_active_choice_and_manual.request_manual_activation(effect, player_id)
func request_rollback_after_run(reason:String, after:Callable, context:Variant = null) -> bool:
	return _rt().mod_guard_transactions.request_rollback_after_run(reason, after, context)
func reset_phase_window_settlements() -> void:
	_rt().mod_matching_filter.reset_phase_window_settlements()
func reset_round_option_counts():
	_rt().mod_option_rules.reset_round_option_counts()
func reset_runtime() -> Dictionary:
	return _rt().mod_runtime_cleanup.reset_runtime()
func resolve_player_id(player_id:int) -> int:
	return _rt().mod_option_rules.resolve_player_id(player_id)
func restore_transaction_state(state:Dictionary, context:SessionContext = null) -> bool:
	return _rt().restore_transaction_state(state, context)
func resume_runtime_guard() -> bool:
	if GameProgress.phase_flow_pending.get("paused", false):
		return preload("res://scripts/system/global/match_phase_advance.gd").resume(GameProgress)
	return _rt().mod_runtime_guard_runner.resume_runtime_guard()
func rollback_root(root_effect:BaseEffect, reason:String) -> bool:
	return _rt().mod_guard_transactions.rollback_root(root_effect, reason)
func run_func_descriptor(desc, effect:BaseEffect, context:SessionContext = null) -> Array:
	return _rt().mod_func_executor.run_func_descriptor(desc, effect, context)
func run_pipeline(preserve_budget:bool = false):
	return _rt().mod_pipeline_runner.run_pipeline(preserve_budget)
func run_time_point(source = null, event_player_id:int = -1, context:SessionContext = null, root:BaseEffect = null) -> bool:
	return _rt().mod_time_point_dispatch.run_time_point(source, event_player_id, context, root)
func runtime_guard_checkpoint(loop_state:Dictionary = {}) -> bool:
	return _rt().mod_runtime_guard_runner.runtime_guard_checkpoint(loop_state)
func runtime_guard_effect():
	return _rt().mod_guard_transactions.runtime_guard_effect()
func runtime_guard_root_effect():
	return _rt().mod_guard_transactions.runtime_guard_root_effect()
func runtime_guard_status() -> Dictionary:
	var status: Dictionary = _rt().mod_runtime_guard_runner.runtime_guard_status()
	var pending: Dictionary = GameProgress.phase_flow_pending
	if pending.get("paused", false) and not status.paused:
		status.merge({"paused":true, "reason":"phase_flow_budget", "node":pending.cursor, "iteration":pending.iteration}, true)
	return status
func skip_runtime_guard() -> bool:
	return _rt().mod_guard_transactions.skip_runtime_guard()
func submit_active_choice(effect:BaseEffect, should_activate:bool) -> bool:
	return _rt().mod_active_choice_and_manual.submit_active_choice(effect, should_activate)
func submit_card_selection(effect:BaseEffect, cards:Array) -> bool:
	return _rt().mod_choice_submissions.submit_card_selection(effect, cards)
func submit_location_selection(effect:BaseEffect, location:BaseLocation) -> bool:
	return _rt().mod_choice_submissions.submit_location_selection(effect, location)
func submit_option_choice(effect:BaseEffect, selection) -> bool:
	return _rt().mod_active_choice_and_manual.submit_option_choice(effect, selection)
func submit_player_selection(effect:BaseEffect, players:Array) -> bool:
	return _rt().mod_choice_submissions.submit_player_selection(effect, players)
func capture_restored_cleanup(bindings:Dictionary, context:SessionContext) -> void:
	_rt().mod_effect_registry.capture_restored_cleanup(bindings, context)

func sync_loaded_effect_pool():
	_rt().mod_effect_registry.sync_loaded_effect_pool()
func transfer_effect(effect:BaseEffect, player_id:int) -> bool:
	return _rt().mod_effect_registry.transfer_effect(effect, player_id)
func unregister_effect(effect:BaseEffect):
	return _rt().mod_effect_registry.unregister_effect(effect)
func validate_selection(effect:BaseEffect, selection:Dictionary) -> bool:
	return _rt().mod_option_rules.validate_selection(effect, selection)
func waiting_snapshot() -> Dictionary:
	return _rt().waiting_snapshot()
