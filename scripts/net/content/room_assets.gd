class_name RoomAssets
extends RefCounted

const Catalog = preload("res://scripts/net/content/data_catalog.gd")
const Assembler = preload("res://scripts/net/content/room_data_assembler.gd")
const Cache = preload("res://scripts/net/content/content_cache.gd")
const MapImages = preload("res://scripts/system/map_images.gd")
const PREFIX := "room://"
var error: String = ""
var _paths: Dictionary = {}
var _json_only := false
var _resolved_cache: Dictionary = {}
var generation: int = 0
var image_fallback_root:String = "":
	set(value):
		if image_fallback_root == value: return
		image_fallback_root = value
		_resolved_cache.clear()
		generation += 1

func clear() -> void:
	_paths.clear()
	_json_only = false
	_resolved_cache.clear()
	image_fallback_root = ""
	generation += 1
	error = ""

## 安装只在全部文件校验成功后原子提交路径表。
func is_installed() -> bool:
	# 保留上一份路径表供现有画面使用，但失败的复验不能作为同步确认凭据。
	return error.is_empty() and not _paths.is_empty()

## 安装本机已组装目录，不接受网络提供的本机绝对目录。
func install(files: Array, directory: String, max_file_bytes: int, maintenance:Callable = Callable()) -> bool:
	if not _install_checkpoint(maintenance): return false
	var validator = Assembler.new()
	if not validator.validate(files, max_file_bytes):
		error = validator.error
		return false
	var paths: Dictionary = {}
	var json_only := not files.is_empty()
	for item in files:
		if item.path.get_extension().to_lower() != "json": json_only = false
		if not _install_checkpoint(maintenance): return false
		var path: String = directory.path_join(item.path)
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			error = "房间素材文件校验失败：" + item.path
			return false
		var size: int = file.get_length()
		# 本地清单原有语义允许零长度；网络下载的正长度限制独立保留。
		if size != item.size or size > max_file_bytes:
			file.close()
			error = "房间素材文件校验失败：" + item.path
			return false
		var bytes := file.get_buffer(size)
		var read_error := file.get_error()
		file.close()
		if read_error != OK or bytes.size() != size or Cache.digest(bytes) != item.hash:
			error = "房间素材文件校验失败：" + item.path
			return false
		paths[item.path] = path
	if not _install_checkpoint(maintenance): return false
	_paths = paths
	_json_only = json_only
	_resolved_cache.clear()
	generation += 1
	error = ""
	return true

func _install_checkpoint(maintenance:Callable) -> bool:
	if maintenance.is_valid() and maintenance.call() == false:
		error = "房间素材安装已取消"
		return false
	return true

func resolve(reference: String) -> String:
	if _resolved_cache.has(reference):
		return str(_resolved_cache[reference])
	var resolved := _resolve_uncached(reference)
	_resolved_cache[reference] = resolved
	return resolved

func _resolve_uncached(reference: String) -> String:
	if not reference.begins_with(PREFIX):
		return reference if reference.begins_with("res://assets/") else ""
	var relative := reference.trim_prefix(PREFIX)
	if not Catalog.safe_path(relative):
		return ""
	if _paths.has(relative): return str(_paths[relative])
	if not image_fallback_root.is_empty():
		var fallback:String = image_fallback_root.path_join(relative)
		if FileAccess.file_exists(fallback) or ResourceLoader.exists(fallback): return fallback
	return ""

## 只转换协议显式的图片字段；既不查询本机模板，也不改权威源对象。
func map_tree(value, encode: bool, data_dir: String = "", files: Array = []):
	if value is Array:
		var result: Array = []
		result.resize(value.size())
		for i in value.size():
			result[i] = map_tree(value[i], encode, data_dir, files)
		return result
	if value is Dictionary:
		var result: Dictionary = {}
		for key in value:
			var item = value[key]
			if key == "map_images" and item is Dictionary:
				# 线上只保留相对名。已校验的镜像不接受客户端专用的本地路径字段。
				if encode:
					result[key] = MapImages.references(item)
				else:
					result["map_image_paths"] = _map_image_paths(item)
			elif key in ["image", "back_image", "avatar", "master_command_spell_image"] and item is String:
				result[key] = encode_path(item, data_dir, files) if encode else resolve(item)
			elif key == "command_spell_use_images" and item is Array:
				var mapped_images: Array = []
				mapped_images.resize(item.size())
				for i in item.size():
					var img_item = item[i]
					if img_item is String:
						mapped_images[i] = encode_path(img_item, data_dir, files) if encode else resolve(img_item)
					else:
						mapped_images[i] = img_item
				result[key] = mapped_images
			else:
				result[key] = map_tree(item, encode, data_dir, files)
		return result
	return value

func _map_image_paths(images: Dictionary) -> Dictionary:
	var paths := {}
	for key in MapImages.references(images):
		var relative: String = "maps/" + images[key]
		if _paths.has(relative):
			paths[key] = resolve(PREFIX + relative)
		# 仅规则存档缺图可回落。正常房间缺图时，客机私有的同名文件不能替代清单。
		elif _json_only and not image_fallback_root.is_empty():
			var cache_key := ["map", relative]
			if not _resolved_cache.has(cache_key):
				_resolved_cache[cache_key] = MapImages.resolve(images[key], image_fallback_root)
			paths[key] = _resolved_cache[cache_key]
	return paths

static func encode_path(path: String, root: String, files: Array) -> String:
	var prefix := root.trim_suffix("/") + "/"
	if not path.begins_with(prefix):
		return path if path.begins_with("res://assets/") else ""
	var relative := path.trim_prefix(prefix)
	if not Catalog.safe_path(relative):
		return ""
	for item in files:
		if item.path == relative:
			return PREFIX + relative
	# 仅由公开图片字段的映射器调用；档内规则可能声明未随档保存的图片。
	# 保留安全相对名交客户端按本机配置回落，不传服务端绝对路径。
	return PREFIX + relative
