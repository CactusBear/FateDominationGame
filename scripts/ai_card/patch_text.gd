extends RefCounted

## 原文已经过 JSON 解析。按原键顺序同步走访，保留未改值的原始写法和混合缩进。
var _text: String
var _tokens: Array[RegExMatch]
var _index := 0
var _valid := true

func render(text: String, original: Dictionary, card: Dictionary) -> String:
	var parsed := JSON.new()
	if parsed.parse(text) != OK or not parsed.data is Dictionary or not diff(original, parsed.data).is_empty(): return ""
	_text = text
	_index = 0
	_valid = true
	var token := RegEx.create_from_string(r'"(?:[^"\\]|\\.)*"|[^\s,:{}\[\]"]+|[{}\[\]]')
	_tokens = token.search_all(text)
	var result := _visit(parsed.data, card)
	if not _valid or _index != _tokens.size(): return ""
	result = text.left(_tokens.front().get_start()) + result + text.substr(_tokens.back().get_end())
	if parsed.parse(result) != OK or not parsed.data is Dictionary or not diff(card, parsed.data).is_empty(): return ""
	return result

func _visit(before, after) -> String:
	var first := _tokens[_index]
	_index += 1
	if not (before is Dictionary or before is Array):
		return first.get_string() if is_same(before, after) or _equal_number(before, after) else _encode(after)
	var object := before is Dictionary
	var compatible := typeof(before) == typeof(after)
	var keys: Array = before.keys() if object else range(before.size())
	var parts := PackedStringArray()
	var leading := ""
	var colon := ":"
	var end := first.get_end()
	for key in keys:
		var start := _tokens[_index].get_start()
		if end == first.get_end(): leading = _text.substr(end, start - end)
		if object:
			var name := _tokens[_index]
			_index += 1
			if JSON.parse_string(name.get_string()) != key:
				_valid = false
				return ""
			colon = _text.substr(name.get_end(), _tokens[_index].get_start() - name.get_end())
		var keep: bool = compatible and (after.has(key) if object else key < after.size())
		var field := _text.substr(start, _tokens[_index].get_start() - start)
		var value := _visit(before[key], after[key] if keep else before[key])
		if not _valid: return ""
		if keep:
			var gap := leading if parts.is_empty() else _text.substr(end, start - end)
			parts.append(gap + field + value)
		end = _tokens[_index - 1].get_end()
	var last := _tokens[_index]
	_index += 1
	if last.get_string() != ("}" if object else "]"):
		_valid = false
		return ""
	if not compatible: return _encode(after)
	var remaining: Array = after.keys() if object else range(before.size(), after.size())
	for key in remaining:
		if object and before.has(key): continue
		var field := _encode(key) + colon if object else ""
		parts.append(("" if parts.is_empty() else ",") + leading + field + _encode(after[key]))
	var tail := _text.substr(end, last.get_end() - end)
	if parts.is_empty(): tail = tail.replace(",", "")
	return first.get_string() + "".join(parts) + tail

func _equal_number(a, b) -> bool:
	return (a is int or a is float) and (b is int or b is float) and a == b

func _encode(value) -> String:
	return JSON.stringify(value, "", false, true)

## 原生 JSON 读回的数字是浮点数，逐字段比较以免把整数当成变更。
static func diff(before: Dictionary, after: Dictionary, path: Array = []) -> Array:
	var out := []
	for key in before.merged(after):
		var child: Array = key if key is Array else path + [key]
		var op := "add" if not before.has(key) else ("remove" if not after.has(key) else "replace")
		if op == "replace" and before[key] is Dictionary and after[key] is Dictionary:
			out.append_array(diff(before[key], after[key], child))
		elif op == "replace" and before[key] is Array and after[key] is Array:
			out.append_array(diff(_indices(before[key]), _indices(after[key]), child))
		elif op != "replace" or before[key] != after[key]:
			out.append({"op":op, "path":child, "before":before.get(key), "after":after.get(key)})
	return out

static func _indices(items: Array) -> Dictionary:
	var indexed := {}
	for i in items.size(): indexed[i] = items[i]
	return indexed
