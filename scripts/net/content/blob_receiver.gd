class_name MatchBlobReceiver
extends RefCounted

## expect_blob 只能由本地确认后的清单调用，不能由未认证的分块消息隐式创建。
signal completed(sender: int, key: String)
var cache = preload("res://scripts/net/content/content_cache.gd").new()
var max_pending_bytes: int = 128 * 1024 * 1024
var max_transfers: int = 32
var max_chunk_bytes: int = 64 * 1024
var error: String = ""
var _pending: Dictionary = {}
var _reserved: int = 0
var _published: Dictionary = {}

## 已发布二进制存储（支持立即字节与已校验缓存懒加载），供主机/提供者按需响应分块请求。
func clear_published() -> void:
	_published.clear()

func replace_published(items: Dictionary) -> void:
	_published = items

func publish_bytes(bytes: PackedByteArray) -> String:
	if bytes.is_empty() or bytes.size() > cache.max_file_bytes:
		return ""
	var key: String = cache.digest(bytes)
	_published[key] = bytes.duplicate()
	return key

func publish_verified(key: String, size: int) -> String:
	if size <= 0 or size > cache.max_file_bytes or not cache.has_verified_entry(key, size):
		return ""
	_published[key] = {"lazy": true, "size": size}
	return key

func has_published(key: String) -> bool:
	return _published.has(key)

func published_size(key: String) -> int:
	if not _published.has(key):
		return -1
	var entry = _published[key]
	if entry is PackedByteArray:
		return entry.size()
	return int(entry.get("size", -1)) if entry is Dictionary and entry.get("lazy", false) else -1

func published_bytes(key: String) -> PackedByteArray:
	if not _published.has(key):
		return PackedByteArray()
	var entry = _published[key]
	if entry is PackedByteArray:
		return entry
	if entry is Dictionary and entry.get("lazy", false):
		var loaded: PackedByteArray = cache.fetch(key)
		if loaded.size() == int(entry.get("size", -1)):
			_published[key] = loaded
			return loaded
	return PackedByteArray()

func next_published_chunk(key: String, offset: int) -> Dictionary:
	var bytes: PackedByteArray = published_bytes(key)
	if bytes.is_empty() or offset < 0 or offset >= bytes.size():
		return {}
	var end: int = mini(offset + max_chunk_bytes, bytes.size())
	return {"bytes": bytes.slice(offset, end), "next_offset": end if end < bytes.size() else -1}

## Session 已执行来源/身份门；只返回同步回执，不持有 Session 或回调。
## 字段门槛保持旧客户端语义，内容验证仍唯一复用 accept。
func receive_client(sender: int, message: Dictionary) -> Dictionary:
	if message.get("kind") == "blob_error" and message.get("key") is String:
		cancel_blob(sender, message.key)
		return {"handled": true, "error": "请求的文件不可用"}
	if message.get("kind") == "blob_chunk":
		if message.get("key") is String and message.get("offset") is int and message.get("bytes") is PackedByteArray:
			if not accept(sender, message.key, message.offset, message.bytes):
				return {"handled": true, "error": error}
		return {"handled": true}
	return {"handled": false}

## 主机收客户端分块：来源/成员门由 Session 执行；字段门槛与旧 Session 语义一致，内容验证仍唯一复用 accept。
func receive_provider(sender: int, message: Dictionary) -> Dictionary:
	if message.get("kind") == "provider_blob_error" and message.get("key") is String:
		cancel_blob(sender, message.key)
		return {"handled": true, "error": "提供者的文件不可用"}
	if message.get("kind") == "blob_chunk":
		if message.get("key") is String and message.get("offset") is int and message.get("bytes") is PackedByteArray:
			if not accept(sender, message.key, message.offset, message.bytes):
				return {"handled": true, "error": error}
		return {"handled": true}
	return {"handled": false}

func expect_blob(sender: int, key: String, size: int) -> bool:
	error = ""
	if sender <= 0 or not cache.valid_key(key) or size <= 0 or size > cache.max_file_bytes:
		return _reject("文件声明无效")
	var id := _id(sender, key)
	if _pending.has(id):
		if _pending[id].size != size:
			return _reject("文件声明与在途请求不一致")
		return true
	if _pending.size() >= max_transfers or size > max_pending_bytes - _reserved:
		return _reject("接收预算不足")
	var pinned_path: String = cache.pin(key)
	_pending[id] = {"sender": sender, "size": size, "bytes": PackedByteArray(), "cache": cache, "key": key, "pinned_path": pinned_path, "root": cache.root}
	_reserved += size
	return true

func offset_for(sender: int, key: String) -> int:
	var id := _id(sender, key)
	return _pending[id].bytes.size() if _pending.has(id) else -1

func accept(sender: int, key: String, offset: int, bytes: PackedByteArray) -> bool:
	error = ""
	var id := _id(sender, key)
	if not _pending.has(id):
		return _reject("未批准该来源的文件")
	var transfer: Dictionary = _pending[id]
	if transfer.cache.root != transfer.root:
		_release(id)
		return _reject("接收期间缓存目录已改变")
	if bytes.is_empty() or bytes.size() > max_chunk_bytes or offset != transfer.bytes.size() or bytes.size() > transfer.size - offset:
		# 坏块终止该文件，不让上层继续等待已不可能完成的接收。
		_release(id)
		return _reject("分块长度或偏移无效")
	var buffer: PackedByteArray = transfer.bytes
	buffer.append_array(bytes)
	transfer.bytes = buffer
	if buffer.size() == transfer.size:
		if not transfer.cache.store(key, buffer):
			var reason: String = transfer.cache.error
			_release(id)
			return _reject(reason)
		# 完成回调可取得自己的生命周期引用；提供者掉线不撤销完整副本。
		completed.emit(sender, key)
		# 回调可能取消旧请求并建立同 ID 新请求，不能误释放新请求。
		if _pending.has(id) and is_same(_pending[id], transfer):
			_release(id)
	return true

func cancel_peer(sender: int) -> void:
	for id in _pending.keys():
		if _pending[id].sender == sender:
			_release(id)

func cancel_blob(sender: int, key: String) -> void:
	var id := _id(sender, key)
	if _pending.has(id):
		_release(id)

func pending_bytes() -> int:
	return _reserved

func _release(id: String) -> void:
	if not _pending.has(id):
		return
	var transfer: Dictionary = _pending[id]
	_reserved -= int(transfer.size)
	transfer.cache.unpin(transfer.key, transfer.pinned_path)
	_pending.erase(id)

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for id in _pending.keys():
			_release(id)

static func _id(sender: int, key: String) -> String:
	return str(sender) + ":" + key

func _reject(reason: String) -> bool:
	error = reason
	return false
