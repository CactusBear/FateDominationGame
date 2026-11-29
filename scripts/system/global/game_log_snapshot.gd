extends RefCounted

static func effect_context(effect, round_num:int, phase_name:String) -> Dictionary:
	return {
		"round" : round_num,
		"phase" : phase_name,
		"effect_name" : effect._name if effect != null else "",
		"trigger_player_id" : effect._trigger_player_id if effect != null else -1,
		"trigger_time_points" : (effect._trigger_time_points.duplicate() if effect != null else []),
	}


static func freeze(value, memo:Array = []):
	if value is BaseNumber: return value.number
	if value is Array or value is Dictionary:
		for pair in memo:
			if is_same(pair[0], value): return pair[1]
		var copied = [] if value is Array else {}
		memo.append([value, copied])
		if value is Array:
			for item in value: copied.append(freeze(item, memo))
		else:
			for key in value: copied[key] = freeze(value[key], memo)
		return copied
	return value


static func snapshot(value, domain_state:Variant = null, on_unbound:Callable = Callable()):
	if value is BaseNumber:
		return value.number
	if value is Array:
		var copied:Array = []
		for item in value:
			copied.append(snapshot(item, domain_state, on_unbound))
		return copied
	if value is Dictionary:
		var copied:Dictionary = {}
		for key in value:
			copied[key] = snapshot(value[key], domain_state, on_unbound)
		return copied
	if value is Object:
		var identity_object:Object = value
		if domain_state != null:
			var bound:Dictionary = domain_state.graph._lookup(value, true)
			if not bound.found:
				if on_unbound.is_valid(): on_unbound.call("unbound_trace_object_identity")
				return null
			identity_object = bound.value
		var script = value.get_script()
		return {
			"object_class" : script.resource_path.get_file().get_basename() if script != null else "",
			"object_name" : (value as BaseObject)._name if value is BaseObject else "",
			"object_id" : identity_object.get_instance_id(),
		}
	return value


static func stored_fact(fact:Dictionary) -> Dictionary:
	for key in ["round", "phase", "type", "actor", "target", "place", "tags", "data"]:
		if not fact.has(key): return {}
	if not fact.round is int or not fact.phase is String or not fact.type is String or not fact.tags is Array or not fact.data is Dictionary:
		return {}
	return {"round":int(fact.round), "phase":str(fact.phase), "type":str(fact.type), "actor":int(fact.actor), "target":int(fact.target),
		"place":str(fact.place), "object":fact.get("object"), "tags":freeze(fact.tags), "data":freeze(fact.data)}


static func restore_fact(state, fact:Dictionary, record_into:Callable) -> bool:
	for key in ["round", "phase", "type", "actor", "target", "place", "tags", "data"]:
		if not fact.has(key):
			return false
	if not fact.round is int or not fact.phase is String or not fact.type is String or not fact.tags is Array or not fact.data is Dictionary:
		return false
	if state == null: return false
	return not (record_into.call(state.journal, int(fact.round), str(fact.phase), str(fact.type), int(fact.actor), int(fact.target), str(fact.place), fact.get("object"), fact.tags, fact.data) as Dictionary).is_empty()


static func retract_fact(state, fact:Dictionary) -> bool:
	var stored:Dictionary = stored_fact(fact)
	if stored.is_empty() or state == null: return false
	return state.journal.retract_last(stored)


static func fact_tail_matches(state, facts:Array) -> bool:
	var stored:Array = []
	for fact in facts:
		if not fact is Dictionary: return false
		var shaped:Dictionary = stored_fact(fact)
		if shaped.is_empty(): return false
		stored.append(shaped)
	if state == null: return false
	return state.journal.tail_matches(stored)


static func capture_rule_facts(log_cls, context):
	if log_cls.fact_service_view() == null: return null
	if not log_cls.RuleFactGeneration.validate_context(context).ok: return null
	var state = log_cls.RuleFactScope.new()
	state.context = context
	state.journal = log_cls._journal
	state.trace = log_cls._trace
	state.trace_fields = {"_counters":log_cls._trace._counters, "calls":log_cls._trace.calls, "next_execution_id":log_cls._trace.next_execution_id,
		"next_call_id":log_cls._trace.next_call_id, "execution_stack":log_cls._trace.execution_stack,
		"call_stack":log_cls._trace.call_stack, "loop_stack":log_cls._trace.loop_stack, "loop_depths":log_cls._trace.loop_depths}
	if not state.trace_containers.capture(state.trace_fields.values()): return null
	state.journal_state = log_cls._journal.capture_rule_state()
	if state.journal_state == null: return null
	state.log_context = [log_cls.current_round, log_cls.current_phase]
	log_cls._rule_fact_scopes.append(state)
	return state


static func owns_rule_facts(log_cls, state) -> bool:
	return state is Object and state.get_script() == log_cls.RuleFactScope and not log_cls._rule_fact_scopes.is_empty() and is_same(log_cls._rule_fact_scopes.back(), state) and is_same(log_cls._journal, state.journal) and is_same(log_cls._trace, state.trace) and log_cls.RuleFactGeneration.validate_context(state.context).ok


static func restore_rule_facts(log_cls, state) -> bool:
	if log_cls.fact_service_view() == null: return false
	if not owns_rule_facts(log_cls, state): return false
	if not log_cls._journal.can_restore_rule_state(state.journal_state) or not state.trace_containers.can_restore(): return false
	if not log_cls._journal.restore_rule_state(state.journal_state): return false
	if not state.trace_containers.restore(): return false
	for key in state.trace_fields: log_cls._trace.set(key, state.trace_fields[key])
	log_cls.current_round = state.log_context[0]
	log_cls.current_phase = state.log_context[1]
	log_cls._rule_fact_scopes.pop_back()
	state.release()
	return true


static func release_rule_facts(log_cls, state) -> bool:
	if log_cls.fact_service_view() == null: return false
	if not owns_rule_facts(log_cls, state): return false
	if not log_cls._journal.release_rule_state(state.journal_state): return false
	log_cls._rule_fact_scopes.pop_back()
	state.release()
	return true
