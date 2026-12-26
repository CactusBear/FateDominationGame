extends RefCounted

## 多人局的公共日志与卡牌视图随回合增长。先压缩整份快照，减少可靠通道上的 UDP 分片。
const MARKER := "_fate_match_view_v1"
const MIN_BYTES := 16 * 1024

static func encode(raw: PackedByteArray) -> PackedByteArray:
	if raw.size() < MIN_BYTES: return raw
	var packed := raw.compress(FileAccess.COMPRESSION_DEFLATE)
	if packed.is_empty(): return raw
	var frame := var_to_bytes({MARKER: packed, "length":raw.size()})
	return frame if frame.size() < raw.size() else raw

static func decode(frame: Dictionary, budget: int) -> Dictionary:
	if frame.size() != 2 or not frame.get(MARKER) is PackedByteArray or not frame.get("length") is int: return {}
	var length: int = frame.length
	var compressed: PackedByteArray = frame[MARKER]
	if length < MIN_BYTES or length > budget or compressed.is_empty() or compressed.size() >= length: return {}
	var raw := compressed.decompress_dynamic(length, FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != length: return {}
	var view = bytes_to_var(raw)
	if not view is Dictionary or view.has(MARKER) or view.get("kind") != "match_view": return {}
	return view
