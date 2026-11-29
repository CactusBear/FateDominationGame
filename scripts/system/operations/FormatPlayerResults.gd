class_name FormatPlayerResults
extends RefCounted

func exec(results:Dictionary, names:Array, title:String = "") -> String:
	if results.is_empty():
		return ""
	var lines:Array = [title] if title != "" else []
	for id in results:
		var index:int = int(results[id])
		var label:String = str(names[index]) if index >= 0 and index < names.size() else str(index)
		lines.append("%s：%s" % [EffectManager.player_shown_name(int(id)), label])
	return "\n".join(lines)
