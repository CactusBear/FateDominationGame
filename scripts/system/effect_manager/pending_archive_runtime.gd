extends RefCounted

# 仅处理无父执行栈、无撤回标记的单个主动待答。
# members 是检查点的效果绑定；audit_members 是已分配审计身份的效果，
# 两者不是同一集合。旧会话审计编号和来源令牌均不进入描述。
const Checkpoint = preload("res://scripts/match/effect_checkpoint.gd")
const AtomicDomain = preload("res://scripts/system/atomic_execution_domain.gd")
const Relations = preload("res://scripts/match/pending_relation_tree.gd")

static func _unsupported(reason:String) -> Dictionary:
	return {"kind":"unsupported", "reason":reason}

static func _idle(rt) -> bool:
	return not rt.pub["is_running"] and not rt.runtime_guard.paused \
		and rt.function_frames.is_empty() and rt.active_runs.is_empty() \
		and rt.guard_run.is_empty() and rt.guard_frames.is_empty() and rt.resume_frames.is_empty() \
		and rt.guard_continuations.is_empty() and rt.continuation_transactions.is_empty() \
		and rt.batch_transactions.is_empty() and rt.transaction_scope == null \
		and not rt.draining_guard_continuations and rt.rollback_requests.is_empty() \
		and rt.after_rollback_actions.is_empty() \
		and rt.pub["activation_pool"].is_empty() and rt.pub["_pending_choices"].is_empty() \
		and rt.pub["pending_actions"].is_empty() and rt.pub["_queued_time_point_batches"].is_empty() \
		and rt.pub["waiting_selection"] == null and rt.pub["waiting_players"] == null \
		and rt.pub["waiting_location"] == null and rt.pub["_pending_selection_choice"].is_empty() \
		and rt.pub["_pending_player_choice"].is_empty() and rt.pub["_pending_location_choice"].is_empty()

static func capture(rt) -> Dictionary:
	if not Thread.is_main_thread() or AtomicDomain.current_frame().status == "COMPLETED" or AtomicDomain.publication_is_open():
		return _unsupported("当前执行域不允许捕获待答事务")
	if not _idle(rt): return _unsupported("存在不支持的执行、暂停或其他等待现场")
	if rt.pub["_paused_runs"].size() > 1: return _unsupported("多个暂停父调用尚不支持保存")
	if not rt.pub["_paused_runs"].is_empty() and not rt.pub["_paused_runs"].has(rt.pub["waiting_effect"]): return _unsupported("暂停父调用与等待不匹配")
	var choice = rt.pub["waiting_effect"]
	if choice == null:
		if rt.pub["decision_queue"].is_empty() and rt.guard_transactions.is_empty():
			return {"kind":"none"}
		return _unsupported("没有真实待答，但队列或事务非空")
	if not choice is BaseEffect or rt.pub["decision_queue"].size() != 1 or not is_same(rt.pub["decision_queue"][0], choice):
		return _unsupported("待答与单项队列不一致")
	# 来源缓存会保留过去的条目；唯一活待答以已验证的等待槽和队列为准。
	if not rt.mod_execution_origin._waiting_source_is_current(choice): return _unsupported("待答来源失效")
	var origin:Dictionary = rt.pub["_waiting_origins"][choice]
	var share = origin.get("share_variables", true)
	if not share is bool: return _unsupported("变量共享声明无效")
	var checkpoint = rt.guard_transactions.get(choice)
	if checkpoint == null or checkpoint.get_script() != Checkpoint or checkpoint.settled:
		return _unsupported("事务无效、已结算或含撤回标记")
	if (checkpoint.ready or checkpoint.undo_token != -1) and not _flow_choice_boundary(rt, choice, checkpoint.root):
		return _unsupported("事务无效、已结算或含撤回标记")
	if not checkpoint._source_is_current() or not checkpoint.root is BaseEffect:
		return _unsupported("事务根来源失效")
	if not MatchJournal.audit_error.is_empty(): return _unsupported("事务审计故障")
	var status:Dictionary = GameLog.fact_transaction_status(checkpoint.transaction_id)
	if status.get("status") != GameLog.FactTransactionStatus.PENDING or status.get("state") != "pending":
		return _unsupported("事实事务不处于待提交状态")
	var members:Array = []
	for effect in rt.guard_transactions:
		if not effect is BaseEffect or not is_same(rt.guard_transactions[effect], checkpoint):
			return _unsupported("存在多个事务或无效成员")
		if not rt.mod_execution_origin._effect_execution_status(effect, origin.context).ok or not rt.mod_effect_registry._effect_entry_is_current(effect):
			return _unsupported("事务成员来源或登记失效")
		members.append(effect)
	if not members.has(checkpoint.root) or not members.has(choice): return _unsupported("事务根或待答未绑定")
	var audit_members:Array = []
	for effect in checkpoint.members:
		if not effect is BaseEffect or not rt.mod_execution_origin._effect_execution_status(effect, origin.context).ok:
			return _unsupported("审计成员来源失效")
		if not checkpoint.members[effect] is int or checkpoint.members[effect] <= 0:
			return _unsupported("审计成员编号无效")
		audit_members.append(effect)
	if not audit_members.has(checkpoint.root): return _unsupported("缺少事务根审计成员")
	var edges:Array = []
	for child in checkpoint.member_parents:
		edges.append([child, checkpoint.member_parents[child]])
	if checkpoint.parent_conflict or not Relations.valid(checkpoint.root, origin.root, choice, members, audit_members, edges):
		return _unsupported("待答事务没有完整的父子审计记录")
	var transaction := {"kind":"single", "choice":choice, "origin_root":origin.root, "root":checkpoint.root,
		"members":members, "audit_members":audit_members, "share_variables":share, "edges":edges}
	if rt.pub["_paused_runs"].is_empty(): return transaction
	var paused:Dictionary = rt.pub["_paused_runs"][choice]
	if not rt.mod_execution_origin._paused_source_is_current(paused) or not paused.queue.is_empty() or not paused.run.state_before.is_empty(): return _unsupported("父调用来源失效或仍有待办及前态")
	var run:Dictionary = paused.run.duplicate()
	if not is_same(run.effect, origin.root) or not edges.has([choice, run.effect]): return _unsupported("暂停父调用与待答事务不一致")
	var mode := "in_function" if run.has("choice_frames") else "after_function"
	if mode == "after_function": run["choice_frames"] = []
	var state := {"choice":choice,"run":run}
	var checked := preload("res://scripts/match/replay_waiting_state.gd").validate_single_parent(state, mode)
	if not checked.ok: return _unsupported(checked.error)
	return {"kind":"single_parent","transaction":transaction,"mode":mode,"state":state}


# 流程根在等待前只创建请求。续局可从这个边界开始新的答复事务。
static func _flow_choice_boundary(rt, choice: BaseEffect, root: BaseEffect) -> bool:
	if root == null or not GameProgress.phase_flow_pending.get("waiting", false): return false
	if root.from != null or root._name != "progress:ask_player_option" or choice._name != "progress:ask_player_option_choice": return false
	var parent: Dictionary = rt.pub["_paused_runs"].get(choice, {})
	var run: Dictionary = parent.get("run", {})
	var funcs: Array = run.get("funcs", [])
	return is_same(run.get("effect"), root) and run.get("index") == 1 and funcs.size() == 1 \
		and funcs[0]._name == "ask_player_option"

static func install(rt, desc:Dictionary, context) -> String:
	if not Thread.is_main_thread() or AtomicDomain.current_frame().status == "COMPLETED" or AtomicDomain.publication_is_open(): return "当前执行域不允许安装待答事务"
	if desc.get("kind") == "single_parent":
		var state = desc.get("state")
		var transaction = desc.get("transaction")
		var mode = desc.get("mode")
		if not state is Dictionary or not transaction is Dictionary or transaction.get("kind") != "single" or not mode is String: return "暂停父调用描述无效"
		var checked := preload("res://scripts/match/replay_waiting_state.gd").validate_single_parent(state, mode)
		if not checked.ok: return checked.error
		if not is_same(state.choice, transaction.get("choice")) or not is_same(state.run.effect, transaction.get("origin_root")) or not transaction.get("edges") is Array or not transaction.edges.has([state.choice, state.run.effect]): return "暂停父调用归属不一致"
		var prepared:Dictionary = rt.prepare_waiting_state(state, context, GameData.player_data_library, MapData.areas, mode)
		if not prepared.ok: return prepared.error
		var failure := install(rt, transaction, context)
		if not failure.is_empty(): return failure
		rt.pub["_paused_runs"][state.choice] = prepared.fields._paused_runs[state.choice]
		return ""
	if desc.get("kind") == "none":
		return "" if rt.pub["waiting_effect"] == null and rt.pub["decision_queue"].is_empty() else "等待字段与无待答描述不一致"
	if desc.size() != 8 or not desc.has_all(["kind", "choice", "origin_root", "root", "members", "audit_members", "share_variables", "edges"]):
		return "待答描述字段无效"
	if not desc.kind is String or desc.kind != "single" or not desc.choice is BaseEffect or not desc.origin_root is BaseEffect or not desc.root is BaseEffect:
		return "待答描述类型无效"
	if not desc.members is Array or not desc.audit_members is Array or not desc.share_variables is bool:
		return "待答成员或变量共享声明无效"
	if not desc.edges is Array or not Relations.valid(desc.root, desc.origin_root, desc.choice, desc.members, desc.audit_members, desc.edges):
		return "待答事务的父子关系不一致"
	if not SessionGeneration.validate_context(context).ok: return "恢复来源无效"
	if not _idle(rt) or not rt.pub["_paused_runs"].is_empty() or not rt.guard_transactions.is_empty() or not rt.pub["_waiting_origins"].is_empty():
		return "目标运行时未空闲"
	if rt.pub["decision_queue"].size() != 1 or not is_same(rt.pub["decision_queue"][0], desc.choice): return "目标队列不匹配"
	if rt.pub["waiting_effect"] != null and not is_same(rt.pub["waiting_effect"], desc.choice): return "目标等待不匹配"
	if not MatchJournal.audit_error.is_empty(): return "事务审计故障"
	# 构造检查点至少分配根事务与根成员编号；其余审计成员也必须能分配。
	var boundary:Dictionary = MatchJournal.audit_boundary()
	if boundary.identity > 9223372036854775807 - 1 - desc.audit_members.size(): return "事务审计编号耗尽"
	if GameLog.fact_transaction_status(boundary.identity + 1).get("status") != GameLog.FactTransactionStatus.NOT_PENDING:
		return "新事务编号已占用"
	var seen:Dictionary = {}
	for effect in desc.members:
		if not effect is BaseEffect or seen.has(effect): return "事务成员无效或重复"
		if not rt.mod_execution_origin._effect_execution_status(effect, context).ok or not rt.mod_effect_registry._effect_entry_is_current(effect): return "事务成员来源或登记无效"
		seen[effect] = true
	if not seen.has(desc.root) or not seen.has(desc.choice): return "事务缺少根或待答成员"
	var audited:Dictionary = {}
	for effect in desc.audit_members:
		if not effect is BaseEffect or audited.has(effect): return "审计成员无效或重复"
		if not rt.mod_execution_origin._effect_execution_status(effect, context).ok: return "审计成员来源无效"
		audited[effect] = true
	if not audited.has(desc.root): return "事务根缺少审计成员"
	for effect in [desc.choice, desc.origin_root, desc.root]:
		if not rt.mod_execution_origin._effect_execution_status(effect, context).ok or not rt.mod_effect_registry._effect_entry_is_current(effect): return "待答或来源根无效"
	var origin:Dictionary = rt.mod_execution_origin._capture_wait_origin(desc.choice, context, desc.origin_root)
	if origin.is_empty() or not rt.mod_execution_origin._wait_origin_is_current(origin): return "无法建立当前图的待答来源"
	origin["share_variables"] = desc.share_variables
	# 此后不再走可拒绝分支：新身份属于当前审计命名空间，绝不复用旧编号。
	var checkpoint = Checkpoint.new(desc.root, false, context)
	for effect in desc.audit_members: checkpoint.member_id(effect)
	for edge in desc.edges: checkpoint.member_parents[edge[0]] = edge[1]
	if not checkpoint.audit("start", desc.root, checkpoint.error): return "无法开启续玩根事务审计"
	GameLog.begin_fact_transaction(checkpoint.transaction_id)
	for effect in desc.members: rt.guard_transactions[effect] = checkpoint
	rt.pub["_waiting_origins"][desc.choice] = origin
	rt.pub["waiting_effect"] = desc.choice
	return ""
