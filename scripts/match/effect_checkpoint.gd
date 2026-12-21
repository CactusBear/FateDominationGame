extends "res://scripts/match/rule_checkpoint.gd"

## 根效果事务身份与审计（S2.2）：不再拍整局快照，「做错了退回」交给撤回模块（打标记 → 倒写标记之后的改动）。
## 本类只管：事务编号、成员编号、审计事件、是否已结算、这个事务持有的撤回标记号。
## 撤回模块只通过 ReplayUndoSlot.active() 取，不 new、不碰内部。
const UndoSlot = preload("res://scripts/match/replay_undo_slot.gd")
const Recorder = preload("res://scripts/match/change_recorder.gd")
var root:BaseEffect
var transaction_id:int
## 撤回标记号；-1 = 没有持有（保护没开，或已释放）。
var undo_token:int = -1
var members:Dictionary = {}
## 成功 child 审计的父边。冲突不改变结算规则，但不再允许用作续玩树。
var member_parents:Dictionary = {}
var parent_conflict:bool = false
var settled:bool = false
# 事务创建时的原来源；审计与撤回都核它，缺参不补当前票。
var _origin_context:Variant = null

func _source_is_current() -> bool:
	var source:Dictionary = Generation.validate_context(_origin_context)
	if not source.ok:
		error = "效果检查点来源无效: " + str(source.reason)
		return false
	return _effect_origin_is_current(root)

func _effect_origin_is_current(effect:BaseEffect) -> bool:
	if effect == null: return true
	var source:Dictionary = Generation.origin_of(effect)
	if not source.ok:
		error = "效果检查点对象来源无效: " + str(source.reason)
		return false
	if not is_same(source.context.token(), _origin_context.token()):
		error = "效果检查点对象来源无效: stale_session"
		return false
	return true

func audit(event:String, effect:BaseEffect = null, reason:String = "", parent:BaseEffect = null) -> bool:
	if not _source_is_current(): return false
	if effect == null: effect = root
	if not _effect_origin_is_current(effect) or not _effect_origin_is_current(parent): return false
	var source = GetEffSourceCard.new().exec(effect) if effect != null else null
	if source == null and effect != root and root != null: source = GetEffSourceCard.new().exec(root)
	var metadata:Dictionary = {"root_id":transaction_id, "effect_id":member_id(effect),
		"parent_id":member_id(parent if parent != null else root) if effect != root else 0,
		"player_id":effect._trigger_player_id if effect != null else -1,
		"card_id":source.get_instance_id() if source != null else 0,
		"reason":reason, "checkpoint_ready":ready}
	if not MatchJournal.audit_event(event, metadata): return false
	if event == "child" and effect != root:
		var actual_parent = parent if parent != null else root
		if member_parents.has(effect) and member_parents[effect] != actual_parent:
			parent_conflict = true
		else:
			member_parents[effect] = actual_parent
	return true

func member_id(effect:BaseEffect) -> int:
	if not _source_is_current() or not _effect_origin_is_current(effect): return 0
	if effect == null: return 0
	if not members.has(effect): members[effect] = MatchJournal.next_audit_identity()
	return members[effect]

func _init(effect:BaseEffect, capture_enabled:bool = true, context:Variant = null) -> void:
	root = effect
	_origin_context = context
	# 首个审计编号读取前验原来源，缺参不能补当前票。
	if not _source_is_current(): return
	transaction_id = MatchJournal.next_audit_identity()
	member_id(root)
	if not capture_enabled:
		error = "运行时回滚保护未启用"
		return
	# 保护开着才打撤回标记；打不了就具名报错，调用方据此拒绝该根效果开始。
	var undo = UndoSlot.active()
	if undo == null:
		error = "无法建立撤回标记（没有对局录制）"
		return
	undo_token = undo.begin(Recorder.active())
	if undo_token < 0:
		error = "无法建立撤回标记：" + str(undo.error)
		return
	ready = true

## 新局已验证原窗口后，事务认领本进程撤回模块为该窗口创建的标记。
func adopt_archive_undo(token:int) -> bool:
	var undo = UndoSlot.active()
	if transaction_id <= 0 or settled or ready or undo_token >= 0 or not _source_is_current() or undo == null or not undo.has_mark(token): return false
	undo_token = token
	ready = true
	error = ""
	return true

## 倒写到根效果开始前；成功后标记已被撤回模块释放。失败时局面放回原样，标记保留，原因在 error。
func rollback() -> bool:
	if not _source_is_current(): return false
	var undo = UndoSlot.active()
	if not ready or undo == null or undo_token < 0 or not undo.has_mark(undo_token):
		error = "撤回标记已失效，不能回退"
		return false
	var result:Dictionary = undo.undo(undo_token)
	if not bool(result.get("ok", false)):
		error = str(result.get("error", "撤回失败"))
		return false
	undo_token = -1
	ready = false
	return true

## 事务结束（提交或跳过之后）释放自己持有的标记；只释放这一个，不碰别的事务的标记。幂等。
func release() -> void:
	if undo_token < 0: return
	var undo = UndoSlot.active()
	if undo != null and undo.has_mark(undo_token): undo.release(undo_token)
	undo_token = -1
	ready = false
