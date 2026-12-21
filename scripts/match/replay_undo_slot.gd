extends RefCounted

## 撤回模块的当前槽位（照 ChangeRecorder.install/active/uninstall 的先例）：
## 对局录制开始时由 MatchReplay 装入、结束时卸下；出牌等需要「做错了退回」的规则只通过 active() 取，
## 不 new、不挂到 GameStart 字段上（那里的字段会被整局捕获和 schema 扫描）。
## 只放一个对象，不认识任何规则；没有录制就是 null，调用方必须自己决定「没有撤回能力时怎么办」。
static var _active = null

static func install(undo) -> void:
	_active = undo

static func uninstall(undo) -> void:
	if _active == undo:
		_active = null

static func active():
	return _active
