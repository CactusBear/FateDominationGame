extends RefCounted
## 令咒演出的纯绘制视觉层（背景暗幕/暗角、电影黑边、冲击波、速度线、火花余烬、主卡铭框与底部标题条）。
## 与 command_spell_anim.gd 的状态机与音效调度解耦，便于独立调整视觉审美与复用到演示场景。

const SerifCN := preload("res://assets/fonts/battle_cn_serif.tres")
const SerifEN := preload("res://assets/fonts/Cinzel-Bold.ttf")

const COL_CRIMSON := Color("ff243b")
const COL_EMBER := Color("ff6e3a")
const COL_GOLD := Color("ffd485")
const COL_IVORY := Color("fff4dc")
const COL_DARK_WINE := Color(0.04, 0.004, 0.016, 1.0)


## 轻量自动识别任意自制/官方令咒卡图特征（不依赖额外 JSON 字段）：
## bg_mode: 0=暗底任意色纹章（自动检出是否有底部说明框）, 1=透明底PNG, 2=亮底/满版插画
static func inspect_card_face(tex: Texture2D) -> Dictionary:
	var fallback := {"bg_mode": 0, "emblem_cut_y": 0.72, "tint": COL_CRIMSON, "hot_tint": COL_GOLD}
	if tex == null:
		return fallback
	var img := tex.get_image()
	if img == null or img.is_empty():
		return fallback
	if img.is_compressed():
		var work := img.duplicate() as Image
		if work == null or work.decompress() != OK:
			return fallback
		img = work
	# 缩到 48×64 采样，兼顾精度与极低开销（单张 < 0.1ms）
	if img.get_width() > 48 or img.get_height() > 64:
		img = img.duplicate() as Image
		img.resize(48, 64, Image.INTERPOLATE_BILINEAR)
	var w := img.get_width()
	var h := img.get_height()
	if w < 4 or h < 4:
		return fallback

	# 1. 检测透明底 PNG（统计四边边缘透明像素占比）
	var edge_total := 0
	var edge_clear := 0
	for x in w:
		for y in [0, 1, h - 2, h - 1]:
			edge_total += 1
			if img.get_pixel(x, y).a < 0.15:
				edge_clear += 1
	for y in range(2, h - 2):
		for x in [0, 1, w - 2, w - 1]:
			edge_total += 1
			if img.get_pixel(x, y).a < 0.15:
				edge_clear += 1
	if edge_total > 0 and float(edge_clear) / float(edge_total) >= 0.45:
		var t_col := _sample_dominant_tint(img, 0, h, true)
		return {"bg_mode": 1, "emblem_cut_y": 1.0, "tint": t_col, "hot_tint": t_col.lerp(COL_IVORY, 0.72)}

	# 2. 检测上半区是否为暗底（统计左右外缘与顶边）
	var bg_total := 0
	var bg_dark := 0
	var bg_sum := 0.0
	var upper_h := maxi(4, int(round(h * 0.58)))
	for y in upper_h:
		for x in w:
			var is_margin := (x < maxi(2, int(w * 0.12)) or x >= w - maxi(2, int(w * 0.12)) or y < maxi(2, int(h * 0.08)))
			if not is_margin:
				continue
			var c := img.get_pixel(x, y)
			var mx := maxf(c.r, maxf(c.g, c.b))
			bg_total += 1
			bg_sum += mx
			if mx < 0.18:
				bg_dark += 1
	var dark_ratio := float(bg_dark) / float(maxi(bg_total, 1))
	var avg_bg := bg_sum / float(maxi(bg_total, 1))
	if avg_bg >= 0.18 or dark_ratio < 0.68:
		# 亮底 / 满版彩色插画：不硬抠底、不裁切
		var card_tint := _sample_dominant_tint(img, 0, h, false)
		return {"bg_mode": 2, "emblem_cut_y": 1.0, "tint": card_tint, "hot_tint": card_tint.lerp(COL_GOLD, 0.60)}

	# 3. 暗底卡图：自动扫描底部是否存在满宽说明框（连续 2 行横向填充 >= 62%）
	var cut_y := 0.98
	var x0 := maxi(1, int(round(w * 0.06)))
	var x1 := mini(w - 1, int(round(w * 0.94)))
	var span_w := maxi(1, x1 - x0)
	var run := 0
	var box_y := -1
	for y in range(int(round(h * 0.55)), int(round(h * 0.92))):
		var lit := 0
		for x in range(x0, x1):
			var c := img.get_pixel(x, y)
			if maxf(c.r, maxf(c.g, c.b)) > 0.14:
				lit += 1
		if float(lit) / float(span_w) >= 0.62:
			run += 1
			if run >= 2:
				box_y = y - 1
				break
		else:
			run = 0
	if box_y >= 0:
		var top_y := box_y
		var scan_min := maxi(int(round(h * 0.52)), box_y - int(round(h * 0.12)))
		# 若说明框正上方紧贴标题凸耳（如左侧蓝底「令咒」标签），自动一并上推裁切线
		for y in range(box_y - 1, scan_min - 1, -1):
			var tab_lit := 0
			for x in range(x0, x1):
				var c := img.get_pixel(x, y)
				if c.b > c.r + 0.12 and c.b > 0.18:
					tab_lit += 1
			if float(tab_lit) / float(span_w) >= 0.25:
				top_y = y
			else:
				break
		cut_y = clampf(float(top_y - 1) / float(h), 0.55, 0.98)
	var em_tint := _sample_dominant_tint(img, 0, maxi(4, int(round(h * cut_y))), false)
	return {"bg_mode": 0, "emblem_cut_y": cut_y, "tint": em_tint, "hot_tint": em_tint.lerp(COL_IVORY, 0.72)}


static func _sample_dominant_tint(img: Image, y0: int, y1: int, alpha_only: bool) -> Color:
	var w := img.get_width()
	var r_sum := 0.0
	var g_sum := 0.0
	var b_sum := 0.0
	var w_sum := 0.0
	for y in range(y0, y1):
		for x in w:
			var c := img.get_pixel(x, y)
			if alpha_only and c.a < 0.25:
				continue
			var mx := maxf(c.r, maxf(c.g, c.b))
			var sat := mx - minf(c.r, minf(c.g, c.b))
			if not alpha_only and mx < 0.22:
				continue
			var weight := (0.2 + sat * 1.8) * (c.a if alpha_only else mx)
			if weight <= 0.05:
				continue
			r_sum += c.r * weight
			g_sum += c.g * weight
			b_sum += c.b * weight
			w_sum += weight
	if w_sum <= 0.001:
		return COL_CRIMSON
	var avg := Color(r_sum / w_sum, g_sum / w_sum, b_sum / w_sum, 1.0)
	# 提亮保持鲜艳主色（避免暗色或偏黑透明 PNG 染黑特效）
	if avg.v < 0.65:
		avg = Color.from_hsv(avg.h, clampf(avg.s * 1.05, 0.25, 0.95), 0.96, 1.0)
	return avg
class BaseLayer extends Control:
	func _draw_tapered_beam(center_pt: Vector2, angle: float, half_len: float, outer_hw: float, inner_hw: float, outer_col: Color, core_col: Color, alpha: float) -> void:
		if alpha <= 0.001:
			return
		var dv := Vector2(cos(angle), sin(angle))
		var nv := Vector2(-dv.y, dv.x)
		var tip_l := center_pt - dv * half_len
		var tip_r := center_pt + dv * half_len
		draw_colored_polygon(
			PackedVector2Array([tip_l, center_pt + nv * outer_hw, tip_r, center_pt - nv * outer_hw]),
			Color(outer_col, 0.55 * alpha)
		)
		draw_colored_polygon(
			PackedVector2Array([tip_l * 0.92 + center_pt * 0.08, center_pt + nv * inner_hw, tip_r * 0.92 + center_pt * 0.08, center_pt - nv * inner_hw]),
			Color(core_col, 0.95 * alpha)
		)


class Backdrop extends BaseLayer:
	var progress: float = 0.0
	var burst_energy: float = 0.0
	var center: Vector2 = Vector2.ZERO
	var radius: float = 200.0
	var alpha_env: float = 0.0

	func _draw() -> void:
		if alpha_env <= 0.001:
			return
		# 压暗幕布（比原版更深邃，让绯红与炽金跳出）
		draw_rect(Rect2(Vector2.ZERO, size), Color(COL_DARK_WINE.r, COL_DARK_WINE.g, COL_DARK_WINE.b, 0.84 * alpha_env))
		# 中心绯红能量光井（多层半透同心椭圆近似径向辉光）
		var glow_r := radius * (1.65 + burst_energy * 0.75)
		for i in 10:
			var f := 1.0 - float(i) / 10.0
			var c_col := COL_CRIMSON.lerp(COL_GOLD, pow(1.0 - f, 2.2) * (0.35 + burst_energy * 0.45))
			var a := (0.036 + burst_energy * 0.048) * alpha_env * (1.0 - f * 0.35)
			draw_circle(center, glow_r * f, Color(c_col, a))
		# 蓄势斜向光斩放在背景层，从主卡身后劈过，不给卡面打叉
		if progress < 0.27:
			var charge := 1.0 - smoothstep(0.0, 0.22, progress)
			var slash_a := smoothstep(0.0, 0.07, progress) * (1.0 - smoothstep(0.18, 0.27, progress))
			var half_len := size.x * 0.56
			for dir_y: float in [-1.0, 1.0]:
				var angle: float = 0.21 * dir_y
				var shift := Vector2(0.0, dir_y * charge * radius * 0.28)
				_draw_tapered_beam(center + shift, angle, half_len, 11.0, 2.6, COL_CRIMSON, COL_GOLD, slash_a * 0.85)
		# 边缘暗角压迫感（平滑透明渐变，无硬接缝）
		var vignette := 0.56 * alpha_env
		var top_h := size.y * 0.30
		var side_w := size.x * 0.22
		var c_clear := Color(0.01, 0.0, 0.008, 0.0)
		var c_top := Color(0.01, 0.0, 0.008, vignette * 0.68)
		var c_bot := Color(0.01, 0.0, 0.008, vignette * 0.74)
		var c_side := Color(0.01, 0.0, 0.008, vignette * 0.42)
		draw_polygon(
			PackedVector2Array([Vector2(0, 0), Vector2(size.x, 0), Vector2(size.x, top_h), Vector2(0, top_h)]),
			PackedColorArray([c_top, c_top, c_clear, c_clear])
		)
		draw_polygon(
			PackedVector2Array([Vector2(0, size.y - top_h), Vector2(size.x, size.y - top_h), Vector2(size.x, size.y), Vector2(0, size.y)]),
			PackedColorArray([c_clear, c_clear, c_bot, c_bot])
		)
		draw_polygon(
			PackedVector2Array([Vector2(0, 0), Vector2(side_w, 0), Vector2(side_w, size.y), Vector2(0, size.y)]),
			PackedColorArray([c_side, c_clear, c_clear, c_side])
		)
		draw_polygon(
			PackedVector2Array([Vector2(size.x - side_w, 0), Vector2(size.x, 0), Vector2(size.x, size.y), Vector2(size.x - side_w, size.y)]),
			PackedColorArray([c_clear, c_side, c_side, c_clear])
		)
		# 电影感上下黑边（letterbox）带细金切线
		var bar_in := ease(minf(progress / 0.14, 1.0), 0.28)
		var bar_out := 1.0 - smoothstep(0.79, 1.0, progress)
		var bar_h := size.y * 0.072 * bar_in * bar_out
		if bar_h > 1.0:
			var edge_col := Color(COL_GOLD, 0.48 * alpha_env)
			draw_rect(Rect2(0.0, 0.0, size.x, bar_h), Color(0.012, 0.002, 0.008, 0.94 * alpha_env))
			draw_line(Vector2(0.0, bar_h), Vector2(size.x, bar_h), edge_col, 1.5, true)
			draw_rect(Rect2(0.0, size.y - bar_h, size.x, bar_h), Color(0.012, 0.002, 0.008, 0.94 * alpha_env))
			draw_line(Vector2(0.0, size.y - bar_h), Vector2(size.x, size.y - bar_h), edge_col, 1.5, true)


class CardFrame extends Control:
	var card_rect: Rect2 = Rect2()
	var alpha_env: float = 0.0
	var energy: float = 0.0
	var tilt_rad: float = 0.0

	func _draw() -> void:
		if alpha_env <= 0.001 or card_rect.size.x <= 1.0:
			return
		var c := card_rect.get_center()
		var hw := card_rect.size.x * 0.5
		var hh := card_rect.size.y * 0.5
		draw_set_transform(c, tilt_rad, Vector2.ONE)
		# 外层重度红金背光阴影
		for i in range(4, 0, -1):
			var pad := float(i) * 8.0 + energy * 10.0
			var glow_a := (0.11 + energy * 0.09) * alpha_env / float(i)
			draw_rect(Rect2(-hw - pad, -hh - pad, (hw + pad) * 2.0, (hh + pad) * 2.0), Color(COL_CRIMSON, glow_a), true)
		# 实体暗底托衬（防止透明像素漏出背后杂线）
		var inner_pad := 5.0
		draw_rect(Rect2(-hw - inner_pad, -hh - inner_pad, (hw + inner_pad) * 2.0, (hh + inner_pad) * 2.0), Color(0.04, 0.005, 0.012, 0.92 * alpha_env), true)
		# 切角双层金绯铭框
		var frame_pts := _chamfer_rect(hw + inner_pad + 1.5, hh + inner_pad + 1.5, 11.0)
		draw_polyline(frame_pts, Color(COL_GOLD, (0.82 + energy * 0.18) * alpha_env), 2.2, true)
		var outer_pts := _chamfer_rect(hw + inner_pad + 9.0, hh + inner_pad + 9.0, 16.0)
		draw_polyline(outer_pts, Color(COL_CRIMSON, (0.62 + energy * 0.35) * alpha_env), 1.4, true)
		# 四角锋利菱钉饰件
		for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			var p := Vector2(corner.x * (hw + 11.0), corner.y * (hh + 11.0))
			_draw_diamond(p, 5.5 + energy * 2.0, Color(COL_GOLD, 0.95 * alpha_env))
			_draw_diamond(p, 2.8, Color(COL_IVORY, 0.95 * alpha_env))
		# 卡框顶部中轴短枪饰
		_draw_diamond(Vector2(0.0, -hh - 13.0), 6.5, Color(COL_CRIMSON.lerp(COL_GOLD, 0.5), alpha_env))
		_draw_diamond(Vector2(0.0, hh + 13.0), 6.5, Color(COL_CRIMSON.lerp(COL_GOLD, 0.5), alpha_env))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	func _chamfer_rect(hw: float, hh: float, ch: float) -> PackedVector2Array:
		return PackedVector2Array([
			Vector2(-hw + ch, -hh), Vector2(hw - ch, -hh),
			Vector2(hw, -hh + ch), Vector2(hw, hh - ch),
			Vector2(hw - ch, hh), Vector2(-hw + ch, hh),
			Vector2(-hw, hh - ch), Vector2(-hw, -hh + ch),
			Vector2(-hw + ch, -hh),
		])

	func _draw_diamond(pos: Vector2, r: float, col: Color) -> void:
		draw_colored_polygon(
			PackedVector2Array([
				pos + Vector2(0.0, -r),
				pos + Vector2(r * 0.72, 0.0),
				pos + Vector2(0.0, r),
				pos + Vector2(-r * 0.72, 0.0),
			]),
			col
		)


class ForegroundFx extends BaseLayer:
	var progress: float = 0.0
	var elapsed: float = 0.0
	var burst_t: float = 0.0
	var secondary_t: float = 0.0
	var center: Vector2 = Vector2.ZERO
	var radius: float = 200.0
	var alpha_env: float = 0.0
	var caster: String = ""
	var _sparks: Array[Dictionary] = []

	func reset_sparks(seed_val: int) -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val
		_sparks.clear()
		for i in 56:
			var angle := rng.randf_range(0.0, TAU)
			_sparks.append({
				"angle": angle,
				"speed": rng.randf_range(0.65, 2.35),
				"size": rng.randf_range(1.6, 4.4),
				"delay": rng.randf_range(0.0, 0.14),
				"life": rng.randf_range(0.45, 1.15),
				"drift": rng.randf_range(-0.35, 0.35),
				"is_gold": rng.randf() > 0.42,
			})

	func _draw() -> void:
		if alpha_env <= 0.001:
			return
		# 1. 主爆发冲击波双环 + 两端尖锐的菱形横贯光锋（卡准音效 0.38s 峰值）
		if burst_t > 0.0 and burst_t < 1.0:
			var bt := ease(burst_t, 0.32)
			var fade := 1.0 - smoothstep(0.15, 1.0, burst_t)
			draw_arc(center, radius * (0.32 + bt * 2.25), 0.0, TAU, 128, Color(COL_CRIMSON, 0.76 * fade), 4.2 * (1.0 - bt * 0.65), true)
			draw_arc(center, radius * (0.22 + bt * 1.62), 0.0, TAU, 96, Color(COL_GOLD, 0.88 * fade), 2.2 * (1.0 - bt * 0.5), true)
			var h_fade := pow(1.0 - burst_t, 2.1)
			var span := size.x * (0.28 + bt * 0.68)
			# 把横贯光锋放在主卡上中下对称绽放（略微偏高避免遮挡蓝框文字）
			_draw_tapered_beam(center + Vector2(0.0, -radius * 0.14), 0.0, span, 14.0 * h_fade + 1.8, 3.0 * h_fade + 0.6, COL_CRIMSON, COL_IVORY, h_fade * 0.92)
			# 中心十字短星芒
			if burst_t < 0.45:
				var star_u := 1.0 - burst_t / 0.45
				_draw_tapered_beam(center + Vector2(0.0, -radius * 0.14), PI * 0.5, radius * (0.55 + bt * 0.45), 7.0 * star_u + 1.0, 1.8 * star_u + 0.4, COL_GOLD, COL_IVORY, star_u * 0.78)

		# 3. 二次余震冲击环（卡准音效 0.70s 副峰）
		if secondary_t > 0.0 and secondary_t < 1.0:
			var st := ease(secondary_t, 0.38)
			var sfade := (1.0 - st) * 0.68
			draw_arc(center, radius * (0.45 + st * 1.85), 0.0, TAU, 112, Color(COL_EMBER, sfade), 2.6 * (1.0 - st * 0.6), true)

		# 4. 放射状速度线（爆发初期瞬间撑满全屏张力）
		if burst_t > 0.0 and burst_t < 0.78:
			var line_fade := sin(clampf(burst_t / 0.78, 0.0, 1.0) * PI) * 0.82
			for i in 48:
				var a := float(i) * (TAU / 48.0) + sin(float(i) * 3.7) * 0.03
				var d := Vector2(cos(a), sin(a))
				var r_in := radius * (0.72 + fmod(float(i) * 0.43, 0.48) + burst_t * 0.65)
				var r_len := radius * (0.38 + fmod(float(i) * 0.71, 0.82)) * (1.0 - burst_t * 0.55)
				var w := 2.4 if i % 4 == 0 else 1.2
				var col := COL_GOLD if i % 5 == 0 else COL_CRIMSON
				draw_line(center + d * r_in, center + d * (r_in + r_len), Color(col, line_fade * (0.75 if i % 3 == 0 else 0.45)), w, true)

		# 5. 爆发飞溅火星与上升余烬
		if burst_t > 0.0:
			var local_e := maxf(elapsed - 0.38, 0.0)
			for s in _sparks:
				var age := local_e - float(s.delay)
				if age <= 0.0 or age >= float(s.life):
					continue
				var u := age / float(s.life)
				var ease_u := 1.0 - pow(1.0 - u, 2.2)
				var a := float(s.angle) + float(s.drift) * u
				var dist := radius * (0.28 + ease_u * float(s.speed) * 1.42)
				var pos := center + Vector2(cos(a), sin(a)) * dist + Vector2(0.0, -u * u * 72.0)
				var sp_a := (1.0 - u) * alpha_env
				var col: Color = COL_GOLD if bool(s.is_gold) else COL_EMBER
				var sz := float(s.size) * (1.0 - u * 0.55)
				# 拉长拖尾火花
				var tail := Vector2(cos(a), sin(a)) * (sz * 4.5 * (1.0 - u * 0.6))
				draw_line(pos, pos - tail, Color(col, sp_a * 0.58), maxf(1.0, sz * 0.62), true)
				draw_circle(pos, sz * 0.75, Color(COL_IVORY, sp_a * 0.92))

		# 6. 爆发瞬间极短中心绯红光晕闪击（不用土黄全屏矩形，保持画面通透锐利）
		if burst_t > 0.0 and burst_t < 0.18:
			var flash_a := pow(1.0 - burst_t / 0.18, 2.6)
			draw_circle(center, radius * 1.15, Color(1.0, 0.34, 0.30, 0.20 * flash_a))
			draw_circle(center, radius * 0.62, Color(1.0, 0.92, 0.76, 0.24 * flash_a))

		# 7. 底部电影感敕令标题条
		_draw_title_plate()

	func _draw_title_plate() -> void:
		var enter := ease(clampf((progress - 0.14) / 0.18, 0.0, 1.0), 0.26)
		if enter <= 0.001:
			return
		var title_a := enter * alpha_env
		var slide_y := (1.0 - enter) * 18.0
		var y_top := center.y + radius * 0.90 + slide_y
		var plate_w := minf(size.x * 0.66, radius * 3.35) * (0.72 + 0.28 * enter)
		var plate_h := maxf(96.0, radius * 0.40)
		var y_mid := y_top + plate_h * 0.5
		# 平滑水平渐变暗绯底带（零阶梯色带）
		var half_w := plate_w * 0.5
		var core_w := plate_w * 0.24
		var c_edge := Color(0.06, 0.004, 0.016, 0.0)
		var c_mid := Color(0.11, 0.008, 0.026, 0.78 * title_a)
		draw_polygon(
			PackedVector2Array([Vector2(center.x - half_w, y_top), Vector2(center.x - core_w, y_top), Vector2(center.x - core_w, y_top + plate_h), Vector2(center.x - half_w, y_top + plate_h)]),
			PackedColorArray([c_edge, c_mid, c_mid, c_edge])
		)
		draw_rect(Rect2(center.x - core_w, y_top, core_w * 2.0, plate_h), c_mid)
		draw_polygon(
			PackedVector2Array([Vector2(center.x + core_w, y_top), Vector2(center.x + half_w, y_top), Vector2(center.x + half_w, y_top + plate_h), Vector2(center.x + core_w, y_top + plate_h)]),
			PackedColorArray([c_mid, c_edge, c_edge, c_mid])
		)
		# 标题上下锋利渐变饰线（中间亮金/绯红，两端透明消隐）
		_draw_tapered_beam(Vector2(center.x, y_top), 0.0, half_w * 1.06, 1.8, 0.7, COL_CRIMSON, COL_GOLD, title_a * 0.95)
		_draw_tapered_beam(Vector2(center.x, y_top + plate_h), 0.0, half_w * 0.90, 1.4, 0.5, COL_CRIMSON, COL_EMBER, title_a * 0.80)
		# 两侧菱星
		for side in [-1.0, 1.0]:
			var dp := Vector2(center.x + side * (half_w * 0.76), y_mid)
			draw_colored_polygon(
				PackedVector2Array([dp + Vector2(0, -4.5), dp + Vector2(7.5, 0), dp + Vector2(0, 4.5), dp + Vector2(-7.5, 0)]),
				Color(COL_GOLD, 0.92 * title_a)
			)
		# 三行字严格分离排版（零重叠）
		var en_size := maxi(10, roundi(radius * 0.048))
		var cn_size := maxi(26, roundi(radius * 0.175))
		var name_size := maxi(14, roundi(radius * 0.082))
		_draw_centered_text(SerifEN, Vector2(0.0, y_top + plate_h * 0.25), "COMMAND SPELL", en_size, Color(COL_GOLD, 0.90 * title_a), 3)
		_draw_centered_text(SerifCN, Vector2(0.0, y_top + plate_h * 0.65), "令 咒 发 动", cn_size, Color(COL_IVORY, title_a), 7)
		_draw_centered_text(SerifCN, Vector2(0.0, y_top + plate_h * 0.91), caster, name_size, Color(COL_GOLD, 0.96 * title_a), 4)

	func _draw_centered_text(font: Font, pos: Vector2, text: String, font_size: int, tint: Color, outline: int) -> void:
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, outline, Color(0.16, 0.01, 0.03, tint.a))
		draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, tint)
