extends RefCounted

## 可发动效果的「该问哪条」队列：纯数据，不碰节点、不发命令、不判规则。
##
## 调用方在视图更新后给出可提醒的效果和去重场景
## （回合/阶段/玩家等任意可序列化的值），本类决定下一条该问谁，并记住哪些已经问过。
## 同一个场景下，一个效果只问一次（选了「稍后」不再追问）；场景一变（换回合、换阶段）已问过的记录自动作废，
## 令咒这类「每回合都要用」的效果下个场景会再次被问到。
##
## 「必须先问的」（required）与普通效果分开记账：点结束阶段时，被结束条件指名要求、
## 且此刻仍可发动的效果，即使已经问过（选了稍后）也要再被问一次——这是 pending_for_end。

var _scene_key: Variant = null
var _asked: Dictionary = {}

func candidates(effects: Array, direct: Array) -> Array:
	var result: Array = []
	for effect in effects:
		var id := _id_of(effect)
		if id <= 0:
			continue
		var policy: String = effect.get("activation_prompt", "auto")
		if policy == "always" or (policy != "never" and not direct.has(id)):
			result.append(effect)
	return result


## 场景换了就清空已问记录。返回是否发生了清空
func sync_scene(scene_key: Variant) -> bool:
	if _scene_key == scene_key:
		return false
	_scene_key = scene_key
	_asked.clear()
	return true


## 下一条该问的效果编号；没有返回 0。effects 每项是 {"id": int, "required": bool}。
## 已问过的跳过；required 的排在普通的前面（先问必须做的）
func next_to_ask(effects: Array) -> int:
	var fallback: int = 0
	for effect in effects:
		var id: int = _id_of(effect)
		if id <= 0 or _asked.has(id):
			continue
		if _is_required(effect):
			return id
		if fallback == 0:
			fallback = id
	return fallback


## 记下「这条已经问过」（无论选了发动还是稍后）
func mark_asked(effect_id: int) -> void:
	if effect_id > 0:
		_asked[effect_id] = true


## 点结束阶段时该再问的：此刻可发动且被结束条件指名要求的第一条（不管问没问过）；没有返回 0
func required_for_end(effects: Array) -> int:
	for effect in effects:
		var id: int = _id_of(effect)
		if id > 0 and _is_required(effect):
			return id
	return 0


func has_asked(effect_id: int) -> bool:
	return _asked.has(effect_id)


func asked_count() -> int:
	return _asked.size()


func _id_of(effect: Variant) -> int:
	if not effect is Dictionary:
		return 0
	var id: Variant = effect.get("id", 0)
	return id if id is int else 0


## required 只认布尔 true；字符串/数字等其他类型一律不算（不能用 == 比较：类型不同 Godot 会直接报脚本错误）
func _is_required(effect: Variant) -> bool:
	if not effect is Dictionary:
		return false
	var flag: Variant = effect.get("required", false)
	return flag is bool and flag
