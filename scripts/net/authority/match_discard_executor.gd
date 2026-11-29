extends RefCounted

## 作废的执行段：只做“登记本局记录文件身份”与“关闭写入后按身份删除这一个文件”。
## 不投票、不决定去向、不碰房间；调用方（投票协调器与会话）负责授权与收尾。
## 缺原生组件、身份不符、被占用一律拒绝，绝不退回普通删除；失败不重试，原文件保留。
const ArchiveDelete = preload("res://scripts/io/archive_delete.gd")

## 记录器建好后调用一次：把“卷+文件号”只登记在运行期（authority.archive_claim），不写存档、不改格式。
## 登记失败不阻止对局，只让这一局的作废不可用并写明原因。
static func claim(authority, approved_root:String) -> void:
	authority.archive_claim = {}
	var recorder = authority.recorder
	if recorder == null or not recorder.save.is_open():
		authority.archive_claim = {"error":"本局没有打开的记录文件"}
		return
	var deleter = ArchiveDelete.new()
	var identity:String = deleter.identify(approved_root, recorder.save.path)
	if identity.is_empty():
		authority.archive_claim = {"error":deleter.error}
		return
	authority.archive_claim = {"root":approved_root, "path":recorder.save.path, "identity":identity, "error":""}

## 返回 {ok, reason, stage, recovery_required}；先关闭写入，再删除。
## 只有明确作废才允许关闭未确认后依靠原生独占检查；正常离开必须先确认关闭。
static func run(authority, require_confirmed_close:bool = false) -> Dictionary:
	var claim:Dictionary = authority.archive_claim
	var identity:String = str(claim.get("identity", ""))
	var path:String = str(claim.get("path", ""))
	var recorder = authority.recorder
	if identity.is_empty() or path.is_empty() or recorder == null or recorder.save.path != path:
		authority.close_archive()
		return _result(false, "本局记录文件身份未登记或已变化，存档保留", "unclaimed", false)
	var closed:bool = authority.close_archive()
	if require_confirmed_close and not closed:
		return _result(false, "本局记录未确认关闭，没有删除工作档", "close_unconfirmed", false)
	var receipt:Dictionary = ArchiveDelete.new().delete_owned(str(claim.root), path, identity)
	if receipt.ok:
		preload("res://scripts/match/managed_archive_claim.gd").forget(claim)
		return _result(true, "本局存档已作废并删除", str(receipt.stage), false)
	var text:String = "存档未能删除（%s），已保留，请手动处理" % str(receipt.stage)
	if receipt.recovery_required: text = "删除结果未能确认（%s），请手动检查存档" % str(receipt.stage)
	return _result(false, text, str(receipt.stage), bool(receipt.recovery_required))

static func _result(ok:bool, reason:String, stage:String, recovery_required:bool) -> Dictionary:
	return {"ok":ok, "reason":reason, "stage":stage, "recovery_required":recovery_required}
