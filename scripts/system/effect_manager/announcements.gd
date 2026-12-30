extends RefCounted

const RuleDiffFormatter = preload("res://scripts/system/effect_manager/rule_diff_formatter.gd")
const RuntimeState = preload("res://scripts/system/effect_manager/runtime_state.gd")

var rt: RuntimeState = null

func _init(runtime_state: RuntimeState) -> void:
	rt = runtime_state
func latest_allocated_message_serial() -> int:
	return rt.message_serial.latest_allocated_serial()

func pending_announcements_snapshot() -> Dictionary:
	return rt.pending_announcements.duplicate(true)

func push_message(text:String, player_id:int = -1):
	if text == "":
		return
	var record:Dictionary = _new_message_record(text, player_id)
	if not record.is_empty():
		rt.messages.append(record)

func _new_message_record(text:String, player_id:int) -> Dictionary:
	return rt.message_serial.publish(text, player_id)

func pop_messages(player_id:int) -> Array:
	var taken:Array = []
	var left:Array = []
	for msg in rt.messages:
		var pid:int = int(msg.get("player_id", -1))
		if pid == -1 or pid == player_id:
			taken.append(str(msg.get("text", "")))
		else:
			left.append(msg)
	rt.messages = left
	return taken

func return_messages(player_id:int, texts:Array) -> void:
	if texts.is_empty():
		return
	var rebuilt:Array = []
	# 文本接口无法恢复旧身份：归还视作重新发布，仍使用指定收件人。
	for t in texts:
		var text:String = str(t)
		if text == "":
			continue
		var record:Dictionary = _new_message_record(text, player_id)
		if not record.is_empty():
			rebuilt.append(record)
	# 插到队首，按原有顺序继续显示
	for i in range(rebuilt.size() - 1, -1, -1):
		rt.messages.insert(0, rebuilt[i])

func push_effect_result(text:String, player_id:int = -1) -> void:
	if text == "":
		return
	var record:Dictionary = _new_message_record(text, player_id)
	if not record.is_empty():
		rt.effect_results.append(record)

func pop_effect_results(player_id:int) -> Array:
	var taken:Array = []
	var left:Array = []
	for result in rt.effect_results:
		var pid:int = int(result.get("player_id", -1))
		if pid == -1 or pid == player_id:
			taken.append(str(result.get("text", "")))
		else:
			left.append(result)
	rt.effect_results = left
	return taken

func _should_announce_effect_start(effect:BaseEffect) -> bool:
	if effect == null or effect._trigger_player_id < 0:
		return false
	for action in rt.pub["pending_actions"]:
		if str(action.get("time_point", "")) == TimePoints.EFFECT_START:
			return false
	return true

func public_effect_text(effect:BaseEffect) -> String:
	var text:String = str(effect._shown_name)  # 不用 get_shown_name：它在文案为空时退回内部英文名
	#选项类效果（如令咒的三选一）要报出本次实际选中的选项名：效果级文案只是"令咒"这种统称，
	#不报选项玩家无法核对刚才选的哪一项。选项名由数据声明，不按牌名/角色名分支
	var chosen_lines:Array = []
	for idx in effect._chosen_selection.keys():
		if !(idx is int) or idx < 0 or idx >= effect._options.size():
			continue
		#秘密选择：公告不报选了哪一项，整条公告也不发（选没选、选了什么由发起的效果决定是否公开）
		if (effect._options[idx].get("tags", []) as Array).has("secret_choice"):
			return ""
		var opt_name:String = str(effect._options[idx].get("shown_option_name", ""))
		if opt_name != "":
			chosen_lines.append(opt_name)
	return "\n".join(chosen_lines) if not chosen_lines.is_empty() else text

func _announce_effect(effect:BaseEffect, text:String, changes:Array = []) -> void:
	if text == "":
		return
	var actor:String = _effect_actor_name(effect)
	var source:String = _effect_source_name(effect)
	var parts:Array = []
	if actor != "":
		parts.append(actor)
	#御主自身能力中“触发玩家”和“来源对象”可能是同一个名字；此时只显示一次。
	#来源为卡牌、状态或其他对象时仍保留【来源】，玩家才能知道是哪张牌发动。
	var actor_name:String = actor.trim_suffix("：")
	if source != "" and source != actor_name:
		parts.append("【%s】" % source)
	var line:String = text if parts.is_empty() else ("%s%s" % ["".join(parts), text])
	#玩家主动发动的能力使用独立结果队列：确认完成后由专门的“发动结果”弹窗展示，
	#不与下一条能力询问共用或重叠。自动/被动效果仍按时点折叠成普通公告。
	if effect._is_manual:
		var lines:Array = [line]
		# 明细逐条写明"谁／哪个对象／哪个字段／前值 → 后值"：
		# 玩家要能核对这次发动到底影响了谁，而不是只看到一句卡面文案。
		if changes.is_empty():
			lines.append("未产生即时变化")
		else:
			for change in changes:
				lines.append(RuleDiffFormatter.format_rule_change(change))
		push_effect_result("\n".join(lines), -1)
		return
	#同一时点内触发的多条效果折叠成一条推送：战斗结算这类时点会连续触发一批效果，
	#逐条推会把提示刷成一长串、还会互相覆盖。按玩家可见范围分桶累积，
	#等本时点整条管线跑完（run_pipeline 收尾）再合并成一条
	var scope:int = effect._trigger_player_id
	var bucket:Array = rt.pending_announcements.get(scope, [])
	#同一时点里同名效果只报一次（多张同名牌各触发一次时不必重复刷同一行）
	if !bucket.has(line):
		bucket.append(line)
	rt.pending_announcements[scope] = bucket

func _flush_announcements() -> void:
	if rt.pending_announcements.is_empty():
		return
	var pending:Dictionary = rt.pending_announcements.duplicate()
	#先清空再推送：push_message 不会再回头触发效果，但清空在前可避免任何重入重复推
	rt.pending_announcements.clear()
	#效果公布是公开事件：要让人知道"谁因为什么做了什么"，只推给触发者本人等于没公布。
	#每条效果单独成一条通知，由前端摘要栏按批展示与编号，避免多条效果凝缩进同一编号条目
	var all_lines:Array = []
	for scope in pending.keys():
		for line in pending[scope]:
			if not all_lines.has(line):
				all_lines.append(line)
	for line in all_lines:
		push_message(line, -1)

func _effect_actor_name(effect:BaseEffect) -> String:
	var id:int = _effect_fact_actor_id(effect)
	if id < 0 or !GameData.player_data_library.has(id):
		return ""
	var master = GameDataManager.find_player_data(id).get("master")
	if master == null:
		return "玩家 %d：" % id
	var shown:String = str(master.get_shown_name())
	return ("%s：" % shown) if shown != "" else ("玩家 %d：" % id)

func effect_fact_actor_id(effect:BaseEffect) -> int:
	return _effect_fact_actor_id(effect)

func _effect_fact_actor_id(effect:BaseEffect) -> int:
	var owner = effect.from
	if owner is WeakRef:
		owner = owner.get_ref()
	# 场上牌效果借玩家 id 作为结算顺序锚点，该玩家不是发动者；提示只显示真实来源牌。
	if owner is BaseSituation or owner is BaseEvent:
		return -1
	return effect._trigger_player_id

func effect_source_name(effect:BaseEffect) -> String:
	return _effect_source_name(effect)

func _effect_source_name(effect:BaseEffect) -> String:
	var owner = effect.from
	if owner == null:
		return ""
	#from 有两种形态：WeakRef（打断所有权强引用环用）与直接持有对象本身。
	#两种都要兼容——只按 WeakRef 处理会在直接持有对象时报
	#"Nonexistent function 'get_ref' in base 'RefCounted (BaseMaster)'"
	if owner is WeakRef:
		owner = owner.get_ref()
	if owner == null or !owner.has_method("get_shown_name"):
		return ""
	return str(owner.get_shown_name())
