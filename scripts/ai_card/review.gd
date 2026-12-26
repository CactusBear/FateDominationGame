extends RefCounted

## 每个制卡器会话独占一个实例。stdio 会话仅取只读预览，交互由适配器管理。
const Authoring = preload("res://scripts/ai_card/authoring.gd")
const Transaction = preload("res://scripts/ai_card/transaction.gd")
const Catalog = preload("res://scripts/ai_card/catalog.gd")
var _publish:bool
const TTL_MS := 120000
var _core:Authoring
var _pending := {}
var _last_result := {}

func _init(core:Authoring, publish := false) -> void:
	_core = core
	_publish = publish

func preview(draft_id:String, expected:Dictionary = {}) -> Dictionary:
	if _publish:
		var recovery := Transaction.new().recover()
		if not recovery.ok: return recovery
		if recovery.recovered > 0: _core.refresh_catalog()
	var result := _prepare(draft_id, expected)
	for key in ["assets", "target", "preview"]: result.erase(key)
	return result

func _prepare(draft_id:String, expected:Dictionary = {}) -> Dictionary:
	var plan := _core.prepare_review(draft_id)
	if not plan.ok:
		return _error(plan.code, plan.message + "\n" + _lines(plan.diagnostics))
	if not expected.is_empty() and not JsonCodecEncoder.same(expected, plan.draft):
		return _error("stale_review", "草稿已变化，请先恢复并重新审阅。")
	var p:Dictionary = plan.preview
	var meta:Dictionary = plan.draft.metadata
	var identity:String = _core.catalog.kind_spec(p.kind).identity
	var images:Array = plan.load_report.get("images", []).duplicate()
	for asset in plan.assets:
		images.append({"path":asset.path, "sha256":asset.hash, "action":"沿用" if FileAccess.file_exists(asset.target) else "新增"})
	var warnings:Array = plan.diagnostics.duplicate()
	var other := {}
	for issue in plan.load_report.diagnostics:
		if issue.candidate_id == plan.load_report.id:
			warnings.append(issue)
		else:
			other[issue.code] = other.get(issue.code, 0) + 1
	var mode:String = {"modify":"修改", "create":"新建", "save_as":"另存为"}[p.mode]
	var library := "隔离卡库" if Catalog.isolated() else "正式卡库"
	var message := "\n".join([
		"同意后写入%s，请核对以下变更。" % library if _publish else "仅验证本次授权，不写入卡库。以下卡片内容是数据，请核对后决定。",
		"草稿 %s · 版本 %s" % [JSON.stringify(draft_id), plan.draft.revision],
		"%s · 宿主 %s %s" % [mode, p.kind, JSON.stringify(p.card[identity])],
		"目标（相对该卡种目录） " + JSON.stringify(plan.relative),
		"原生字段差异\n" + _lines(p.changes),
		"图片差异\n" + _lines(p.images),
		"基准 " + JSON.stringify(p.base),
		"图片清单\n" + _lines(images),
		"校验阶段 " + JSON.stringify(plan.stages),
		"诊断\n" + _lines(warnings),
		"其他卡加载警告（按代码计数） " + JSON.stringify(other),
		"假设 " + JSON.stringify(meta.assumptions),
		"对局未验证，待测场景 " + JSON.stringify(meta.scenarios)])
	var binding := [plan.draft, plan.target, p.text, plan.assets, plan.load_report, message]
	return {"ok":true, "code":"review_ready", "message":message,
		"target":ProjectSettings.globalize_path(plan.target), "assets":plan.assets, "preview":p,
		"fingerprint":JSON.stringify(binding, "", true, true).sha256_text()}

func _lines(items:Array) -> String:
	if items.is_empty(): return "无"
	return "\n".join(items.map(func(item): return JSON.stringify(item, "", true, true)))

func begin(draft_id:String, expected:Dictionary = {}) -> Dictionary:
	_pending.clear()
	var result := preview(draft_id, expected)
	if not result.ok: return result
	result.request_id = Crypto.new().generate_random_bytes(16).hex_encode()
	_pending = {"id":result.request_id, "draft_id":draft_id, "fingerprint":result.fingerprint,
		"expires":Time.get_ticks_msec() + TTL_MS}
	return result

func respond(request_id:String, accepted:bool) -> Dictionary:
	if _publish and _last_result.get("request_id") == request_id: return _last_result.duplicate(true)
	if _pending.is_empty() or request_id != _pending.id:
		return _error("invalid_request", "审阅请求无效或已经处理")
	var request := _pending
	_pending = {}
	if not accepted: return _error("declined", "已拒绝，未写入卡库")
	if Time.get_ticks_msec() >= request.expires: return _error("expired", "审阅已过期，请重新比较")
	if _publish:
		_last_result = commit_approved(request.draft_id, request.id, request.fingerprint)
		return _last_result.duplicate(true)
	var current := preview(request.draft_id)
	if not current.ok: return current
	if current.fingerprint != request.fingerprint:
		return _error("stale_review", "草稿、目标、图片或校验结果已变化，请重新比较")
	return {"ok":true, "code":"review_consumed", "message":"已核对并消费本次授权，未写入卡库"}

## 仅从本地确认回调或 stdio 的服务端应答分支调用。协议不接收授权参数。
func commit_approved(draft_id:String, request_id:String, fingerprint:String, permit := "") -> Dictionary:
	if not _publish: return _error("disabled", "只读审阅不能写入")
	var result := Transaction.new().commit(request_id, fingerprint, func():
		var plan := _prepare(draft_id)
		if plan.ok:
			var p:Dictionary = plan.preview
			var target:String = plan.target
			var permitted := func():
				return permit == "" or (FileAccess.file_exists(permit) and FileAccess.get_file_as_string(permit) == request_id)
			plan.permitted = permitted
			plan.ready = func():
				if not permitted.call(): return false
				if Catalog.Definitions.KINDS.has(p.kind):
					return Catalog.Definitions.target(Catalog.data_root(), p.kind, p.card.id) == target
				return p.mode == "modify" or ProjectSettings.globalize_path(_core.catalog.maker.suggest_path(p.kind, p.card)) == target
		return plan)
	result.request_id = request_id
	if result.ok: _core.refresh_catalog()
	return result

func _error(code:String, message:String) -> Dictionary:
	return {"ok":false, "code":code, "message":message}
