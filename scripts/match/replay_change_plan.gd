extends RefCounted

## 将已校验的变化步骤按发生顺序展开成写回条目。
## 不持有规则对象、不按名称或数组位置寻找对象、不执行字段写入。
## 记录器已在"不跨子步/落盘边界的连续段"内合并过同格首旧末新，这里不再按序号合并。
const Recorder = preload("res://scripts/match/change_recorder.gd")

## known_set：见 Recorder.validate_step_records；传了就在调用方持有的已知编号字典上校验并生效（计划成功＝本步出生编号已登记）。
static func build(steps: Array, reverse: bool = false, existing_objects: Array = [], dictionaries: Dictionary = {}, known_set = null) -> Dictionary:
	var validation: Dictionary = Recorder.validate_step_records(steps, existing_objects, dictionaries, known_set)
	if not validation.ok:
		return validation
	var codec = Recorder.Codec.new(dictionaries)
	var entries: Array = []
	for step in steps:
		var result: Dictionary = _collect_step(step, reverse, entries, codec)
		if not result.ok:
			return result
	if reverse:
		entries.reverse()
	return {"ok":true, "reverse":reverse, "entries":entries, "objects":validation.objects, "dictionaries":dictionaries}

static func _collect_step(step: Array, reverse: bool, entries: Array, codec) -> Dictionary:
	for index in range(2, step.size()):
		var entry = step[index]
		var op: int = int(entry[1])
		if op == 3:
			var nested: Dictionary = _collect_step(entry[2], reverse, entries, codec)
			if not nested.ok:
				return nested
			continue
		if op == 1:
			for item in entry.slice(2):
				var declaration: Array = codec.field_declaration(int(item[0]))
				if declaration.is_empty():
					return {"ok":false, "error":"计划含未声明字段: " + str(item[0])}
				entries.append({
					"kind_of_entry": "content" if str(declaration[0]) in ["Array", "Dictionary"] else "field",
					"object":int(entry[0]),
					"field":int(item[0]),
					"field_name":str(declaration[0]) + "." + str(declaration[1]),
					"before":item[2] if reverse else item[1],
					"after":item[1] if reverse else item[2],
					"reverse":reverse})
			continue
		if op == 2:
			var type_name: String = codec.type_name(int(entry[2]))
			# 事实是"增行"：正写追加到日志，倒写收回日志最后一条（D90.19-89）。
			if type_name == Recorder.FACT_TYPE:
				var fact: Dictionary = {}
				for item in entry.slice(3):
					var declaration: Array = codec.field_declaration(int(item[0]))
					if declaration.is_empty():
						return {"ok":false, "error":"计划含未声明字段: " + str(item[0])}
					fact[str(declaration[1])] = item[1]
				entries.append({"kind_of_entry":"retract" if reverse else "fact", "object":int(entry[0]), "type_name":type_name, "fact":fact})
				continue
			var add: Dictionary = {"kind_of_entry":"add" if not reverse else "delete", "object":int(entry[0]),
				"type":int(entry[2]), "type_name":type_name, "fields":entry.slice(3)}
			if reverse:
				add["positions"] = [-1, -1, -1]
			entries.append(add)
			continue
		if op == 0:
			# 撤回步骤里的「事实收回」（D90.19-70）：删事实的条目；正写＝收回日志末尾一条，倒写＝追加回去。
			if codec.type_name(int(entry[2])) == Recorder.FACT_TYPE:
				var gone: Dictionary = {}
				for item in entry.slice(4):
					var gone_declaration: Array = codec.field_declaration(int(item[0]))
					if gone_declaration.is_empty():
						return {"ok":false, "error":"计划含未声明字段: " + str(item[0])}
					gone[str(gone_declaration[1])] = item[1]
				entries.append({"kind_of_entry":"fact" if reverse else "retract", "object":int(entry[0]), "type_name":Recorder.FACT_TYPE, "fact":gone})
				continue
			var remove: Dictionary = {"kind_of_entry":"delete" if not reverse else "add", "object":int(entry[0]),
				"type":int(entry[2]), "type_name":codec.type_name(int(entry[2])),
				"positions":entry[3].duplicate(), "fields":entry.slice(4)}
			if reverse:
				remove.erase("positions")
			entries.append(remove)
			continue
		return {"ok":false, "error":"计划含未知变化操作: " + str(op)}
	return {"ok":true}
