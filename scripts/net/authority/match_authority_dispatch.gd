extends RefCounted

## 仅在同步分派期间给实际录制的操作附上请求坐标，不保留网络身份或请求参数。
static func submit(host, seat:int, sequence:int, kind:String, args:Dictionary) -> bool:
	var dispatcher = preload('res://scripts/match/match_command_dispatcher.gd').new(
		EffectManager.is_card_selection_valid, EffectManager.location_option_origin_allowed)
	var recorder = host.recorder
	if recorder != null:
		recorder.set_meta('command_origin',{'seat':seat,'seq':sequence,'command':kind})
	var result:Dictionary = dispatcher.dispatch(seat,kind,args,host.builder.ids,host._run_command,host._context)
	if recorder != null: recorder.remove_meta('command_origin')
	host._revision += int(result.revision_delta)
	# 执行路径的审计或录制错误优先。
	if host.error.is_empty(): host.error = str(result.reason)
	return bool(result.ok)
