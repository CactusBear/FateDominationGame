class_name UpdateChecker
extends Node

## 独立的 GitHub Releases 最新版本检查器。
## 通过 check_finished(result) 信号回报结构化状态，不依赖任何具体 UI。

signal check_finished(result: Dictionary)

const TIMEOUT_SECONDS := 12.0
const USER_AGENT := "FateDominationGame"
const MAX_NOTES_LEN := 220
const AboutInfoScript := preload("res://scripts/main_menu/about_info.gd")

var _http: HTTPRequest
var _checking := false


func is_checking() -> bool:
	return _checking


func check_latest(api_url: String = "") -> void:
	if _checking:
		return
	var target_url := api_url.strip_edges()
	if target_url.is_empty():
		target_url = AboutInfoScript.GITHUB_RELEASES_API
	_ensure_http()
	_checking = true
	var headers := PackedStringArray([
		"Accept: application/vnd.github+json",
		"User-Agent: " + USER_AGENT,
	])
	var err := _http.request(target_url, headers)
	if err != OK:
		_checking = false
		check_finished.emit({
			"status": "error",
			"message": "无法发起更新检查请求（错误码 %d）" % err,
			"url": AboutInfoScript.GITHUB_RELEASES_PAGE,
		})


func cancel() -> void:
	if _http != null and _checking:
		_http.cancel_request()
	_checking = false


func _ensure_http() -> void:
	if _http != null and is_instance_valid(_http):
		return
	_http = HTTPRequest.new()
	_http.name = "ReleaseHttp"
	_http.timeout = TIMEOUT_SECONDS
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_checking = false
	if result != HTTPRequest.RESULT_SUCCESS:
		var msg := "网络连接失败，请检查网络后重试"
		if result == HTTPRequest.RESULT_TIMEOUT:
			msg = "检查更新超时，请稍后再试"
		check_finished.emit({
			"status": "error",
			"message": msg,
			"url": AboutInfoScript.GITHUB_RELEASES_PAGE,
		})
		return

	if response_code == 404:
		check_finished.emit({
			"status": "no_release",
			"message": "仓库暂无正式发布的版本",
			"url": AboutInfoScript.GITHUB_RELEASES_PAGE,
		})
		return

	if response_code == 403 or response_code == 429:
		check_finished.emit({
			"status": "error",
			"message": "GitHub 接口请求受限，请稍后再试或直接访问发布页",
			"url": AboutInfoScript.GITHUB_RELEASES_PAGE,
		})
		return

	if response_code != 200:
		check_finished.emit({
			"status": "error",
			"message": "检查更新失败（HTTP %d）" % response_code,
			"url": AboutInfoScript.GITHUB_RELEASES_PAGE,
		})
		return

	var text := body.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		check_finished.emit({
			"status": "error",
			"message": "更新信息解析失败",
			"url": AboutInfoScript.GITHUB_RELEASES_PAGE,
		})
		return

	var tag := str(parsed.get("tag_name", "")).strip_edges()
	var html_url := str(parsed.get("html_url", AboutInfoScript.GITHUB_RELEASES_PAGE)).strip_edges()
	if html_url.is_empty():
		html_url = AboutInfoScript.GITHUB_RELEASES_PAGE
	if tag.is_empty():
		check_finished.emit({
			"status": "no_release",
			"message": "未获取到有效版本号",
			"url": html_url,
		})
		return

	var current: String = AboutInfoScript.get_version()
	var cmp: int = AboutInfoScript.compare_versions(current, tag)
	var clean_tag := tag if tag.begins_with("v") or tag.begins_with("V") else "v" + tag
	if cmp > 0:
		var notes := _trim_notes(str(parsed.get("body", "")))
		check_finished.emit({
			"status": "update_available",
			"current_version": current,
			"latest_version": clean_tag,
			"notes": notes,
			"published_at": str(parsed.get("published_at", "")).substr(0, 10),
			"url": html_url,
		})
	else:
		check_finished.emit({
			"status": "up_to_date",
			"current_version": current,
			"latest_version": clean_tag,
			"url": html_url,
		})


func _trim_notes(raw: String) -> String:
	var s := raw.replace("\r\n", "\n").strip_edges()
	if s.length() > MAX_NOTES_LEN:
		return s.substr(0, MAX_NOTES_LEN).strip_edges() + "…"
	return s
