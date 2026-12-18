class_name FormatResourceChange
extends RefCounted

## 只格式化单笔资源变化，收件人由 show_message 指定。
func exec(label:String, delta, player_id:int = -1, source:String = "") -> String:
	if delta is BaseNumber:
		delta = delta.number
	if not (delta is int or delta is float) or delta == 0:
		return ""
	var actor := EffectManager.player_shown_name(EffectManager.resolve_player_id(player_id))
	var prefix := "【%s】" % source if not source.is_empty() else ""
	return "%s：%s%s %s%s" % [actor, prefix, label, "+" if delta > 0 else "", BaseNumber.display_text(delta)]
