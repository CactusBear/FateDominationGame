extends Node
## 真人测试包的同机多开身份：exe 旁存在 test-users 目录即为声明（正式包不带，行为不变）。
## 启动时占用第一个空闲的 test-users/playerN，并把 user:// 与临时目录指过去，
## 这样同一台电脑双击两次客户端就是两个独立身份，不需要启动脚本。
## 必须在 _init 做：其他 autoload 的 _init/静态初始化会更早触碰 user://。

const ROOT_NAME := "test-users"
const PORT_BASE := 47310
# shortcut: 同一测试包最多 64 个并发客户端，测试真需要更多时调大。
const MAX_SLOTS := 64

var slot_name := ""
var _lock: TCPServer = null

func _init() -> void:
	if OS.has_feature("editor"):
		return
	var root := OS.get_executable_path().get_base_dir().path_join(ROOT_NAME)
	if not DirAccess.dir_exists_absolute(root):
		return
	# 客户端自己拉起的子进程继承了已隔离的环境，沿用即可，不能再占一个新身份。
	if OS.get_environment("APPDATA").replace("\\", "/").begins_with(root):
		return
	var claimed := claim(PORT_BASE, MAX_SLOTS)
	if claimed.is_empty():
		push_error("测试身份目录已全部占用（%d 个），本次使用系统默认用户目录" % MAX_SLOTS)
		return
	_lock = claimed.lock
	slot_name = claimed.name
	# shortcut: 引擎日志与着色器缓存路径在脚本运行前已定，重定向后着色器缓存存不进去（每次启动重编译，日志有 _save_to_cache 报错，不影响游戏）；要消掉得改成自重启。
	var base := root.path_join(slot_name)
	for key in ["APPDATA", "LOCALAPPDATA", "TEMP"]:
		var dir := base.path_join(key.to_lower())
		DirAccess.make_dir_recursive_absolute(dir)
		OS.set_environment(key, dir)
	OS.set_environment("TMP", OS.get_environment("TEMP"))
	# 引擎只在启动时建 user:// 根目录，重定向后要自己建，否则 user:// 下所有写入失败。
	DirAccess.make_dir_recursive_absolute(OS.get_user_data_dir())

## 占用第一个空闲槽位；锁是本机端口，进程退出（含崩溃）自动释放。文件锁实测跨进程无效。
static func claim(port_base: int, max_slots: int) -> Dictionary:
	for n in range(1, max_slots + 1):
		var server := TCPServer.new()
		if server.listen(port_base + n, "127.0.0.1") == OK:
			return {"name": "player%d" % n, "lock": server}
	return {}
