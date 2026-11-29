class_name SkipPhase
extends RefCounted

# 登记“某回合跳过某阶段”：被跳的阶段整个不发生（不开始、不结束、不派发它的时点、不进它的 phase_as 映射），
# 实际跳过由 GameProgress.advance_phase 在推进时按登记表执行。本类只做“登记”这一件事，自己不推进阶段。
# round_num 空＝本回合；只能登记还没到来的阶段：目标回合晚于当前回合，或同回合里排在当前阶段之后。
# 当前阶段、已过去的阶段、已过去的回合、阶段名不在阶段表里、回合号不是整数或小于 1，一律具名拒绝且一行不写。
# 重复登记同一条返回 true、不重复写（幂等）。回合号超过总回合数不拦，登记了也读不到，不加限制。
# 回合边界（current_phase_index == -1）：当前回合所有阶段都排在它之后，可以登记；
# 但回合结束流程已启动之后，本回合的阶段已全部过去，同回合登记被拒。
# 来源：显式 context 优先，缺省只继承已验证的效果函数帧；不是当前局的来源一律拒绝且一行不写。
# 写入整值替换（复制、改副本、再赋值），原地改字典会绕过 setter，变化表和撤回就漏记。
func exec(phase_name:String, round_num:Variant = null, context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return false
	var phase_index:int = _phase_index_of(phase_name)
	if phase_index < 0:
		push_error("skip_phase 被拒绝：阶段名 %s 不在阶段表里" % phase_name)
		return false
	var target_round:int = GameProgress.current_round if round_num == null else -1
	if round_num != null:
		if not round_num is int and not (round_num is float and float(round_num) == floorf(float(round_num))):
			push_error("skip_phase 被拒绝：回合号必须是整数")
			return false
		target_round = int(round_num)
	if target_round < 1:
		push_error("skip_phase 被拒绝：回合号必须不小于 1")
		return false
	if target_round < GameProgress.current_round:
		push_error("skip_phase 被拒绝：第 %d 回合已过去" % target_round)
		return false
	if target_round == GameProgress.current_round and phase_index <= GameProgress.current_phase_index:
		push_error("skip_phase 被拒绝：阶段 %s 是当前阶段或已过去" % phase_name)
		return false
	var table:Dictionary = GameProgress.skipped_phases
	var names:Array = table.get(target_round, [])
	if names.has(phase_name):
		return true
	var updated:Dictionary = table.duplicate()
	var updated_names:Array = names.duplicate()
	updated_names.append(phase_name)
	updated[target_round] = updated_names
	GameProgress.skipped_phases = updated
	return true


func _phase_index_of(phase_name:String) -> int:
	for i in GameProgress.phases.size():
		if str(GameProgress.phases[i].get("name", "")) == phase_name:
			return i
	return -1
