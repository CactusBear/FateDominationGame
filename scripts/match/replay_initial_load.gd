extends RefCounted

## S4-2 初始表装载编排：结构校验 → 私有重建 → 新局来源 → 统一安装。
## 只按既有顺序编排，不新造解析：文件读取/摘要/版本身份由调用方（MatchReplay._format4_preflight）单一负责。
## 校验与私有重建都与当前局无关，因此任何拒绝都发生在关旧局之前；安装本身是同批原子提交。

const Capture = preload("res://scripts/match/replay_initial_state.gd")
const Rebuild = preload("res://scripts/match/replay_initial_rebuild.gd")
const Origins = preload("res://scripts/match/replay_restore_origins.gd")
const Install = preload("res://scripts/match/replay_graph_install.gd")
const Owner = preload("res://scripts/match/replay_object_owner.gd")


## begin_session 只在表校验与私有重建都通过后调用：由存档会话方关旧局、按文件头建新局并返回新来源。
static func load(table, rules_version:String, data_version:String, begin_session:Callable) -> Dictionary:
	var builder = Rebuild.new()
	var prepared := _prepare(builder, table, rules_version, data_version)
	if not prepared.ok: return prepared
	var built = prepared.result
	var context = begin_session.call()
	var origins:Dictionary = Origins.prepare(built, context)
	if not bool(origins.get("ok", false)):
		builder.discard()
		return _failed("初始表来源恢复失败: " + str(origins.get("error", "")))
	var installed:Dictionary = Install.install(built, context)
	if not bool(installed.get("ok", false)):
		# 安装失败在首次写入前返回，未交出的整图由重建器释放，不留半局。
		builder.discard()
		return _failed("初始表安装失败: " + str(installed.get("error", "")))
	return {"ok": true, "error": "", "result": built}


## 仅供隔离校验。不要把私有图或其对象引用放进可传输的报告。
static func inspect_creation(table, rules_version:String, data_version:String) -> Dictionary:
	var builder = Rebuild.new()
	var prepared := _prepare(builder, table, rules_version, data_version)
	builder.discard()
	prepared.erase("result")
	return prepared

static func _prepare(builder, table, rules_version:String, data_version:String) -> Dictionary:
	var checked:Dictionary = Capture.validate(table)
	if not checked.ok:
		var check_path:String = str(checked.get("path", "$"))
		var check_detail := _failed("初始表校验失败: %s @ %s" % [checked.error, check_path])
		_attach_owner_diagnostic(check_detail, table, Owner.extract_object_ids(check_path), str(checked.error), check_path)
		return check_detail
	var built = builder.prepare(table, rules_version, data_version)
	if _ok(built): return {"ok":true,"error":"","result":built}
	var detail := _failed("初始表重建失败: " + _error(built))
	if built is Dictionary:
		var path:String = str(built.get("path", ""))
		if not path.is_empty(): detail.error += " @ " + path
		var ids:Array = built.get("object_ids", built.get("cycle_ids", []))
		if ids.is_empty(): ids = Owner.extract_object_ids(path)
		_attach_owner_diagnostic(detail, table, ids, _error(built), path)
	return detail


static func _attach_owner_diagnostic(detail:Dictionary, table, ids:Array, reason:String, path:String) -> void:
	if ids.is_empty(): return
	var found:Dictionary = Owner.locate(table, ids, Owner.DEFAULT_ROLES, Owner.DEFAULT_LIMIT, {"reason":reason,"path":path})
	detail.diagnostic = found
	var readable:String = Owner.text(found)
	if not readable.is_empty(): detail.error += "\n" + readable


static func _failed(reason:String) -> Dictionary:
	return {"ok": false, "error": reason, "result": null}


# 准备/安装的失败是字典、成功是重建结果对象：两种形状都按 ok/error 读。
static func _ok(value) -> bool:
	return bool(value.get("ok", false) if value is Dictionary else value.get("ok"))


static func _error(value) -> String:
	return str(value.get("error", "") if value is Dictionary else value.get("error"))
