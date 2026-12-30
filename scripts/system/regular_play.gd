class_name RegularPlay
extends RefCounted

const Rules = preload("res://scripts/system/regular_play_rules.gd")
const Queries = preload("res://scripts/system/regular_play_queries.gd")

static func candidates(id: int) -> Array: return Rules.candidates(id)
static func play_zone_cards(d: Dictionary) -> Array: return Rules.play_zone_cards(d)
static func play_zone_arrays(d: Dictionary) -> Array: return Rules.play_zone_arrays(d)
static func in_play_zone(d: Dictionary, card) -> bool: return Rules.in_play_zone(d, card)
static func _operation(func_name:String) -> RefCounted: return Rules._operation(func_name)
static func _take_from_source(d: Dictionary, card) -> void: Rules.take_from_source(d, card)
static func completed(id: int) -> bool: return Rules.completed(id)
static func played_count(id: int) -> int: return Rules.played_count(id)
static func minimum(id: int) -> int: return Rules.minimum(id)
static func limit(id: int, source:Variant = null) -> int: return Rules.limit(id, source)
static func battlefield(d: Dictionary) -> bool: return Rules.battlefield(d)
static func cost(card: BaseHandCard, d: Dictionary) -> float: return Rules.cost(card, d)
static func _start_magic(id: int) -> float: return Rules.start_magic(id)
static func _has_faceup(id: int) -> bool: return Rules.has_faceup(id)
static func payment_quote(id:int, source:Variant = null) -> Dictionary: return Rules.payment_quote(id, source)
static func payment_quote_is_current(id:int, payment:Dictionary) -> bool: return Rules.payment_quote_is_current(id, payment)
static func faceup_allowed(card: BaseHandCard, id: int, start_magic = null, allow_magic_overdraft:bool = false, payment:Dictionary = {}, ignore_skill_magic_limit:bool = false) -> bool: return Rules.faceup_allowed(card, id, start_magic, allow_magic_overdraft, payment, ignore_skill_magic_limit)
static func _mode_basic(id: int, card, hidden: bool, magic: float, start_magic: float, allow_magic_overdraft:bool = false, payment:Dictionary = {}, ignore_skill_magic_limit:bool = false) -> bool: return Rules.mode_basic(id, card, hidden, magic, start_magic, allow_magic_overdraft, payment, ignore_skill_magic_limit)
static func _path_exists(id: int, cards: Array, magic: float, count: int, faceup: bool, start_magic: float, payment:Dictionary) -> bool: return Rules.path_exists(id, cards, magic, count, faceup, start_magic, payment)
static func can_add(id: int, card, hidden: bool, payment:Dictionary = {}) -> bool: return Rules.can_add(id, card, hidden, payment)
static func modes(id: int, card, payment:Dictionary = {}) -> Array: return Rules.modes(id, card, payment)
static func _batch_extra_qualifies(card, cards:Array, hidden_flags:Array, extra:Array) -> bool: return Queries.batch_extra_qualifies(card, cards, hidden_flags, extra)
static func batch_extra_cards(id:int, cards:Array, hidden_flags:Array) -> Array: return Queries.batch_extra_cards(id, cards, hidden_flags)
static func pending_modes(id:int, pending_cards:Array, pending_hidden:Array, card, payment:Dictionary = {}) -> Array: return Queries.pending_modes(id, pending_cards, pending_hidden, card, payment)
static func pending_has_legal_add(id:int, pending_cards:Array, pending_hidden:Array, payment:Dictionary = {}) -> bool: return Queries.pending_has_legal_add(id, pending_cards, pending_hidden, payment)
static func has_legal_add(id: int, payment:Dictionary = {}) -> bool: return Queries.has_legal_add(id, payment)
static func can_play_group_prefix(id:int, cards:Array, hidden_flags:Array, allow_magic_overdraft:bool = false, payment:Dictionary = {}) -> bool: return Queries.can_play_group_prefix(id, cards, hidden_flags, allow_magic_overdraft, payment)
static func can_submit_group(id:int, cards:Array, hidden_flags:Array, allow_magic_overdraft:bool = false, payment:Dictionary = {}) -> bool: return Queries.can_submit_group(id, cards, hidden_flags, allow_magic_overdraft, payment)
static func find_group(id:int, candidate_order:Array = [], payment:Dictionary = {}) -> Dictionary: return Queries.find_group(id, candidate_order, payment)
static func _find_pending_group(id:int, cards:Array, hidden_flags:Array, ordered:Array, payment:Dictionary) -> Dictionary: return Queries.find_pending_group(id, cards, hidden_flags, ordered, payment)
static func _member_context(id:int, source:Variant) -> Dictionary: return Rules.member_context(id, source)
static func _source_member_is_current(context:Dictionary) -> bool: return Rules.source_member_is_current(context)
static func _context_is_current(context:Dictionary) -> bool: return Rules.context_is_current(context)

# 释放撤回标记（成功提交、或来源失效而丢弃）；标记已不在（已撤回/换了一局）时什么都不做。
static func _release_undo(state:Dictionary) -> void:
	var undo = preload("res://scripts/match/replay_undo_slot.gd").active()
	if undo != null and state.has("undo_mark") and undo.has_mark(int(state.undo_mark)):
		undo.commit(int(state.undo_mark))

static func _discard_group(state:Dictionary) -> void:
	state.phase = "rejected"
	_release_undo(state)
	# 失效来源只终止本地游标，不写事实事务，也不还原旧检查点。
	if not _source_member_is_current(state.context): return
	var ticket:Dictionary = GameLog.fact_transaction_status(state.transaction_id)
	if ticket.status == GameLog.FactTransactionStatus.PENDING and ticket.generation == state.context.generation:
		GameLog.abort_fact_transaction(state.transaction_id)

# 出牌取消靠撤回模块：开始时在录制器上打标记，被拒绝就把标记之后的改动倒着写回，不再复制整局。
# 没有对局录制（没有撤回模块）时不出牌：撤回标记开不出来，就没有「做错了能退回」的保证。
static func _begin_group(id:int, cards:Array, hidden_flags:Array, finish:Callable, allow_magic_overdraft:bool, source:Variant) -> Dictionary:
	var context:Dictionary = _member_context(id, source)
	if context.is_empty(): return {}
	var undo = preload("res://scripts/match/replay_undo_slot.gd").active()
	var undo_mark:int = -1
	if undo == null:
		EffectManager.push_message("无法建立撤回标记（没有对局录制），未执行出牌", id)
		return {}
	undo_mark = undo.begin(preload("res://scripts/match/change_recorder.gd").active())
	if undo_mark < 0:
		EffectManager.push_message("无法建立撤回标记，未执行出牌：" + undo.error, id)
		return {}
	if not _source_member_is_current(context): return {}
	var transaction_id:int = MatchJournal.next_audit_identity()
	GameLog.begin_fact_transaction(transaction_id)
	context["transaction_id"] = transaction_id
	context["generation"] = GameLog.fact_transaction_status(transaction_id).generation
	return {"id":id, "cards":cards.duplicate(), "hidden":hidden_flags.duplicate(), "phase":"extras", "index":0,
		"context":context, "finish":finish.bind(context) if finish.is_valid() else Callable(), "allow_magic_overdraft":allow_magic_overdraft, "undo_mark":undo_mark, "transaction_id":transaction_id, "transactions":EffectManager.capture_transaction_state()}

static func _reject_group(state:Dictionary, message:String = "魔力不足，已取消本次出牌", outcome: StringName = &"rejected") -> void:
	if not _context_is_current(state.context):
		_discard_group(state)
		return
	# 先终止游标；迟到的同一续行即便被再次调用也不能扣费。
	state.phase = "rejected"
	GameLog.abort_fact_transaction(state.transaction_id)
	var undo = preload("res://scripts/match/replay_undo_slot.gd").active()
	var undone:Dictionary = undo.undo(int(state.undo_mark)) if undo != null else {"ok": false}
	if not bool(undone.get("ok", false)) or not EffectManager.restore_transaction_state(state.transactions):
		state["submission_outcome"] = &"fault"
		_release_undo(state)
		EffectManager.mark_guard_audit_failed(EffectManager.active_transaction_root())
		return
	state["submission_outcome"] = outcome
	EffectManager.push_message(message, state.id)

#一次性提交已经确认的整组常规出牌。先完整校验，校验通过才开始产生副作用；
#玩家在确认前的选择只存在 UI 暂存里，因此撤销不需要反向补魔力/回滚效果。
static func submit_group(id:int, cards:Array, hidden_flags:Array, allow_magic_overdraft:bool = false, source:Variant = null, receipt:Dictionary = {}) -> bool:
	receipt["outcome"] = &"stale"
	if not SessionGeneration.validate_context(source).ok: return false
	if !can_submit_group(id, cards, hidden_flags, allow_magic_overdraft, payment_quote(id, source)):
		receipt["outcome"] = &"rejected"
		return false
	var state:Dictionary = _begin_group(id, cards, hidden_flags, Callable(), allow_magic_overdraft, source)
	if state.is_empty():
		receipt["outcome"] = &"fault"
		return false
	var d:Dictionary = GameDataManager.get_player_data(id)
	if GameLog.query({"type":"regular_play_start", "actor":id}, 0).is_empty():
		GameLog.record("regular_play_start", id, -1, "", null, [], {"magic":d.magic.number})
	# 规则（墨水修订1版 P157）：位于战场且因其他影响无法明置打出任何牌时，
	# 玩家须先展示所有手牌，再以暗置方式进行常规出牌。
	if battlefield(d) and not _has_faceup(id) and not hidden_flags.has(false):
		var shown_hand:Array = d.hand_cards.duplicate()
		for hand_card in shown_hand:
			if hand_card is BaseCard:
				hand_card.mark_revealed()
				TimePointChecker.card_revealed(hand_card, state.context.source)
				if not _context_is_current(state.context):
					_discard_group(state)
					return false
		GameLog.record("hand_revealed", id, -1, "", null, ["hand_revealed"], {"count":shown_hand.size()})
		EffectManager.push_message("无法明置出牌，已展示所有手牌并暗置进行常规出牌", id)
	#整组常规出牌是同时打出：只要本批次有明置的【真名解放】牌，
	#同批其他牌从费用计算开始就应读取到已解放状态，不受数组先后顺序影响。
	#这里只提前结算会改变整组条件上下文的词条；其他词条仍在各自进场时结算。
	for i in range(cards.size()):
		var batch_card = cards[i]
		if not bool(hidden_flags[i]) and batch_card is BaseCard \
			and batch_card.has_keyword(ApplyCardKeywords.TRUE_NAME_RELEASE):
			#已解放是原合法 no-op，不把 false 与来源拒绝混为一谈。
			if not ReleaseTrueName.is_released(id):
				var released = preload("res://scripts/system/operation_router.gd").exec_registered("release_true_name", [id, ReleaseTrueName.DEFAULT_SHOWN_AREAS, state.context.source], state.context.source)
				if typeof(released) != TYPE_BOOL or not released:
					_reject_group(state, "真名解放被拒绝，已取消本次出牌", &"fault")
					receipt["outcome"] = state.get("submission_outcome", &"stale")
					return false
			break
	if not EffectManager.defer_until_runtime_guard_complete(Callable(RegularPlay, "_resume_group").bind(state), state.context.source):
		_resume_group(state)
	if state.phase == "done":
		receipt["outcome"] = &"completed"
	elif state.phase == "rejected":
		receipt["outcome"] = state.get("submission_outcome", &"stale")
	else:
		receipt["outcome"] = &"pending"
	return state.phase != "rejected"

#阶段游标在派发前前移；恢复不重新派发已进入的时点，也不重复扣费入场。
static func _resume_group(state:Dictionary) -> void:
	if state.phase in ["rejected", "finishing", "done"]:
		return
	if not _context_is_current(state.context):
		_discard_group(state)
		return
	var id:int = state.id
	var d:Dictionary = GameDataManager.find_player_data(id)
	var cards:Array = state.cards
	var hidden_flags:Array = state.hidden
	while true:
		if not _context_is_current(state.context):
			_discard_group(state)
			return
		match state.phase:
			"extras":
				state["extra_cards"] = batch_extra_cards(id, cards, hidden_flags)
				state.phase = "cost"
			"cost":
				if state.index >= cards.size():
					# 整组已同时打出。打出时的移区、改上限或待答不能重新开放这次选牌。
					if not state.finish.is_valid():
						GameLog.record("regular_play", id, -1, "", null, [], {"count":played_count(id), "forced":false})
					state.index = 0
					state.phase = "played"
					continue
				state.phase = "enter"
				TimePointChecker.dynamic_time_point([TimePoints.CARD_COST_CALCULATED], id, cards[state.index], state.context.source)
			"enter":
				var card:BaseHandCard = cards[state.index]
				var hidden:bool = bool(hidden_flags[state.index])
				var paid:float = 0.0 if hidden else cost(card, d)
				if not PayMagic.new().exec(BaseNumber.new(paid), id, "regular_play", card, false, state.allow_magic_overdraft, state.context.source, state.context.data, state.context.magic):
					_reject_group(state)
					return
				if not _context_is_current(state.context):
					_discard_group(state)
					return
				_operation("set_property").exec(card, "_is_concealed", hidden)
				_operation("set_property").exec(card, "_is_closed", false)
				#明置打出是规则要求向他人展示这张牌：永久标记曾暴露（暗置打出不算）
				if not hidden:
					card.mark_revealed()
				_operation("set_property").exec(card, "_is_activating", not hidden)
				_take_from_source(d, card)
				_operation("add_to_array").exec(card, d.played_cards, -1)
				if CardCountsPower.new().exec(card, id):
					var power:BaseNumber = d.power
					var increment:BaseNumber = card._power
					if power.can_change:
						_operation("set_property").exec(power, "number", power.number + increment.number)
				GameLog.record("play", id, -1, "", card, ["play"], {"card_name":card._name, "card_type":"attack" if card is BaseAttack else "skill", "extra":state.extra_cards.has(card), "concealed":hidden})
				if hidden:
					state.index += 1
					state.phase = "cost"
				else:
					state.phase = "keywords"
			"keywords":
				state.phase = "reveal"
				var applied = preload("res://scripts/system/operation_router.gd").exec_registered("apply_card_keywords", [cards[state.index], id, state.context.source], state.context.source)
				if typeof(applied) != TYPE_BOOL or not applied:
					_reject_group(state, "词条结算被拒绝，已取消本次出牌", &"fault")
					return
			"reveal":
				var card = cards[state.index]
				state.index += 1
				state.phase = "cost"
				TimePointChecker.card_revealed(card, state.context.source)
			"played":
				#整批入场及 play 日志完成后才逐张派发，保持同时打出口径。
				if state.index >= cards.size():
					state.phase = "finishing"
					var reply = state.finish.call() if state.finish.is_valid() else true
					if not _context_is_current(state.context):
						_discard_group(state)
						return
					if typeof(reply) != TYPE_BOOL or not reply:
						if EffectManager.is_waiting_for_choice():
							# 待续不是完成或最终拒绝；保留原游标/来源，不恢复正在等待的图。
							state.phase = "played"
							# 续行没排上（guard 没暂停）＝这组状态再没人接手：整组牌已打出，标记不能一直留在录制器里。
							if not EffectManager.defer_until_runtime_guard_complete(Callable(RegularPlay, "_resume_group").bind(state), state.context.source):
								_release_undo(state)
							return
						_reject_group(state, "出牌完成被拒绝，已取消本次出牌", &"fault")
						return
					GameLog.commit_fact_transaction(state.transaction_id)
					_release_undo(state)
					if not _source_member_is_current(state.context):
						_discard_group(state)
						return
					state.phase = "done"
					return
				var card = cards[state.index]
				state.index += 1
				TimePointChecker.dynamic_time_point([TimePoints.PLAYED_CARD], id, card, state.context.source)
		if EffectManager.defer_until_runtime_guard_complete(Callable(RegularPlay, "_resume_group").bind(state), state.context.source):
			return

static func _finish_incremental(context:Dictionary) -> bool:
	if not _context_is_current(context): return false
	var id:int = context.id
	# 动态 limit 保持原查询契约，但只有原根来源通过才允许读取。
	if played_count(id) >= limit(id, context.source): return finalize(id, false, context.source)
	if not has_legal_add(id, context): return finalize(id, true, context.source)
	return _context_is_current(context)


static func can_finalize(id: int) -> bool:
	var d: Dictionary = GameDataManager.find_player_data(id)
	if d.is_empty(): return false
	if completed(id): return true
	var contract: Dictionary = Queries.group_contract(id)
	var eff_min: int = int(contract.get("min", minimum(id)))
	var count: int = played_count(id)
	if eff_min == 0 and count == 0:
		return true
	return count >= eff_min and (not bool(contract.get("require_faceup", battlefield(d))) or _has_faceup(id))

static func finalize(id: int, forced: bool = false, source:Variant = null) -> bool:
	if not SessionGeneration.validate_context(source).ok: return false
	if GameDataManager.find_player_data(id).is_empty(): return false
	# 待答/guard 尚未完成不是完成成功；由原动作所有者保留来源后续重试。
	if EffectManager.is_waiting_for_choice(): return false
	if completed(id): return true
	var member:Dictionary = GameDataManager.find_player_data(id)
	if not can_finalize(id) and not (forced and not has_legal_add(id, payment_quote(id, source))): return false
	if not SessionGeneration.validate_context(source).ok or not is_same(member, GameDataManager.find_player_data(id)): return false
	GameLog.record("regular_play", id, -1, "", null, [], {"count":played_count(id), "forced":forced})
	return true

static func can_end(id: int, payment:Dictionary = {}) -> bool:
	if payment.is_empty(): payment = payment_quote(id)
	if GameDataManager.find_player_data(id).is_empty(): return false
	if completed(id): return true
	if can_finalize(id): return true
	return not has_legal_add(id, payment)

static func add(id: int, card, hidden: bool, source:Variant = null) -> bool:
	if not SessionGeneration.validate_context(source).ok: return false
	if not can_add(id, card, hidden, payment_quote(id, source)): return false
	var state:Dictionary = _begin_group(id, [card], [hidden], Callable(RegularPlay, "_finish_incremental"), false, source)
	if state.is_empty():
		return false
	state.phase = "cost"
	state["extra_cards"] = []
	var d: Dictionary = GameDataManager.get_player_data(id)
	if GameLog.query({"type":"regular_play_start", "actor":id}, 0).is_empty():
		GameLog.record("regular_play_start", id, -1, "", null, [], {"magic":d.magic.number})
	#增量入口不预结算整组真名解放，也不判定整组额外出牌；完成规则独立传入。
	_resume_group(state)
	return state.phase != "rejected"

# AI：每次只返回当前可立即提交的一张。
static func find_add(id: int, payment:Dictionary = {}) -> Dictionary:
	if payment.is_empty(): payment = payment_quote(id)
	if GameDataManager.find_player_data(id).is_empty(): return {}
	for card in candidates(id):
		for hidden in [false, true]:
			if can_add(id, card, hidden, payment): return {"card":card, "hidden":hidden}
	return {}
