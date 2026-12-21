extends RefCounted

# 取自事件牌 cooperation 和 fate_battle 的右上角。其他战果值沿用卷轴的数字样式。
const ICONS := {
	"2": preload("res://assets/images/game_scene/v2/ui/competition_score_2.png"),
	"3": preload("res://assets/images/game_scene/v2/ui/competition_score_3.png"),
}

static func bind(panel: Panel, value: Variant) -> void:
	panel.visible = value != 0
	var number := panel.get_node("Num") as Label
	var caption := panel.get_node("Lb") as Label
	number.text = BaseNumber.display_text(value)
	var texture: Texture2D = ICONS.get(number.text)
	number.visible = texture == null
	if texture == null:
		panel.remove_theme_stylebox_override("panel")
		caption.position.y = 23
		return
	caption.position.y = 28
	var style := panel.get_theme_stylebox("panel") as StyleBoxTexture
	if style != null and style.texture == texture:
		return
	style = StyleBoxTexture.new()
	style.texture = texture
	style.expand_margin_top = 10
	style.expand_margin_bottom = -10
	panel.add_theme_stylebox_override("panel", style)
