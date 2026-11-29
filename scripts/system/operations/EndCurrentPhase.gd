class_name EndCurrentPhase
extends RefCounted

# 结束当前阶段：这张牌「写了结束阶段」时，把它这一根效果整根撤销，然后让阶段结束。
# 本类只做「登记请求」这一件事，自己不推进阶段、不回退：效果正在结算时 GameProgress 不让推进阶段，
# 回退也必须等这一步函数跑完（EffectManager.rollback_root 要求此刻没有执行中的函数），
# 所以登记后由 EffectManager 在这一根的函数全部跑完后整根回退，回退成功后再调用本类打包好的
# 「结束阶段」回调（EffectManager 不认识阶段/回合，只负责按时机调它）。
# 登记只对「登记当下的回合/阶段」有效；换了阶段（比如玩家手动结束了）回调里的核对不通过，直接作废。
# 来源：显式 context 优先，缺省只继承已验证的效果函数帧；不是当前局的来源、或根本不在效果里，一律拒绝且一行不写。
# 没有可退的事务（运行时保护没开、根没有撤回标记）时具名拒绝，什么都不登记。
# 返回 true 只表示「请求已登记」，不表示阶段已经结束。
func exec(context:Variant = null) -> bool:
	context = RegisterObjectEffects.captured_context(context)
	if not RegisterObjectEffects.source_is_current(context):
		return false
	if GameProgress.is_game_over or GameProgress.get_current_phase().is_empty():
		return false
	var after:Callable = Callable(GameProgress, "end_phase_if_current").bind(GameProgress.current_round, GameProgress.current_phase_index, context)
	return EffectManager.request_rollback_after_run("end_current_phase", after, context)
