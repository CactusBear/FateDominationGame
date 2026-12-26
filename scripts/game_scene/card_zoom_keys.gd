extends RefCounted


static func label() -> String:
	return "Option ⌥" if OS.has_feature("macos") else "Alt"


static func pressed() -> bool:
	return Input.is_key_pressed(KEY_ALT)
