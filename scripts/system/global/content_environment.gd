class_name ContentEnvironment
extends RefCounted


# 捕获当前全局内容目录与图片回落根快照。
static func capture() -> Dictionary:
	return {
		"session_data_dir": LoadHelper.session_data_dir,
		"image_fallback_root": LoadHelper.image_fallback_root,
		"stored_jsons_path": LoadGame.stored_jsons_path,
	}


# 切换全局数据根与缓存路径；token 由调用方持有，嵌套按后进先出恢复。
# 路径原样传递，不校验、加载、清缓存或保存额外状态。
static func install(data_root: String, cache_path: String) -> Dictionary:
	var token := capture()
	LoadHelper.session_data_dir = data_root
	LoadGame.stored_jsons_path = cache_path
	return token


# token 必须是 capture/install 返回的未篡改字典。
# 不自动恢复：调用方在成功、失败和提前返回路径都须显式调用。
static func restore(token: Dictionary) -> void:
	if token.has("session_data_dir"):
		LoadHelper.session_data_dir = token["session_data_dir"]
	if token.has("image_fallback_root"):
		LoadHelper.image_fallback_root = token["image_fallback_root"]
	if token.has("stored_jsons_path"):
		LoadGame.stored_jsons_path = token["stored_jsons_path"]
