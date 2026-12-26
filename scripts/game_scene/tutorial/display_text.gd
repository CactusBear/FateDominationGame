extends RefCounted

const CjkText = preload("res://scripts/game_scene/v2/cjk_display_text.gd")
const ZoomKeys = preload("res://scripts/game_scene/card_zoom_keys.gd")

static func format(text: String) -> String:
	return CjkText.keep_together(text.replace("{zoom_key}", ZoomKeys.label()))
