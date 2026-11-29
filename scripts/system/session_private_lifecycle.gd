extends RefCounted

## 私有模拟域生命周期认证与重置（SessionGeneration 单职责子模块）。
## 私有生命周期不签 SessionToken/SessionContext，也不写公开会话的发行/绑定表。

const AtomicDomain = preload("res://scripts/system/atomic_execution_domain.gd")
const AtomicPlan = preload("res://scripts/system/atomic_action_plan.gd")

var original_context:SessionContext
var _domain:WeakRef
var _plan:RefCounted
var _association:RefCounted
var _validate_original:Callable
var _frame_binding:RefCounted = null
var _frame_marker:RefCounted = null
var _reset_marker:RefCounted = null
var _revoked:bool = false
var _resetting:bool = false
var _epoch:RefCounted = RefCounted.new()
var _revoked_epochs:Array = []
var _steps:Array = []

func _init(domain:Variant, source:SessionContext, association:Dictionary, validate_original:Callable):
	_domain = weakref(domain)
	original_context = source
	_plan = association.plan_identity
	_association = association.binding
	_validate_original = validate_original

func source_status(candidate:Variant) -> Dictionary:
	if not is_same(candidate, original_context):
		return {"ok":false, "reason":&"original_context_identity_mismatch"}
	var valid:Dictionary = _validate_original.call(candidate)
	if not valid.ok: return valid
	var authenticated:Dictionary = _authenticate_frame()
	if not authenticated.ok: return authenticated
	# 只让已认证 reset 的同一 marker 完成原同步清值，不给陌生帧借权。
	if _revoked and (not _resetting or not is_same(_reset_marker, _frame_marker)):
		return {"ok":false, "reason":&"private_generation_revoked"}
	return {"ok":true, "reason":&"current"}

# Core 唯一签发 marker；这里只缓存公开 handle，不追认手工帧。
# E2 source validator 必须走纯 validate_original_context，不能进入此消费口。
func _authenticate_frame() -> Dictionary:
	var frame:Dictionary = AtomicDomain.current_frame()
	var domain:Variant = _domain.get_ref()
	if frame.status != "COMPLETED" or domain == null or not is_same(frame.domain, domain) or not is_same(frame.original_context, original_context) or not is_same(frame.plan_identity, _plan):
		return {"ok":false, "reason":&"private_frame_mismatch"}
	var associated:Dictionary = AtomicPlan.validate_execution_binding(_association, original_context)
	if associated.status != "COMPLETED" or associated.binding_kind != "ASSOCIATION" or not is_same(associated.plan_identity, _plan) or not is_same(associated.domain_identity, domain.identity()):
		return {"ok":false, "reason":&"private_association_rejected"}
	if not is_same(_frame_marker, frame.marker):
		# PREPARE/RESUME 显式 exact marker；null 绝不用于捕获执行帧。
		var issued:Dictionary = AtomicPlan.execution_binding(domain.identity(), original_context, frame.marker)
		if issued.status != "COMPLETED" or issued.binding_kind != "FRAME":
			return {"ok":false, "reason":&"private_core_frame_rejected"}
		_frame_binding = issued.binding
		_frame_marker = frame.marker
	var checked:Dictionary = AtomicPlan.validate_execution_binding(_frame_binding, original_context, frame.marker)
	if checked.status != "COMPLETED" or checked.binding_kind != "FRAME" or not is_same(checked.plan_identity, _plan) or not is_same(checked.domain_identity, domain.identity()) or not is_same(checked.frame_marker, frame.marker):
		return {"ok":false, "reason":&"private_core_frame_rejected"}
	return {"ok":true, "reason":&"current"}

func attach_current_plan() -> Dictionary:
	return source_status(original_context)

func begin_reset(lifecycle:StringName, source:Variant) -> Dictionary:
	if _resetting: return {"ok":false, "reason":&"private_reset_busy"}
	var attached:Dictionary = attach_current_plan()
	if not attached.ok: return attached
	if lifecycle not in [&"begin", &"invalidate"] or (source != null and (lifecycle == &"invalidate" or not is_same(source, original_context))):
		return {"ok":false, "reason":&"unbound_origin"}
	_steps.append(&"authenticate_original")
	if source == null:
		_revoked = true
		_revoked_epochs.append(_epoch)
		_steps.append(&"revoke_private_epoch")
		_epoch = RefCounted.new() if lifecycle == &"begin" else null
		_steps.append(&"allocate_private_epoch" if lifecycle == &"begin" else &"invalidate_private_epoch")
	# 清值没有 callback/await；此窄权限仅覆盖原 reset 的同步清值区段。
	_reset_marker = _frame_marker
	_resetting = true
	return {"ok":true, "reason":&"current", "context":original_context}

func finish_reset(cleared:bool) -> void:
	if not _resetting or not source_status(original_context).ok: return
	_steps.append(&"clear_progress_values" if cleared else &"clear_progress_failed")
	_resetting = false
	_reset_marker = null
	if _revoked and _plan != null:
		_steps.append(&"abort_old_plan")
		AtomicPlan.abort(_plan, "private_generation_revoked")

func invalidate_live_source() -> void:
	_revoked = true
	_resetting = false
	_reset_marker = null
	if _plan != null:
		AtomicPlan.abort(_plan, "live_generation_revoked")

func diagnostic_status() -> Dictionary:
	return {"original_context":original_context, "revoked":_revoked, "revoked_epochs":_revoked_epochs.size(), "steps":_steps.duplicate()}
