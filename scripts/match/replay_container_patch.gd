extends RefCounted

## 容器内容补丁（D77）：数组内容的「在某位置删掉这些编码、插入这些编码」。
## 位置都相对「应用前」的内容；段按位置递增且互不重叠。不认识编码形状，元素只做相等比较。
## 录制侧产生、读档侧应用与校验，共用这一份，指纹也只在这里算。

## 前后相同返回 []；否则返回一段 [位置, 被删元素们, 插入元素们]（去掉共同前缀、共同后缀后的部分）。
## 被删元素也写进段里：这样补丁可倒着应用（计划层有 reverse 方向），应用时还能逐个核对位置处的内容。
## shortcut: 只产生一段，中间有多处分散改动时整段替换、体积偏大；有数据证明值得时再做多段对齐。
static func diff(old_items: Array, new_items: Array) -> Array:
	var limit: int = mini(old_items.size(), new_items.size())
	var head: int = 0
	while head < limit and old_items[head] == new_items[head]:
		head += 1
	var tail: int = 0
	while tail < limit - head and old_items[old_items.size() - 1 - tail] == new_items[new_items.size() - 1 - tail]:
		tail += 1
	var removed: Array = old_items.slice(head, old_items.size() - tail)
	var inserted: Array = new_items.slice(head, new_items.size() - tail)
	if removed.is_empty() and inserted.is_empty():
		return []
	return [[head, removed, inserted]]

## 位置越界、段倒退/重叠、位置处内容与段里记的被删元素不符都返回 null（调用方具名拒绝）；不修改传入的 items。
static func apply(items: Array, segments: Array):
	var result: Array = []
	var cursor: int = 0
	for segment in segments:
		var position: int = int(segment[0])
		var removed: Array = segment[1]
		if position < cursor or position + removed.size() > items.size():
			return null
		if items.slice(position, position + removed.size()) != removed:
			return null
		result.append_array(items.slice(cursor, position))
		result.append_array(segment[2])
		cursor = position + removed.size()
	result.append_array(items.slice(cursor))
	return result

## 倒着应用用的逆补丁：每段的位置换成「应用后」的位置，被删与插入互换。
static func inverse(segments: Array) -> Array:
	var out: Array = []
	var shift: int = 0
	for segment in segments:
		out.append([int(segment[0]) + shift, segment[2], segment[1]])
		shift += (segment[2] as Array).size() - (segment[1] as Array).size()
	return out

## 只查形状与顺序；位置是否越界要到应用时才知道容器长度。
static func valid(segments) -> bool:
	if not segments is Array or segments.is_empty():
		return false
	var cursor: int = 0
	for segment in segments:
		if not segment is Array or segment.size() != 3 or not segment[0] is int or not segment[1] is Array or not segment[2] is Array:
			return false
		if int(segment[0]) < cursor:
			return false
		if (segment[1] as Array).is_empty() and (segment[2] as Array).is_empty():
			return false
		cursor = int(segment[0]) + (segment[1] as Array).size()
	return true

## 前态指纹：对「应用前」整串内容编码的 SHA-256；两侧都用本函数，保证同内容同指纹。
static func digest(items: Array) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(JSON.stringify(["l", items]).to_utf8_buffer())
	return context.finish().hex_encode()
