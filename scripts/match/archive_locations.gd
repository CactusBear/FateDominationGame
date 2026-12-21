extends RefCounted

const ROOT := "user://match_saves"
const LOCAL := "user://match_saves/local"

## 不创建目录：第一次开局前或旧版本升级后，从最近存在的父目录选择。
static func browse_local() -> String:
	for root in [LOCAL, ROOT]:
		var path := ProjectSettings.globalize_path(str(root))
		if DirAccess.dir_exists_absolute(path): return path
	return ProjectSettings.globalize_path("user://")
