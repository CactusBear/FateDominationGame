class_name CreateFunc
extends RefCounted

#按「规则操作名 + 参数」新建一个函数对象，不立即执行。
#与读卡同一个工厂（LoadHelper.load_funcs）：只认已注册的操作，来源沿用正在结算的效果；
#因此存档只需记操作名和参数就能重造，不需要保存可执行物。
func exec(func_name:String, parameters:Array = []) -> BaseFunc:
	var effect:BaseEffect = EffectManager.activating_eff
	if effect == null or func_name == "":
		return null
	var produced:Array = LoadHelper.load_funcs([{"func_name": func_name, "parameters": parameters}], effect)
	return produced[0] if produced.size() == 1 else null
