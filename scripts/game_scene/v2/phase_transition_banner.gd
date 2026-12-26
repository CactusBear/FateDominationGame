extends RefCounted
## 阶段切换全幅横贯演出控制器（纯视觉层，不接触规则状态，mouse_filter 全忽略）。
## 解决原阶段提示仅浮现无底透明小字且转瞬即逝的问题：
## - 依据当前阶段与是否高潮回合动态配色（不写死阶段列表，未知阶段自动走暖金回退）。
## - 中央横贯深色丝带展开 + 双层金/主题色流光边框 + 扫光高光带 + 中文大标题 + 英文副标与回合标。
## - 同步激发顶栏当前激活阶段标签（PhaseOn）的呼吸放大闪烁，建立视觉焦点联动。

const FADE_IN := 0.45
const HOLD := 1.45
const FADE_OUT := 0.45
const ENTER_TOTAL := FADE_IN * 1.25 + 0.08
const SHEEN_DELAY := 0.22
const SHEEN_SWEEP := 0.95
const SHEEN_FADE_IN := 0.20
const SHEEN_FADE_OUT := 0.24
const BAND_HEIGHT := 156.0
const CANVAS_LAYER := 100

const PHASE_PALETTES := {
	"prepare": {
		"en": "PREPARATION PHASE",
		"accent": Color(0.95, 0.80, 0.42, 1.0),
		"glow": Color(0.96, 0.78, 0.34, 0.42),
		"band": Color(0.05, 0.06, 0.11, 0.86),
	},
	"outpost": {
		"en": "OUTPOST PHASE",
		"accent": Color(0.42, 0.84, 1.0, 1.0),
		"glow": Color(0.28, 0.72, 0.98, 0.42),
		"band": Color(0.04, 0.08, 0.13, 0.86),
	},
	"action": {
		"en": "ACTION PHASE",
		"accent": Color(0.98, 0.68, 0.32, 1.0),
		"glow": Color(0.96, 0.56, 0.20, 0.44),
		"band": Color(0.09, 0.06, 0.05, 0.86),
	},
	"battle": {
		"en": "BATTLE PHASE",
		"accent": Color(0.98, 0.36, 0.34, 1.0),
		"glow": Color(0.92, 0.22, 0.22, 0.50),
		"band": Color(0.11, 0.03, 0.05, 0.88),
	},
}

const DEFAULT_PALETTE := {
	"en": "PHASE TRANSITION",
	"accent": Color(0.96, 0.82, 0.46, 1.0),
	"glow": Color(0.94, 0.76, 0.36, 0.40),
	"band": Color(0.05, 0.06, 0.10, 0.86),
}

var _root: Control = null
var _dim: ColorRect = null
var _band: Panel = null
var _top_line: ColorRect = null
var _bottom_line: ColorRect = null
var _sheen: TextureRect = null
var _round_label: Label = null
var _title_label: Label = null
var _sub_label: Label = null
var _left_wing: ColorRect = null
var _right_wing: ColorRect = null
var _tween: Tween = null
var _sheen_tween: Tween = null


static func total_duration() -> float:
	return ENTER_TOTAL + HOLD + FADE_OUT


func is_visible() -> bool:
	return _root != null and is_instance_valid(_root) and _root.visible


func stop() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
	if _sheen_tween != null and _sheen_tween.is_valid():
		_sheen_tween.kill()
	_sheen_tween = null
	if _root != null and is_instance_valid(_root):
		_root.visible = false


func play(board: Control, phase_key: String, phase_cn: String, round_num: int, is_climax: bool, completed: Callable = Callable()) -> void:
	if board == null or not is_instance_valid(board) or phase_key.is_empty():
		return
	_ensure_nodes(board)
	stop()

	var palette: Dictionary = PHASE_PALETTES.get(phase_key, DEFAULT_PALETTE)
	var accent: Color = palette.get("accent", DEFAULT_PALETTE.accent)
	var glow: Color = palette.get("glow", DEFAULT_PALETTE.glow)
	var band_col: Color = palette.get("band", DEFAULT_PALETTE.band)
	var en_sub: String = str(palette.get("en", phase_key.to_upper()))

	var sb := StyleBoxFlat.new()
	sb.bg_color = band_col
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.35)
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.65)
	sb.shadow_size = 28
	_band.add_theme_stylebox_override("panel", sb)

	_top_line.color = accent
	_bottom_line.color = accent
	_left_wing.color = Color(accent.r, accent.g, accent.b, 0.92)
	_right_wing.color = Color(accent.r, accent.g, accent.b, 0.92)
	_sheen.modulate = Color(glow.r, glow.g, glow.b, 0.0)

	var round_prefix := ""
	if round_num > 0:
		round_prefix = "第 %d 回合 · 高潮之夜" % round_num if is_climax else "第 %d 回合" % round_num
	_round_label.text = round_prefix
	_round_label.visible = not round_prefix.is_empty()
	_round_label.add_theme_color_override("font_color", Color(accent.r, accent.g, accent.b, 0.96))

	_title_label.text = "%s阶段" % phase_cn
	_title_label.add_theme_color_override("font_color", Color(0.99, 0.96, 0.88, 1.0))
	_title_label.add_theme_color_override("font_outline_color", Color(accent.r * 0.45, accent.g * 0.25, accent.b * 0.18, 1.0))
	_sub_label.text = en_sub
	_sub_label.add_theme_color_override("font_color", Color(accent.r, accent.g, accent.b, 0.92))

	_layout(board)
	_root.visible = true
	_root.modulate.a = 1.0
	_dim.modulate.a = 0.0
	_band.scale = Vector2(1.0, 0.08)
	_band.modulate.a = 0.0
	_top_line.scale.x = 0.0
	_bottom_line.scale.x = 0.0
	_left_wing.scale.x = 0.0
	_right_wing.scale.x = 0.0
	_title_label.scale = Vector2(1.24, 1.24)
	_title_label.modulate.a = 0.0
	_sub_label.modulate.a = 0.0
	_round_label.modulate.a = 0.0
	_sheen.modulate.a = 0.0
	_sheen.position.x = -380.0

	_pulse_top_phase_tag(board, accent)

	var board_w := maxf(640.0, board.size.x)
	# Godot Tween.chain() 会串行衔接下一段（在前面所有并行子项结束后执行）；
	# 此前 set_parallel(false) 只影响之后的 tweener，导致 tween_interval(HOLD) 与入场段同时开跑，HOLD 被吞掉大半！
	_tween = _root.create_tween()
	_tween.set_parallel(true)
	_tween.tween_property(_dim, "modulate:a", 1.0, FADE_IN).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_band, "modulate:a", 1.0, FADE_IN * 0.85).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_band, "scale:y", 1.0, FADE_IN).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_top_line, "scale:x", 1.0, FADE_IN * 1.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_bottom_line, "scale:x", 1.0, FADE_IN * 1.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_left_wing, "scale:x", 1.0, FADE_IN * 1.2).set_delay(0.08).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_right_wing, "scale:x", 1.0, FADE_IN * 1.2).set_delay(0.08).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_title_label, "modulate:a", 1.0, FADE_IN * 0.9).set_delay(0.08)
	_tween.tween_property(_title_label, "scale", Vector2.ONE, FADE_IN * 1.15).set_delay(0.06).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_round_label, "modulate:a", 1.0, FADE_IN).set_delay(0.12)
	_tween.tween_property(_sub_label, "modulate:a", 1.0, FADE_IN).set_delay(0.16)
	# 单独启动流光扫过 Tween，避免并行块中的回调推迟主序列时间线
	_sheen_tween = _sheen.create_tween()
	_sheen_tween.tween_property(_sheen, "modulate:a", 0.55, SHEEN_FADE_IN).set_delay(SHEEN_DELAY)
	_sheen_tween.parallel().tween_property(_sheen, "position:x", board_w + 180.0, SHEEN_SWEEP).set_delay(SHEEN_DELAY).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_sheen_tween.tween_property(_sheen, "modulate:a", 0.0, SHEEN_FADE_OUT)

	# 必须调用 chain() 才能等入场全部完成后再开始停留计时
	_tween.chain()
	_tween.tween_interval(HOLD)

	_tween.chain()
	_tween.tween_property(_dim, "modulate:a", 0.0, FADE_OUT).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.parallel().tween_property(_band, "scale:y", 0.06, FADE_OUT).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.parallel().tween_property(_band, "modulate:a", 0.0, FADE_OUT).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.parallel().tween_property(_title_label, "scale", Vector2(1.08, 1.08), FADE_OUT)
	_tween.chain()
	_tween.tween_callback(func() -> void:
		if _root != null and is_instance_valid(_root):
			_root.visible = false
		if completed.is_valid():
			completed.call()
	)


func _ensure_nodes(board: Control) -> void:
	if _root != null and is_instance_valid(_root):
		return
	var cn_font: Font = null
	var banner_text := board.get_node_or_null("Banner/Text") as Label
	if banner_text != null:
		cn_font = banner_text.get_theme_font("font")

	var layer := CanvasLayer.new()
	layer.name = "PhaseBannerLayer"
	layer.layer = CANVAS_LAYER
	board.add_child(layer)
	_root = Control.new()
	_root.name = "PhaseBanner"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.visible = false
	layer.add_child(_root)

	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim.color = Color(0.01, 0.015, 0.03, 0.24)
	_root.add_child(_dim)

	_band = Panel.new()
	_band.name = "Band"
	_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.clip_contents = false
	_root.add_child(_band)

	# 单独用裁切容器装扫光带，避免 clip_contents 干扰 _band 自身外框阴影或缩放文字裁切
	var sheen_clip := Control.new()
	sheen_clip.name = "SheenClip"
	sheen_clip.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheen_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheen_clip.clip_contents = true
	_band.add_child(sheen_clip)

	# 水平柔光渐变贴图：透明 → 中间亮 → 透明，避免生硬色块边缘
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.35, 0.5, 0.65, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 0.0),
		Color(1.0, 1.0, 1.0, 0.42),
		Color(1.0, 1.0, 1.0, 0.95),
		Color(1.0, 1.0, 1.0, 0.42),
		Color(1.0, 1.0, 1.0, 0.0),
	])
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.width = 256
	grad_tex.height = 4
	grad_tex.fill_from = Vector2(0.0, 0.5)
	grad_tex.fill_to = Vector2(1.0, 0.5)

	_sheen = TextureRect.new()
	_sheen.name = "Sheen"
	_sheen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sheen.texture = grad_tex
	_sheen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_sheen.stretch_mode = TextureRect.STRETCH_SCALE
	_sheen.size = Vector2(360.0, BAND_HEIGHT * 1.6)
	_sheen.position = Vector2(-380.0, -36.0)
	_sheen.rotation = deg_to_rad(14.0)
	sheen_clip.add_child(_sheen)

	_top_line = ColorRect.new()
	_top_line.name = "TopLine"
	_top_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.add_child(_top_line)

	_bottom_line = ColorRect.new()
	_bottom_line.name = "BottomLine"
	_bottom_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.add_child(_bottom_line)

	_left_wing = ColorRect.new()
	_left_wing.name = "LeftWing"
	_left_wing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.add_child(_left_wing)

	_right_wing = ColorRect.new()
	_right_wing.name = "RightWing"
	_right_wing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.add_child(_right_wing)

	_round_label = Label.new()
	_round_label.name = "RoundTag"
	_round_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_round_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_round_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if cn_font != null:
		_round_label.add_theme_font_override("font", cn_font)
	_round_label.add_theme_font_size_override("font_size", 16)
	_round_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.90))
	_round_label.add_theme_constant_override("outline_size", 4)
	_band.add_child(_round_label)

	_title_label = Label.new()
	_title_label.name = "Title"
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if cn_font != null:
		_title_label.add_theme_font_override("font", cn_font)
	_title_label.add_theme_font_size_override("font_size", 52)
	_title_label.add_theme_constant_override("outline_size", 10)
	_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.72))
	_title_label.add_theme_constant_override("shadow_offset_x", 0)
	_title_label.add_theme_constant_override("shadow_offset_y", 4)
	_band.add_child(_title_label)

	_sub_label = Label.new()
	_sub_label.name = "Sub"
	_sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sub_label.add_theme_font_size_override("font_size", 13)
	_sub_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.90))
	_sub_label.add_theme_constant_override("outline_size", 3)
	_band.add_child(_sub_label)


func _layout(board: Control) -> void:
	var w := maxf(640.0, board.size.x)
	var h := maxf(480.0, board.size.y)
	var band_y := h * 0.43 - BAND_HEIGHT * 0.5
	_band.position = Vector2(0.0, band_y)
	_band.size = Vector2(w, BAND_HEIGHT)
	_band.pivot_offset = Vector2(w * 0.5, BAND_HEIGHT * 0.5)

	_top_line.position = Vector2(0.0, 0.0)
	_top_line.size = Vector2(w, 3.0)
	_top_line.pivot_offset = Vector2(w * 0.5, 1.5)

	_bottom_line.position = Vector2(0.0, BAND_HEIGHT - 3.0)
	_bottom_line.size = Vector2(w, 3.0)
	_bottom_line.pivot_offset = Vector2(w * 0.5, 1.5)

	var center_w := minf(440.0, w * 0.44)
	var cx := w * 0.5
	var wing_w := clampf((w - center_w) * 0.34, 80.0, 260.0)
	_left_wing.size = Vector2(wing_w, 2.0)
	_left_wing.position = Vector2(cx - center_w * 0.5 - wing_w - 14.0, BAND_HEIGHT * 0.52)
	_left_wing.pivot_offset = Vector2(wing_w, 1.0)

	_right_wing.size = Vector2(wing_w, 2.0)
	_right_wing.position = Vector2(cx + center_w * 0.5 + 14.0, BAND_HEIGHT * 0.52)
	_right_wing.pivot_offset = Vector2(0.0, 1.0)

	_round_label.position = Vector2(cx - 260.0, 12.0)
	_round_label.size = Vector2(520.0, 24.0)
	_round_label.z_index = 3

	_title_label.position = Vector2(cx - 280.0, 38.0)
	_title_label.size = Vector2(560.0, 74.0)
	_title_label.pivot_offset = _title_label.size * 0.5
	_title_label.z_index = 3

	_sub_label.position = Vector2(cx - 260.0, 114.0)
	_sub_label.size = Vector2(520.0, 24.0)
	_sub_label.z_index = 3


func _pulse_top_phase_tag(board: Control, accent: Color) -> void:
	var phases := board.get_node_or_null("Top/Center/Phases") as Control
	if phases == null:
		return
	for child in phases.get_children():
		if not (child is Control):
			continue
		var ctrl := child as Control
		if str(ctrl.theme_type_variation) == "PhaseOn" or str(ctrl.name).begins_with("PhaseOn"):
			ctrl.pivot_offset = ctrl.size * 0.5
			var tw := ctrl.create_tween()
			tw.tween_property(ctrl, "scale", Vector2(1.22, 1.22), 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(ctrl, "modulate", Color(1.0 + accent.r * 0.25, 1.0 + accent.g * 0.25, 1.0 + accent.b * 0.25, 1.0), 0.26)
			tw.tween_property(ctrl, "scale", Vector2.ONE, 0.48).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(ctrl, "modulate", Color.WHITE, 0.48)
			break
