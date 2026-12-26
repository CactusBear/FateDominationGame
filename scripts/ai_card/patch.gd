extends RefCounted

## 只读卡库。调用方只传枚举返回的标识，文件路径始终来自本地 JsonMaker。
const Maker = preload("res://json_maker/json_maker.gd")
const Catalog = preload("res://scripts/ai_card/catalog.gd")
const PatchText = preload("res://scripts/ai_card/patch_text.gd")
var _maker: Maker

func _init(maker: Maker = null) -> void:
	_maker = maker if maker != null else Maker.new()

func list_cards(kind: String = "") -> Array:
	var rows := []
	for entry in _entries(kind):
		var source := _read(entry)
		if source.ok:
			rows.append({"id":source.id, "kind":source.kind, "name":source.name, "version":source.version})
	return rows

func read_card(id: String) -> Dictionary:
	for entry in _entries(""):
		if entry.id == id:
			return _read(entry)
	return _error("unknown_card", "卡牌标识不存在，请刷新卡库重新比较")

## 只供本地校验器使用。路径来自枚举，不可作为协议返回值。
func library_snapshot() -> Dictionary:
	var cards := []
	var paths := {}
	var hashes := {}
	for entry in _entries(""):
		var row := _read(entry)
		if not row.ok: return row
		cards.append(row)
		paths[entry.id] = entry.path
		hashes[entry.path] = row.text.sha256_text()
	return {"ok":true, "cards":cards, "paths":paths, "library":JSON.stringify(hashes).sha256_text()}

func _entries(kind: String) -> Array:
	var entries := []
	for root in _maker.file_kinds() + Catalog.Definitions.KINDS.values():
		if kind != "" and root.id != kind:
			continue
		for file in Catalog.files(_maker, root.id):
			var id := (str(root.id) + ":" + str(file.path)).sha256_text()
			entries.append({"kind":root.id, "id":id, "name":file.shown, "path":file.path})
	return entries

func _read(entry: Dictionary) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(entry.path)
	var text := bytes.get_string_from_utf8()
	var card = JSON.parse_string(text)
	if not card is Dictionary:
		return _error("invalid_card", "无法读取原卡，请刷新卡库重新比较")
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	return {"ok":true, "id":entry.id, "kind":entry.kind, "name":entry.name,
		"version":hash.finish().hex_encode(), "card":card, "text":text}

func _error(code: String, message: String) -> Dictionary:
	return {"ok":false, "code":code, "message":message}

func preview(draft: Dictionary, snapshot:Dictionary = {}) -> Dictionary:
	if not draft.get("metadata") is Dictionary or not draft.get("content") is Dictionary:
		return _error("invalid_draft", "需要已保存的可编辑草稿")
	var meta: Dictionary = draft.metadata
	if meta.get("kind") != "editable_draft" or not meta.get("resources") is Array:
		return _error("invalid_draft", "仅可预览带资源清单的可编辑草稿")
	var host := str(meta.get("host", ""))
	var slots := Catalog.schema_slots(_maker.schema, host)
	if not slots.has(meta.get("card_kind")):
		return _error("invalid_host", "卡种与宿主不匹配")
	var kind: String = meta.card_kind if host == "" else host
	if meta.get("mode") == "create":
		if not draft.content.get("card") is Dictionary or draft.content.has("changes"):
			return _error("invalid_card", "新建需要 content.card 提供完整宿主")
		var card: Dictionary = draft.content.card.duplicate(true)
		return _result(meta, kind, {}, card, _maker.export_text(card))
	if meta.get("mode") not in ["modify", "save_as"]:
		return _error("invalid_mode", "不支持此模式")
	if not meta.get("base") is Dictionary or not meta.base.get("id") is String or not meta.base.get("path") is Array:
		return _error("invalid_base", "请提供原卡标识、版本和路径")
	var source := _source(meta.base.id, snapshot)
	if not source.ok: return source
	if source.version != meta.base.get("version"):
		return _error("stale_base", "原卡版本已改变，请重新读取并比较").merged({
			"path":["metadata", "base", "version"], "expected":source.version, "actual":meta.base.get("version")})
	if source.kind != kind:
		return _error("invalid_host", "原卡与指定宿主不匹配")
	if Catalog.Definitions.KINDS.has(kind) and not meta.base.path.is_empty():
		return _error("invalid_path", "请从定义根对象修改，base.path 使用空数组")
	var selected := _resolve(source.card, meta.base.path)
	if selected.is_empty() or not selected.value is Dictionary:
		return _error("invalid_path", "对象路径失效，请重新比较").merged({
			"path":["metadata", "base", "path"], "expected":"存在的对象路径", "actual":meta.base.path})
	var slot: Array = slots[meta.card_kind]
	if host != "" and (selected.path.slice(0, slot.size()) != slot or selected.path.size() <= slot.size() or not selected.path[slot.size()] is int):
		return _error("invalid_path", "请用宿主字段和数组下标指定子牌")
	return _apply(meta, draft.content, source, selected.path)

func _source(id:String, snapshot:Dictionary) -> Dictionary:
	if snapshot.is_empty(): return read_card(id)
	for row in snapshot.cards:
		if row.id == id: return row
	return _error("unknown_card", "原卡不存在，请刷新并重新选择")

## JSON 回读后整数下标可能是 float。字符串只作字典键，绝不按名字检索数组。
func _resolve(value, path: Array) -> Dictionary:
	var keys := []
	for key in path:
		if value is Array:
			if not (key is int or key is float) or key < 0 or key >= value.size() or key != floor(key): return {}
			key = int(key)
		elif not value is Dictionary or not key is String or not value.has(key):
			return {}
		keys.append(key)
		value = value[key]
	return {"path":keys, "value":value}

func _apply(meta: Dictionary, content: Dictionary, source: Dictionary, path: Array) -> Dictionary:
	if not content.get("changes") is Array or content.has("card"):
		return _error("invalid_patch", "修改和另存需要 content.changes")
	var card: Dictionary = source.card.duplicate(true)
	# true 为已替换的路径，false 为它的祖先，两种提交顺序均拒绝重叠。
	var touched := {}
	for change in content.changes:
		if not change is Dictionary or not change.get("path") is Array or not change.has("value"):
			return _error("invalid_patch", "每项修改需要相对路径和原生值")
		var target := _resolve(source.card, path + change.path)
		if target.is_empty() and change.path.size() == 1 and Catalog.Definitions.KINDS.has(source.kind):
			var key = change.path[0]
			if _maker.blank(source.kind).has(key) or (source.kind == "map" and key in Catalog.Definitions.MapImages.FIELDS) or (source.kind == "ruleset" and key == "phase_flow"):
				target = {"path":change.path}
		if target.is_empty():
			return _error("invalid_path", "字段路径失效，请重新比较").merged({
				"path":path + change.path, "expected":"存在的字段", "actual":"未找到"})
		var keys: Array = target.path
		for i in keys.size() + 1:
			var prefix := keys.slice(0, i)
			if touched.get(prefix, false) or (i == keys.size() and touched.has(prefix)):
				return _error("overlap", "修改路径重叠，请重新比较")
			touched[prefix] = i == keys.size()
		if change.path.is_empty() and not change.value is Dictionary:
			return _error("invalid_patch", "选中对象必须保留为字典")
		if keys.is_empty():
			card = change.value
		else:
			var owner = _resolve(card, keys.slice(0, -1)).value
			owner[keys.back()] = change.value
	var text := PatchText.new().render(source.text, source.card, card)
	if text.is_empty():
		return _error("unsafe_patch", "无法无损保留原文，请重新比较")
	return _result(meta, source.kind, source.card, card, text).duplicate(true)

func compiled_preview(preview:Dictionary, card:Dictionary, snapshot:Dictionary) -> Dictionary:
	var original := {}
	if preview.mode != "create":
		var source := _source(preview.base.id, snapshot)
		if not source.ok: return source
		original = source.card
	var text := PatchText.new().render(preview.text, preview.card, card)
	if text.is_empty(): return _error("unsafe_patch", "原文与编译结果不一致，请重新比较")
	return _result(preview, preview.kind, original, card, text)

func _result(meta: Dictionary, kind: String, original: Dictionary, card: Dictionary, text: String) -> Dictionary:
	var changes := PatchText.diff(original, card)
	var images := PatchText.diff(_image_fields(original, kind), _image_fields(card, kind))
	return {"ok":true, "mode":meta.mode, "kind":kind, "base":meta.get("base"),
		"card":card, "text":text, "changes":changes, "images":images, "resources":meta.resources.duplicate(true)}

func _image_fields(card: Dictionary, kind: String) -> Dictionary:
	var fields := {}
	if Catalog.Definitions.KINDS.has(kind):
		if kind == "map":
			for key in Catalog.Definitions.MapImages.FIELDS:
				if card.has(key): fields[key] = card[key]
		return fields
	for hit in _maker.images_of(card, kind):
		var path := _find_object(card, hit.obj, [])
		fields[path + [hit.field.key]] = hit.obj[hit.field.key]
	return fields

func _find_object(value, target: Dictionary, path: Array) -> Array:
	if is_same(value, target): return path
	if value is Dictionary or value is Array:
		for key in (value.keys() if value is Dictionary else range(value.size())):
			var found := _find_object(value[key], target, path + [key])
			if not found.is_empty(): return found
	return []
