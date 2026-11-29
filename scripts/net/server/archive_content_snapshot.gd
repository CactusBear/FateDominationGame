extends RefCounted

const Content = preload("res://scripts/match/save_content.gd")
const Assembler = preload("res://scripts/net/content/room_data_assembler.gd")
const Paths = preload("res://scripts/net/server/recovery_path_safety.gd")
const Catalog = preload("res://scripts/net/content/data_catalog.gd")

# 与旧的纯规则快照使用相同寻址方式；混合快照则连图片路径和摘要一起寻址。
static func root_for_files(directory:String, files:Array) -> String:
	var hashes:Dictionary = {}
	for item in files:
		if not item is Dictionary or not item.get("path") is String or not item.get("hash") is String: return ""
		if item.path.get_file() in Content.GENERATED_FILES: continue
		if hashes.has(item.path): return ""
		hashes[item.path] = item.hash
	var names:Array = hashes.keys()
	names.sort()
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	for name in names: hash.update((name+"\n"+str(hashes[name])+"\n").to_utf8_buffer())
	return directory.path_join("archive-data").path_join(hash.finish().hex_encode())

static func install(jsons:Dictionary, manifest:Dictionary, approved:Array, fixed_root:String, directory:String, cache) -> Dictionary:
	var assembler := Assembler.new()
	var sources:Dictionary = {}
	if not approved.is_empty():
		if not assembler.validate(approved, cache.max_file_bytes): return {"ok":false,"error":assembler.error}
		for item in approved:
			if not Content.is_json(item.path): sources[item.hash] = item
	var files:Array = []
	var images:Array = []
	for name in jsons:
		files.append({"path":name,"hash":Content.digest_hex(jsons[name]),"size":jsons[name].size()})
	for name in manifest:
		if not name is String or name.get_extension().to_lower() not in Catalog.EXTENSIONS or Content.is_json(name): continue
		if not sources.has(manifest[name]): continue
		var source:Dictionary = sources[manifest[name]]
		files.append({"path":name,"hash":source.hash,"size":source.size})
		images.append(source)
	if not assembler.validate(files, cache.max_file_bytes): return {"ok":false,"error":assembler.error}
	if images.is_empty():
		var installed := Content.install(jsons,directory.path_join("archive-data"))
		installed.files = files
		return installed
	var target := root_for_files(directory,files)
	if not Paths.checked(directory,target,true): return {"ok":false,"error":"存档的内容目录不可用"}
	if DirAccess.dir_exists_absolute(target):
		if not Paths.tree(directory,target,[40000]): return {"ok":false,"error":"存档的内容目录无法核对"}
		var listing := Content.list_files(target)
		var names:Array = files.map(func(item):return item.path)
		names.sort()
		if not listing.ok or names!=listing.files: return {"ok":false,"error":"存档的内容目录已改变"}
	else:
		for source in images:
			var path:String = fixed_root.path_join(source.path)
			if not Paths.checked(fixed_root,path): return {"ok":false,"error":"无法读取本局已确认的图片"}
			var f := FileAccess.open(path,FileAccess.READ)
			if f==null or f.get_length()!=source.size: return {"ok":false,"error":"本局已确认的图片发生变化"}
			var bytes := f.get_buffer(source.size)
			f.close()
			if bytes.size()!=source.size or not cache.store(source.hash,bytes): return {"ok":false,"error":"本局图片与存档不一致"}
		for name in jsons:
			if not cache.store(manifest[name],jsons[name]): return {"ok":false,"error":"无法准备存档里的规则"}
		if not assembler.assemble(target,files,cache): return {"ok":false,"error":assembler.error}
	return {"ok":true,"dir":target,"files":files}
