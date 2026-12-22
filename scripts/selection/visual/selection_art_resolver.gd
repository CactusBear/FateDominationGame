extends RefCounted

## 选人/召唤/等待界面通用图片解析器。
## 御主主展示与从者召唤统一使用总览卡（_master_card_img / _servant_card_img），不加载抠图立绘；圆形头像位仍优先 _header_img。

static var _texture_cache: Dictionary = {}

static func clear_cache() -> void:
	_texture_cache.clear()

static func load_texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	path = LoadHelper.image_path(path)
	if _texture_cache.has(path):
		return _texture_cache[path]
	var tex: Texture2D = null
	if FileAccess.file_exists(path):
		var ext := path.get_extension().to_lower()
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			var image := Image.new()
			var err := ERR_FILE_UNRECOGNIZED
			match ext:
				"png": err = image.load_png_from_buffer(bytes)
				"jpg", "jpeg": err = image.load_jpg_from_buffer(bytes)
				"webp": err = image.load_webp_from_buffer(bytes)
				"svg": err = image.load_svg_from_buffer(bytes)
			if err == OK:
				tex = ImageTexture.create_from_image(image)
	if tex == null and ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	if tex != null:
		_texture_cache[path] = tex
	return tex

static func resolve_master_avatar(master) -> String:
	if master == null:
		return ""
	var header := str(master.get("_header_img"))
	if not header.is_empty() and _exists(header):
		return header
	var card := str(master.get("_master_card_img"))
	if not card.is_empty() and _exists(card):
		return card
	return header

## 御主主展示：固定使用御主总览卡（_master_card_img），缺失时才回退头像。
static func resolve_master_portrait(master) -> String:
	if master == null:
		return ""
	var card := str(master.get("_master_card_img"))
	if not card.is_empty() and _exists(card):
		return card
	var header := str(master.get("_header_img"))
	if not header.is_empty() and _exists(header):
		return header
	return card if not card.is_empty() else header

## 从者召唤展示：固定使用从者总览卡（_servant_card_img），不检索 *_portrait 抠图。
static func resolve_servant_portrait(servant) -> String:
	if servant == null:
		return ""
	var card := str(servant.get("_servant_card_img"))
	if not card.is_empty() and _exists(card):
		return card
	var header := str(servant.get("_header_img"))
	if not header.is_empty() and _exists(header):
		return header
	return header

static func resolve_master_avatar_texture(master) -> Texture2D:
	return load_texture(resolve_master_avatar(master))

static func resolve_master_portrait_texture(master) -> Texture2D:
	return load_texture(resolve_master_portrait(master))

static func resolve_servant_portrait_texture(servant) -> Texture2D:
	return load_texture(resolve_servant_portrait(servant))

static func build_master_roster_entries(masters: Array) -> Array:
	var rows: Array = []
	var seen: Dictionary = {}
	for master in masters:
		if master == null:
			continue
		var id := str(master.get("_name"))
		if id.is_empty() or seen.has(id):
			continue
		seen[id] = true
		var shown: String = str(master.get_shown_name()) if master.has_method("get_shown_name") else id
		rows.append({
			"id": id,
			"name": shown,
			"avatar": resolve_master_avatar(master),
			"portrait": resolve_master_portrait(master),
		})
	return rows

static func _exists(path: String) -> bool:
	var resolved := LoadHelper.image_path(path)
	return FileAccess.file_exists(resolved) or ResourceLoader.exists(resolved)
