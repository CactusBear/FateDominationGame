extends RefCounted
## 同一棋盘的战报与战果动画共享字体和圆形遮罩。
var _fonts := {}
var _mask: ShaderMaterial

func font(bold: bool) -> Font:
	if not _fonts.has(bold):
		var face := SystemFont.new()
		face.font_names = PackedStringArray(["Noto Serif SC", "Source Han Serif SC", "SimSun", "Songti SC", "PingFang SC"])
		if bold:
			face.font_weight = 700
		_fonts[bold] = face
	return _fonts[bold]

func avatar_mask() -> ShaderMaterial:
	if _mask == null:
		_mask = ShaderMaterial.new()
		_mask.shader = load("res://assets/shaders/ui_mask.gdshader")
		_mask.set_shader_parameter("shape", 1)
		_mask.set_shader_parameter("softness", 0.02)
	return _mask
