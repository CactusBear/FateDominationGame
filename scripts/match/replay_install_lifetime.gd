extends RefCounted

const Domain = preload("res://scripts/system/atomic_execution_domain.gd")

# 对局持有完整结果；baseline 仅保存首次被替换的根引用，不复制对象图。
static var _state:Dictionary = {"result":null, "baseline":[]}

static func remember_played_session_clone(card:BaseCard) -> void:
	if _state.result != null and not SessionGeneration.in_private_frame():
		_state.result.remember_owned_birth(card)

static func publication_backing() -> Dictionary:
	return _state

# 只在 GameData 已关闭旧会话、开始整局清理时调用；随后沿用原清理/地图重置。
static func detach_for_cleanup() -> bool:
	if _state.result == null: return true
	var window_result:Dictionary = Domain.acquire_publication_window()
	if window_result.status != "COMPLETED": return false
	var window = window_result.window
	var domain = Domain.new()
	var previous = _state.result
	for write in _state.baseline:
		var staged: Dictionary
		if write.has("container"):
			staged = domain.stage_container_contents(write.target, write.container, &"runtime")
		else:
			staged = domain.stage_slot(write.target, write.key, write.value, &"runtime")
		if staged.status != "COMPLETED":
			Domain.release_publication_window(window)
			return false
	for key in ["result","baseline"]:
		if domain.stage_slot(_state,key,null if key == "result" else [],&"runtime").status != "COMPLETED":
			Domain.release_publication_window(window)
			return false
	if domain.seal(window).status != "COMPLETED":
		Domain.release_publication_window(window)
		return false
	var installed:Dictionary = domain.install_sealed(window)
	Domain.release_publication_window(window)
	if installed.status != "COMPLETED": return false
	previous.retire()
	return true
