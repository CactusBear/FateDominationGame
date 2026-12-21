extends RefCounted

class MessageRecordStream extends RefCounted:
	var _next_serial:int
	func _init(first_serial:int = 0) -> void:
		_next_serial = first_serial
	## 最新已分配身份；未分配为 -1，耗尽后保持 int64 最大值。
	func latest_allocated_serial() -> int:
		return 9223372036854775807 if _next_serial < 0 else _next_serial - 1
	func publish(text:String, player_id:int = -1) -> Dictionary:
		if text.is_empty(): return {}
		if _next_serial < 0:
			push_error("EffectManager message serial exhausted (int64); notification rejected")
			return {}
		var record:Dictionary = {"text":text, "player_id":player_id, "serial":_next_serial}
		# 最大值本身仍可分配，不执行会回绕的 +1。
		_next_serial = -1 if _next_serial == 9223372036854775807 else _next_serial + 1
		return record

class GuardContinuation extends RefCounted:
	var continuation:Callable
	var origin:Dictionary
	var ticket_id:int = MatchJournal.next_audit_identity()
	func _init(callback:Callable, captured:Dictionary) -> void:
		continuation = callback
		origin = captured

class PaymentSubject extends RefCounted:
	var data:Dictionary
	func _init(subject:Dictionary) -> void:
		data = subject
