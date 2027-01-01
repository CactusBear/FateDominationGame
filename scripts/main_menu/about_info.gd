class_name AboutInfo
extends RefCounted

## 主菜单「关于」界面的静态元数据、版本与构建日期读取、以及语义化版本比较工具。
## 所有可配置文案集中在此，UI 层与检查更新层共同引用，不相互耦合。

const GAME_TITLE := "Fate Domination"
const GAME_SUBTITLE := "Fate 同人桌游电子版"
const DEFAULT_BUILD_DATE := "2027-01-01"
const BUILD_INFO_PATH := "res://build_info.json"

const GITHUB_REPO := "CactusBear/FateDominationGame"
const GITHUB_RELEASES_API := "https://api.github.com/repos/CactusBear/FateDominationGame/releases/latest"
const GITHUB_RELEASES_PAGE := "https://github.com/CactusBear/FateDominationGame/releases"

const CONTACT_EMAIL := "1361075473@qq.com"

const CREDITS: Array[Dictionary] = [
	{"role": "主策划", "name": "仙人掌熊"},
	{"role": "程序", "name": "仙人掌熊"},
	{"role": "美术", "name": "斯基ski"},
]

const DISCLAIMER := (
	"本项目为《Fate》同人桌游的粉丝向非盈利电子化作品，仅用于学习、交流与桌面游戏体验。"
	+ "原作世界观、角色及相关知识产权均归 TYPE-MOON 及各自权利人所有。"
	+ "如有侵权请联系上方邮箱，我们将及时处理。"
)

const LICENSES: Array[Dictionary] = [
	{"name": "Godot Engine 4.7", "license": "MIT License"},
	{"name": "Bodoni Moda 字体", "license": "SIL Open Font License 1.1"},
	{"name": "江城尖刃黑 字体", "license": "SIL Open Font License 1.1"},
	{"name": "WebRTC Native / libdatachannel", "license": "MPL-2.0 / BSD 等开源许可"},
]


static func get_version() -> String:
	var ver := str(ProjectSettings.get_setting("application/config/version", "0.0.1")).strip_edges()
	return ver if not ver.is_empty() else "0.0.1"


## 优先读取项目配置或打包写入的 res://build_info.json，均无时回退到 DEFAULT_BUILD_DATE。
static func get_build_date() -> String:
	var from_cfg := str(ProjectSettings.get_setting("application/config/build_date", "")).strip_edges()
	if not from_cfg.is_empty():
		return from_cfg
	if FileAccess.file_exists(BUILD_INFO_PATH):
		var raw := FileAccess.get_file_as_string(BUILD_INFO_PATH)
		var parsed: Variant = JSON.parse_string(raw)
		if parsed is Dictionary:
			var from_file := str(parsed.get("build_date", "")).strip_edges()
			if not from_file.is_empty():
				return from_file
	return DEFAULT_BUILD_DATE


static func get_version_label() -> String:
	return "v%s · 构建于 %s" % [get_version(), get_build_date()]


## 比较 current 与 latest 两个语义化版本号（容忍前导 v/V 与 -alpha/-rc 等预发布后缀）。
## 返回：1 表示 latest 更新，0 表示相同，-1 表示 latest 更旧。
static func compare_versions(current: String, latest: String) -> int:
	var a := _parse_version(current)
	var b := _parse_version(latest)
	var max_len := maxi(a["nums"].size(), b["nums"].size())
	for i in max_len:
		var va: int = a["nums"][i] if i < a["nums"].size() else 0
		var vb: int = b["nums"][i] if i < b["nums"].size() else 0
		if vb > va:
			return 1
		if vb < va:
			return -1
	var pa: String = a["pre"]
	var pb: String = b["pre"]
	if pa == pb:
		return 0
	if pa.is_empty():
		return -1
	if pb.is_empty():
		return 1
	return 1 if pb > pa else -1


static func _parse_version(raw: String) -> Dictionary:
	var s := raw.strip_edges()
	if s.begins_with("v") or s.begins_with("V"):
		s = s.substr(1)
	var pre := ""
	var dash_idx := s.find("-")
	if dash_idx != -1:
		pre = s.substr(dash_idx + 1).strip_edges()
		s = s.substr(0, dash_idx)
	var plus_idx := s.find("+")
	if plus_idx != -1:
		s = s.substr(0, plus_idx)
	var nums: Array[int] = []
	for part in s.split("."):
		var token := part.strip_edges()
		if token.is_valid_int():
			nums.append(token.to_int())
		else:
			nums.append(0)
	return {"nums": nums, "pre": pre}
