class_name AiCardDraftStore
extends RefCounted

## AI 制卡草稿存储。规则与卡库版本由调用方提供，不读取游戏正式卡库。

const FORMAT := 1
const PROTOCOL_VERSION := "ai-card-draft/v1"
const MAX_BYTES := 512 * 1024
const MAX_DEPTH := 32
const DRAFT_KINDS := ["material_request", "clarification", "capability_gap", "editable_draft"]
const REQUIRED_FIELDS := ["draft_id", "protocol_version", "rules", "library", "kind", "card_kind", "host", "mode", "request", "content", "resources", "assumptions", "scenarios"]
const Catalog := preload("res://scripts/ai_card/catalog.gd")

var _root: String
var _schema := JsonMakerSchemaRegistry.new()

func _init(root: String = "user://ai_card_authoring/drafts") -> void:
	_root = root
	_schema.load_types()

func save_draft(input: Dictionary, expected_revision: Variant = null) -> Dictionary:
	if expected_revision != null and not _revision_valid(expected_revision, 0):
		return _error("invalid_revision", "expected_revision 必须为非负整数")
	var checked := prepare(input)
	if not checked.ok:
		return checked
	var draft_id := str(input.draft_id)
	var path := _path_for(draft_id)
	var lock := _acquire_lock(path)
	if not lock.ok:
		return lock
	var result := _save_locked(checked.draft, expected_revision, path)
	_release_lock(path)
	return result

func prepare(input:Dictionary) -> Dictionary:
	var checked := _validate_input(input)
	if not checked.ok: return checked
	var stored := _build_stored(input, 0)
	if _depth(stored) > MAX_DEPTH: return _error("too_deep", "草稿包装后嵌套深度超限")
	if JSON.stringify(stored).to_utf8_buffer().size() > MAX_BYTES: return _error("too_large", "草稿超过大小限制")
	return {"ok":true, "draft":stored}

func _save_locked(stored:Dictionary, expected_revision, path:String) -> Dictionary:
	var existing := _read_file(path)
	if not existing.ok and existing.code != "missing":
		return existing
	var current_revision := 0
	if existing.ok:
		current_revision = int(existing.draft.get("revision", 0))
		if expected_revision == null:
			return _error("stale_revision", "草稿已存在，保存更新必须提供基准 revision")
		if int(expected_revision) != current_revision:
			return _error("stale_revision", "草稿版本已过期", {"expected": int(expected_revision), "actual": current_revision})
	elif expected_revision != null and int(expected_revision) != 0:
		return _error("stale_revision", "新草稿的基准 revision 必须为 0")
	stored.revision = current_revision + 1
	var encoded := JSON.stringify(stored, "\t", false, true) + "\n"
	if encoded.to_utf8_buffer().size() > MAX_BYTES:
		return _error("too_large", "草稿超过大小限制")
	var write_result := _write_atomic(path, encoded)
	if not write_result.ok:
		return write_result
	return {"ok": true, "draft": stored}

func load_draft(draft_id: String) -> Dictionary:
	if not _valid_id(draft_id):
		return _error("invalid_id", "草稿标识无效")
	return _read_file(_path_for(draft_id))

func _build_stored(input: Dictionary, revision: int) -> Dictionary:
	var content:Dictionary = input.content.duplicate(true)
	return {
		"format": FORMAT,
		"revision": revision,
		"metadata": {
			"draft_id": str(input.draft_id),
			"protocol_version": str(input.protocol_version),
			"rules": str(input.rules),
			"library": str(input.library),
			"kind": str(input.kind),
			"card_kind": str(input.card_kind),
			"host": str(input.host),
			"mode": str(input.mode),
			"request": str(input.request),
			"base": input.base.duplicate(true) if input.has("base") and input.base is Dictionary else null,
			"resources": input.resources.duplicate(true),
			"assumptions": input.assumptions.duplicate(true),
			"scenarios": input.scenarios.duplicate(true)
		},
		"content": content
	}

func _revision_valid(value, minimum:int) -> bool:
	return (value is int or (value is float and is_finite(value) and value == floor(value))) and value >= minimum

func _read_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _error("missing", "草稿不存在")
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _error("read_failed", "无法读取草稿")
	if file.get_length() > MAX_BYTES: return _error("too_large", "草稿超过大小限制")
	var text := file.get_as_text()
	file.close()
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return _error("too_large", "草稿超过大小限制")
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		return _error("corrupt_input", "草稿 JSON 损坏")
	if not is_same(parsed.get("format"), FORMAT) and not is_same(parsed.get("format"), float(FORMAT)):
		return _error("unsupported_format", "不支持的草稿格式")
	if not parsed.get("metadata") is Dictionary or not parsed.get("content") is Dictionary:
		return _error("corrupt_input", "草稿缺少元数据或内容")
	if _depth(parsed) > MAX_DEPTH:
		return _error("too_deep", "草稿嵌套深度超限")
	var metadata:Dictionary = parsed.metadata
	if str(metadata.get("protocol_version", "")) != PROTOCOL_VERSION:
		return _error("unsupported_protocol", "不支持的协议版本")
	if not _revision_valid(parsed.get("revision"), 1):
		return _error("corrupt_input", "草稿 revision 无效")
	if _path_for(str(metadata.get("draft_id", ""))) != path:
		return _error("corrupt_input", "草稿标识无效")
	var checked := _validate_input(metadata.merged({"content":parsed.content}, true))
	if not checked.ok: return checked
	return {"ok":true, "draft":{"format":FORMAT, "revision":int(parsed.revision), "metadata":metadata, "content":parsed.content}}

func _validate_input(input: Dictionary) -> Dictionary:
	if str(input.get("protocol_version", "")) != PROTOCOL_VERSION:
		return _error("unsupported_protocol", "不支持的协议版本")
	if input.has("format") and (not _revision_valid(input.format, 1) or input.format != FORMAT):
		return _error("unsupported_format", "不支持的草稿格式")
	if _depth(input) > MAX_DEPTH:
		return _error("too_deep", "草稿嵌套深度超限")
	for field in REQUIRED_FIELDS:
		if not input.has(field):
			return _error("invalid_input", "缺少字段：" + field)
	for field in ["draft_id", "request", "host", "card_kind", "rules", "library", "mode", "kind"]:
		if not input[field] is String: return _error("invalid_input", field + " 应为字符串")
	if input.mode not in ["create", "modify", "save_as"]:
		return _error("invalid_mode", "mode 应为 create、modify 或 save_as")
	if not _valid_id(str(input.draft_id)):
		return _error("invalid_id", "草稿标识无效")
	if not DRAFT_KINDS.has(str(input.kind)):
		return _error("invalid_kind", "草稿类型无效")
	if not input.content is Dictionary or not input.resources is Array or not input.assumptions is Array or not input.scenarios is Array:
		return _error("invalid_input", "内容、资源、假设和场景必须是对应容器")
	var host := str(input.host)
	var card_kind := str(input.card_kind)
	if not Catalog.schema_slots(_schema, host).has(card_kind):
		return _error("invalid_host", "卡种不属于指定宿主")
	if input.mode != "create" or input.get("base") != null:
		if not input.get("base") is Dictionary:
			return _error("missing_base", "修改草稿必须提供 base")
		var base:Dictionary = input.base
		if not base.get("path") is Array: return _error("invalid_base", "base.path 应为数组")
		for field in ["id", "version"]:
			if not base.get(field) is String or base[field].is_empty():
				return _error("invalid_base", "base 缺少字段：" + field)
	return {"ok": true}

func _acquire_lock(path: String) -> Dictionary:
	var lock_path := ProjectSettings.globalize_path(path + ".lock")
	var directory := path.get_base_dir()
	var made := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	if made != OK and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(directory)):
		return _error("write_conflict", "无法创建草稿目录")
	if DirAccess.dir_exists_absolute(lock_path):
		var dir := DirAccess.open(lock_path.get_base_dir())
		if not dir or dir.is_link(lock_path.get_file()): return _error("write_conflict", "草稿锁目录异常")
		var files := DirAccess.get_files_at(lock_path)
		if files.size() != 1 or files[0].get_extension() not in ["owner", "retiring"]:
			return _error("write_conflict", "无法确认旧锁的所有者，请核对是否仍有保存进程")
		var pid := files[0].get_slice(".", 0).to_int()
		if pid <= 0 or pid == OS.get_process_id() or OS.is_process_running(pid):
			return _error("write_conflict", "草稿正在被其他进程保存")
		# 仅清理已退出进程的同名标记，不删除其他竞争者新建的锁。
		if not _retire_lock(lock_path, files[0]):
			return _error("write_conflict", "草稿锁正在变化，请重试")
	var owner := str(OS.get_process_id()) + ".owner"
	var staging := lock_path + "." + Crypto.new().generate_random_bytes(12).hex_encode()
	if DirAccess.make_dir_absolute(staging) != OK: return _error("write_conflict", "无法建立草稿锁")
	var marker := FileAccess.open(staging.path_join(owner), FileAccess.WRITE)
	if marker: marker.close()
	if marker == null or DirAccess.rename_absolute(staging, lock_path) != OK:
		DirAccess.remove_absolute(staging.path_join(owner))
		DirAccess.remove_absolute(staging)
		return _error("write_conflict", "无法获得草稿保存锁")
	return {"ok": true}

func _release_lock(path: String) -> void:
	var lock := ProjectSettings.globalize_path(path + ".lock")
	_retire_lock(lock, str(OS.get_process_id()) + ".owner")

func _retire_lock(lock:String, owner:String) -> bool:
	var retired := lock + ".released." + Crypto.new().generate_random_bytes(12).hex_encode()
	# 原子认领失主标记，竞争者不能移走下一位保存者的锁。
	var claim := str(OS.get_process_id()) + "." + Crypto.new().generate_random_bytes(12).hex_encode() + ".retiring"
	if DirAccess.rename_absolute(lock.path_join(owner), lock.path_join(claim)) != OK: return false
	if DirAccess.rename_absolute(lock, retired) != OK: return false
	DirAccess.remove_absolute(retired.path_join(claim))
	DirAccess.remove_absolute(retired)
	return true

func _write_atomic(path: String, text: String) -> Dictionary:
	var directory := path.get_base_dir()
	var made := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	if made != OK and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(directory)):
		return _error("write_failed", "无法创建草稿目录")
	var temp_path := path + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return _error("write_failed", "无法写入临时草稿")
	var written := file.store_string(text)
	file.flush()
	var complete := written and file.get_error() == OK
	file.close()
	if not complete:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return _error("write_failed", "临时草稿未完整写入")
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(temp_path), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return _error("write_failed", "无法替换草稿文件")
	return {"ok": true}

func _path_for(draft_id: String) -> String:
	return _root.trim_suffix("/") + "/" + draft_id + ".json"

func _valid_id(value: String) -> bool:
	if value.is_empty() or value.length() > 96:
		return false
	for character in value:
		if not (character.to_lower() in "abcdefghijklmnopqrstuvwxyz0123456789_-") and character != ".":
			return false
	return true

func _depth(value, current: int = 0) -> int:
	if current > MAX_DEPTH:
		return current
	var deepest := current
	if value is Dictionary:
		for key in value:
			deepest = maxi(deepest, _depth(value[key], current + 1))
	elif value is Array:
		for item in value:
			deepest = maxi(deepest, _depth(item, current + 1))
	return deepest

func _error(code: String, message: String, details: Dictionary = {}) -> Dictionary:
	var result := {"ok": false, "code": code, "message": message}
	result.merge(details)
	return result
