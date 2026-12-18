extends PanelContainer

## 只显示权威出牌预览，不按卡面重新计算威力。
func bind_preview(preview: Dictionary) -> void:
	$Box/Cost.text = "魔力消耗 %s" % BaseNumber.display_text(preview.mana_cost)
	$Box/Remaining.text = "剩余魔力 %s" % BaseNumber.display_text(preview.remaining_magic)
	var total = preview.get("power_breakdown", {}).get("total")
	$Box/Power.visible = total != null
	$Box/Power.text = "" if total == null else "当前威力 %s" % BaseNumber.display_text(total)
