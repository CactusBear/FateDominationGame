class_name EditTotalRounds
extends RefCounted

# 改“总回合数”：设为 set_num（空则沿用当前）再加 vary_num（空则不加）。只改这一个数：
# 不推进回合、不判终局、不夹上下限——到点结束由 GameProgress.start_round 现成判定，
# 规则数字不写死，上限/下限属于规则口径，由调用方（卡牌数据）自己决定。
# 来源：显式 context 优先，缺省只继承已验证的效果函数帧；不是当前局的来源一律拒绝且一行不写。
# 写法与 EditMagic 一致：对已编号的 BaseNumber 原地 set_num，它自带变化上报（撤回只需把数字写回）；
# 不能整值换成新 BaseNumber——新对象没有编号，撤回倒写会报“写回对象引用未绑定”。
func exec(set_num:BaseNumber = null, vary_num:BaseNumber = BaseNumber.new(0), context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return false
	var total:BaseNumber = GameProgress.total_rounds
	if total == null:
		return false
	var target:float = (set_num.number if set_num != null else total.number) + (vary_num.number if vary_num != null else 0)
	if target == total.number:
		return true
	# 数字被声明为不可改时 set_num 会静默不写；不假装成功。
	if not total.can_change:
		return false
	total.set_num(BaseNumber.new(target))
	return true
