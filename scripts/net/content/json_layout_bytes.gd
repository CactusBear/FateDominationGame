extends RefCounted

## 仅去掉 JSON 字符串外的四种空白。保留数字、键顺序及转义的原始字节；
## 调用方必须核对房间的原始摘要，不能把此转换当作 JSON 校验器。
static func compact(bytes:PackedByteArray) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(bytes.size())
	var length := 0
	var quoted := false
	var escaped := false
	for byte in bytes:
		if quoted:
			if escaped: escaped = false
			elif byte == 92: escaped = true
			elif byte == 34: quoted = false
		elif byte == 34: quoted = true
		elif byte == 32 or byte == 9 or byte == 10 or byte == 13: continue
		result[length] = byte
		length += 1
	result.resize(length)
	return result

# Record only punctuation positions that need whitespace. Pre-compute the exact
# output size so an unusually deep file cannot allocate unbounded indentation.
static func match_layout(raw:PackedByteArray, wanted:Dictionary, sizes:Dictionary, limit:int) -> PackedByteArray:
	var data := compact(raw)
	var positions := PackedInt32Array()
	var padding := PackedInt32Array() # -1 = space after colon; otherwise newline + depth
	var depth := 0
	var quoted := false
	var escaped := false
	var lines := 0
	var indents := 0
	var spaces := 0
	var prev := -1
	for i in data.size():
		var b := int(data[i])
		if quoted:
			if escaped: escaped = false
			elif b == 92: escaped = true
			elif b == 34: quoted = false
		else:
			var closing := b == 93 or b == 125
			if closing:
				depth -= 1
				if depth < 0: return PackedByteArray()
			var opened := prev == 91 or prev == 123
			if prev == 58:
				positions.append(i); padding.append(-1); spaces += 1
			elif prev == 44 or (opened and not closing) or (closing and not opened):
				positions.append(i); padding.append(depth); lines += 1; indents += depth
			if b == 91 or b == 123: depth += 1
			elif b == 34: quoted = true
		prev = b
	if quoted or depth != 0: return PackedByteArray()
	for width in [0,1,2,4]: # 0 = compact; 1 = one tab
		for newline:int in [1,2]:
			var base:int = data.size() if width == 0 else data.size() + spaces + lines * newline + indents * width
			var plain := base <= limit and sizes.has(base)
			var terminated := base + newline <= limit and sizes.has(base + newline)
			if not plain and not terminated: continue
			var sample := data.duplicate() if width == 0 else _render(data,positions,padding,width,newline,base)
			if plain and wanted.has(MatchContentCache.digest(sample)): return sample
			if terminated:
				if newline == 2: sample.append(13)
				sample.append(10)
				if wanted.has(MatchContentCache.digest(sample)): return sample
	return PackedByteArray()

static func _render(data:PackedByteArray, positions:PackedInt32Array, padding:PackedInt32Array, width:int, newline:int, length:int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(length)
	var n := 0
	var j := 0
	for i in data.size():
		if j < positions.size() and positions[j] == i:
			var depth := padding[j]
			if depth < 0:
				out[n] = 32; n += 1
			else:
				if newline == 2:
					out[n] = 13; n += 1
				out[n] = 10; n += 1
				for unused in depth * width:
					out[n] = 9 if width == 1 else 32; n += 1
			j += 1
		out[n] = data[i]; n += 1
	return out
