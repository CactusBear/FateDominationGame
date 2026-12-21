extends RefCounted

const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")
const Types = preload("res://scripts/system/effect_manager/types.gd")

const PAYMENT_BINDINGS_META:StringName = &"effect_payment_bindings"
const PAYMENT_SUBJECT_META:StringName = &"effect_payment_subject"
const PAYMENT_COMPLETED:String = "completed"
const PAYMENT_PENDING:String = "pending"
const PAYMENT_REJECTED:String = "rejected"
const PAYMENT_RECEIPT_META:StringName = &"effect_payment_receipt"

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func _payment_session_token() -> SessionToken:
	# 兼容既有捕获点的纯查询，不在 metadata 中惰性创建第二套会话票。
	return preload("res://scripts/system/session_generation.gd").current_token().token

func _payment_subject_bindings() -> Array:
	if not rt.host.has_meta(PAYMENT_BINDINGS_META): rt.host.set_meta(PAYMENT_BINDINGS_META, [])
	return rt.host.get_meta(PAYMENT_BINDINGS_META)

func is_effect_used_once(effect:BaseEffect) -> bool:
	if effect == null:
		return false
	# 负触发 id 的原查询边界不变；合法玩家锚点并不等于场上牌的事实归属。
	if effect._trigger_player_id < 0:
		return false
	# 与记录 effect 事实共用 actor：事件/局势为 -1，玩家效果仍按原玩家查询。
	var id:int = rt.mod_announcements._effect_fact_actor_id(effect)
	return !GameLog.query({"type": "effect", "actor": id, "data": {"effect_name": effect._name}}, null).is_empty()

func can_pay_effect_cost(effect:BaseEffect) -> bool:
	# 报价先验原来源；免费/免疫不是旧来源或未知主体的授权。
	if not rt.mod_effect_registry._effect_entry_is_current(effect): return false
	var id:int = effect._trigger_player_id
	if id == -1: id = GameData.player_id
	if GameDataManager.find_player_data(id).is_empty(): return false
	var cost = effect._cost
	if cost == null:
		return true
	#数字形状：与卡牌费用同构的魔力消耗。无限魔力(is_magic_immune)视为付得起
	if cost is BaseNumber:
		if cost.number <= 0:
			return true
		var player_data:Dictionary = GameDataManager.find_player_data(id)
		if player_data == null or player_data.is_empty():
			return false
		if player_data.get("is_magic_immune", false):
			return true
		var magic = player_data["magic"] as BaseNumber
		return magic != null and magic.number >= cost.number
	#其他资源形状：type 声明消耗哪种资源，amount 声明数量
	if cost is Dictionary and cost.has("type"):
		#令咒不是魔力，is_magic_immune 是"魔力免疫"，不豁免令咒消耗
		if str(cost["type"]) != "command_spell":
			return true
		var count:int = int(cost.get("amount", 0))
		if count <= 0:
			return true
		var pl_data:Dictionary = GameDataManager.find_player_data(id)
		if pl_data == null or pl_data.is_empty():
			return false
		var spells = pl_data["command_spell_count"] as BaseNumber
		return spells != null and spells.number >= count
	return true

func _has_positive_effect_cost(effect:BaseEffect) -> bool:
	if effect == null: return false
	var cost = effect._cost
	if cost is BaseNumber: return cost.number > 0
	return cost is Dictionary and str(cost.get("type", "")) == "command_spell" and int(cost.get("amount", 0)) > 0

func _remember_payment_subject(effect:BaseEffect) -> void:
	if not _has_positive_effect_cost(effect) or effect.has_meta(PAYMENT_SUBJECT_META): return
	var id:int = effect._trigger_player_id if effect._trigger_player_id >= 0 else GameData.player_id
	var data:Dictionary = GameDataManager.find_player_data(id)
	if not data.is_empty():
		var subject := Types.PaymentSubject.new(data)
		_payment_subject_bindings().append(subject)
		effect.set_meta(PAYMENT_SUBJECT_META, {"session":_payment_session_token(), "id":id, "subject":weakref(subject)})

func _payment_subject_is_current(effect:BaseEffect, id:int, data:Dictionary) -> bool:
	if data.is_empty() or _payment_session_token() == null: return false
	if effect == null or not effect.has_meta(PAYMENT_SUBJECT_META): return true
	var binding:Dictionary = effect.get_meta(PAYMENT_SUBJECT_META)
	var subject = binding.subject.get_ref()
	return preload("res://scripts/system/session_generation.gd").validate_token(binding.session).ok and binding.id == id and subject != null and is_same(subject.data, data)

func pay_effect_cost(effect:BaseEffect) -> bool:
	return pay_effect_cost_result(effect).status == PAYMENT_COMPLETED

func _payment_result(status:String, reason:String = "") -> Dictionary:
	return {"status":status, "reason":reason}

func _reject_payment_result(effect:BaseEffect, reason:String) -> Dictionary:
	# 失效/未知请求没有本局获准主体；不把旧局提示投到同 ID 的新玩家。
	if _has_positive_effect_cost(effect):
		var id:int = effect._trigger_player_id if effect._trigger_player_id >= 0 else GameData.player_id
		if _payment_subject_is_current(effect, id, GameDataManager.find_player_data(id)):
			rt.mod_announcements.push_message("代价无法支付，已取消发动。", id)
	return _payment_result(PAYMENT_REJECTED, reason)

func pay_effect_cost_result(effect:BaseEffect) -> Dictionary:
	# 付款入口同样先验原登记/来源；不能让 null、旧对象或免费形状绕过授权。
	if not rt.mod_effect_registry._effect_entry_is_current(effect):
		return _payment_result(PAYMENT_REJECTED, "invalid_source")
	if _has_positive_effect_cost(effect):
		var id:int = effect._trigger_player_id if effect._trigger_player_id >= 0 else GameData.player_id
		if not _payment_subject_is_current(effect, id, GameDataManager.find_player_data(id)):
			return _payment_result(PAYMENT_REJECTED, "invalid_subject")
	if rt.runtime_guard.paused or not MatchJournal.audit_error.is_empty():
		return _payment_result(PAYMENT_PENDING, "runtime_guard")
	if effect != null and effect.has_meta(PAYMENT_RECEIPT_META):
		var receipt:Dictionary = effect.get_meta(PAYMENT_RECEIPT_META)
		if receipt.session == _payment_session_token() and receipt.completed:
			if not rt.mod_guard_transactions._guard_audit_confirmed(effect): return _payment_result(PAYMENT_PENDING, "audit")
			effect.remove_meta(PAYMENT_RECEIPT_META)
			return _payment_result(PAYMENT_COMPLETED)
	if not rt.mod_guard_transactions._begin_guard_transaction(effect):
		return _payment_result(PAYMENT_PENDING, "audit")
	var session:RefCounted = _payment_session_token()
	var previous_scope = rt.transaction_scope
	rt.transaction_scope = rt.guard_transactions.get(effect)
	var accepted:bool = _pay_effect_cost(effect)
	if session != _payment_session_token(): return _payment_result(PAYMENT_REJECTED, "session_changed")
	rt.transaction_scope = previous_scope
	if rt.runtime_guard.paused or not MatchJournal.audit_error.is_empty() or (accepted and not rt.mod_guard_transactions._guard_audit_confirmed(effect)):
		if accepted and effect != null:
			effect.set_meta(PAYMENT_RECEIPT_META, {"session":session, "completed":true})
		return _payment_result(PAYMENT_PENDING, "runtime_guard")
	if not accepted: return _reject_payment_result(effect, "cannot_pay")
	return _payment_result(PAYMENT_COMPLETED)

func _pay_effect_cost(effect:BaseEffect) -> bool:
	if !can_pay_effect_cost(effect):
		return false
	if effect == null or effect._cost == null:
		return true
	var cost = effect._cost
	var id:int = effect._trigger_player_id
	if id < 0:
		id = GameData.player_id
	if cost is BaseNumber:
		if cost.number <= 0:
			return true
		var player_data:Dictionary = GameDataManager.find_player_data(id)
		if not _payment_subject_is_current(effect, id, player_data):
			return false
		if player_data.get("is_magic_immune", false):
			return true
		var session:RefCounted = _payment_session_token()
		#手动发动的付款发生在效果执行帧之外；用效果自身已验的本局来源，不借当前帧
		var paid = preload("res://scripts/system/operation_router.gd").exec_registered("edit_magic", [null, BaseNumber.new(0 - cost.number), id, "effect_cost", effect, effect.runtime_context()], effect.runtime_context())
		return paid is bool and paid and session == _payment_session_token() and is_same(player_data, GameDataManager.find_player_data(id))
	if cost is Dictionary and cost.has("type"):
		if str(cost["type"]) != "command_spell":
			return true
		return _pay_command_spell_cost(effect, int(cost.get("amount", 0)))
	return true

func _pay_command_spell_cost(effect:BaseEffect, count:int) -> bool:
	if count <= 0:
		return true
	var id:int = effect._trigger_player_id
	if id < 0:
		id = GameData.player_id
	var player_data:Dictionary = GameDataManager.find_player_data(id)
	if not _payment_subject_is_current(effect, id, player_data):
		return false
	_remember_payment_subject(effect)
	var session:RefCounted = _payment_session_token()
	var spells = player_data["command_spell_count"] as BaseNumber
	if spells == null or spells.number < count:
		return false
	#即将使用令咒：效果可以让这次不消耗令咒（取消），或改写消耗的数量
	var action:Dictionary = rt.mod_time_point_dispatch.begin_pending_action(TimePoints.BEFORE_COMMAND_SPELL_SPEND, id,
		{"amount": BaseNumber.new(count)}, effect)
	var current_data:Dictionary = GameDataManager.find_player_data(id)
	if session != _payment_session_token() or action.get("invalidated", false) or not is_same(player_data, current_data) or not _payment_subject_is_current(effect, id, current_data):
		return false
	if rt.runtime_guard.paused or not MatchJournal.audit_error.is_empty(): return false
	if action.get("cancelled", false):
		return true
	count = maxi(0, int((action.values.amount as BaseNumber).number))
	# 同主体可替换资源对象；只对当前对象复核并扣减。
	spells = current_data["command_spell_count"] as BaseNumber
	if spells == null or spells.number < count:
		return false
	var spells_before:int = spells.number
	spells.minus(BaseNumber.new(count))
	EditDataNumber.notify_changed(id, "command_spell_count", spells_before, spells.number, effect.runtime_context())
	GameLog.record("command_spell_used", id, -1, "", effect, ["command_spell_used"],
		{"amount": count})
	TimePointChecker.dynamic_time_point([TimePoints.COMMAND_SPELL_USED], id)
	return session == _payment_session_token() and is_same(current_data, GameDataManager.find_player_data(id))
