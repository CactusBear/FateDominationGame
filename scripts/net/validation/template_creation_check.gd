extends RefCounted

## 隔离校验子进程专用的全量静态模板恢复创建预检。
## 在已加载的隔离环境内对全部御主/从者/事件/局势/攻击/令咒/地图根捕获初始表并做私有重建检查，
## 检查完立即丢弃私有图、失效临时令牌并 end_session，不污染房间或对局状态。

const InitialCapture = preload("res://scripts/match/replay_initial_state.gd")
const InitialLoad = preload("res://scripts/match/replay_initial_load.gd")

static func inspect(isolated_root:String) -> Dictionary:
	GameStart.end_session()
	var generation:Dictionary = SessionGeneration.begin_generation(&"template_creation_check")
	if not bool(generation.get("ok", false)):
		GameStart.end_session()
		return {"ok":false, "error":"静态模板预检未能签发隔离会话令牌"}
	var derived:Dictionary = SessionGeneration.derive_context(generation.get("token"), &"template_creation_check")
	if not bool(derived.get("ok", false)) or not derived.get("context") is SessionContext:
		SessionGeneration.invalidate_generation(&"template_creation_check_abort")
		GameStart.end_session()
		return {"ok":false, "error":"静态模板预检未能派生隔离会话上下文"}
	var rules_version:String = str(Engine.get_version_info().get("hash", "dev"))
	var data_version:String = isolated_root.sha256_text()
	var capture := InitialCapture.new(InitialCapture.recording_header(rules_version, data_version, "validation-templates"))
	var captured:Dictionary = capture.capture(derived.context)
	var result:Dictionary
	if not bool(captured.get("ok", false)):
		result = {"ok":false, "error":"静态模板初始表检查失败: " + str(captured.get("error", ""))}
		if captured.has("diagnostic"):
			result["diagnostic"] = captured.diagnostic
	else:
		result = InitialLoad.inspect_creation(captured.table, rules_version, data_version)
	SessionGeneration.invalidate_generation(&"template_creation_check_done")
	GameStart.end_session()
	return result
