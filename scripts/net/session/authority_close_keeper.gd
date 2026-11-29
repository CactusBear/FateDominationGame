extends Node

# 持原 host，不复制 manager；host 的现有 _drain_close 是唯一泵送者。
var _holders:Array = []
var _completed:Dictionary = {}

func hand_off(host:RefCounted, vote_id:String = "") -> Dictionary:
	if host == null: return {"request_id":"", "state":"unknown", "reason":"没有 host"}
	for held in _holders:
		if is_same(held, host): return host.close_progress() if host.has_method("close_progress") else {"request_id":"", "state":"unknown", "reason":"host 不提供进度"}
	_holders.append(host) # 先持有，才允许 session 清引用。
	if host.has_method("close_progress"):
		var status:Dictionary = host.close_progress()
		if status.get("state") == "not_requested":
			status = host.request_voted_close(vote_id) if not vote_id.is_empty() else host.request_close()
		if status.get("state") != "released" and host.has_method("ensure_close_pump"): host.ensure_close_pump()
		return status
	host.call("close")
	return {"request_id":"", "state":"unknown", "reason":"host 不提供进度"}

func progress(request_id:String) -> Dictionary:
	for host in _holders:
		if host.has_method("close_progress"):
			var status:Dictionary = host.close_progress()
			if status.get("request_id") == request_id and not request_id.is_empty(): return status
	if _completed.has(request_id): return _completed[request_id].duplicate(true)
	return {"request_id":request_id, "state":"unknown", "reason":"关闭请求不存在"}

func all_progress() -> Array:
	var result:Array = []
	for host in _holders:
		if host.has_method("close_progress"): result.append(host.close_progress())
	for status in _completed.values(): result.append(status.duplicate(true))
	return result

func _process(_delta:float) -> void:
	for i in range(_holders.size() - 1, -1, -1):
		var host = _holders[i]
		if not host.has_method("close_progress"): continue
		var status:Dictionary = host.close_progress()
		if status.get("saved") == true and status.get("exited") == true and status.get("released") == true and (not host.has_method("close_handoff_finished") or host.close_handoff_finished()):
			_completed[status.request_id] = status.duplicate(true)
			_holders.remove_at(i)
