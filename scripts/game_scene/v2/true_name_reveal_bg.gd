extends RefCounted
## 真名解放背景与分析层：
## 1. inspect_servant_card：自动检出从者总览卡底部蓝框上沿与立绘区本命副色；
## 2. BaseLayer：公共几何绘制原语；
## 3. Backdrop：深渊星夜绀蓝暗幕、垂直天穹圣光柱、闪烁星尘、蓄势封印光锁与电影黑边；
## 4. AstralAstrolabe：三层倾斜浑天仪星轨、十二芒星冠刻度、逆向双正方八芒星框与拉丁铭文环。

const SerifEN := preload("res://assets/fonts/Cinzel-Bold.ttf")

const COL_NIGHT := Color(0.032, 0.024, 0.010, 1.0)
const COL_ASTRAL := Color("f2c65c")
const COL_CYAN_LIGHT := Color("ffe7a3")
const COL_WHITE_GOLD := Color("f8dfa0")
const COL_ICE_WHITE := Color("fffaf0")


static func inspect_servant_card(tex: Texture2D) -> Dictionary:
	var fallback := {
		"bg_mode": 0,
		"portrait_crop": Vector4(0.0, 0.0, 1.0, 1.0),
		"spirit_tint": COL_WHITE_GOLD,
		"astral_tint": COL_ASTRAL,
		"aura_tint": COL_ASTRAL.lerp(COL_WHITE_GOLD, 0.35),
	}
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
	if img.get_width() > 48 or img.get_height() > 64:
		img = img.duplicate() as Image
		img.resize(48, 64, Image.INTERPOLATE_BILINEAR)
	var w := img.get_width()
	var h := img.get_height()
	if w < 4 or h < 4:
		return fallback

	# 1. 通用透明底 PNG 检测（四边透明像素 >= 45%）：不裁切、直接保留原立绘轮廓。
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
		var t_raw := _sample_portrait_tint(img, 0, h, true)
		var t_spirit := COL_WHITE_GOLD.lerp(t_raw, 0.30)
		var t_astral := COL_ASTRAL.lerp(t_raw, 0.14)
		return {
			"bg_mode": 1,
			"portrait_crop": Vector4(0.0, 0.0, 1.0, 1.0),
			"spirit_tint": t_spirit,
			"astral_tint": t_astral,
			"aura_tint": t_astral.lerp(t_spirit, 0.45),
		}

	# 2. 通用底栏检测：仅当图像确实存在满宽深宝蓝属性栏模板时才裁切底部。
	var crop_l := 0.0
	var crop_t := 0.0
	var crop_r := 1.0
	var crop_b := 1.0
	var x0 := maxi(1, int(round(w * 0.08)))
	var x1 := mini(w - 1, int(round(w * 0.92)))
	var span_w := maxi(1, x1 - x0)
	var run := 0
	var box_y := -1
	for y in range(int(round(h * 0.70)), int(round(h * 0.92))):
		var blue_lit := 0
		for x in range(x0, x1):
			var c := img.get_pixel(x, y)
			if c.b > 0.22 and c.b > c.r + 0.14 and c.b > c.g + 0.08 and c.r < 0.16:
				blue_lit += 1
		if float(blue_lit) / float(span_w) >= 0.68:
			run += 1
			if run >= 3:
				box_y = y - 2
				break
		else:
			run = 0
	if box_y >= 0:
		var top_y := box_y
		var scan_min := maxi(int(round(h * 0.68)), box_y - int(round(h * 0.09)))
		for y in range(box_y - 1, scan_min - 1, -1):
			var tab_lit := 0
			for x in range(x0, int(round(w * 0.62))):
				var c := img.get_pixel(x, y)
				if c.b > 0.30 and c.b > c.r + 0.22 and c.r < 0.20:
					tab_lit += 1
			if float(tab_lit) / float(maxi(1, int(round(w * 0.62)) - x0)) >= 0.34:
				top_y = y
			else:
				break
		crop_b = clampf(float(top_y - 1) / float(h), 0.68, 0.98)
		# 仅在确实检出底栏 + 右侧窄纯黑外框条（官方/同模板卡）时，收边避开竖排职阶字。
		var r_black := 0
		var r_tot := 0
		var l_black := 0
		var l_tot := 0
		for y in range(int(round(h * 0.12)), int(round(h * crop_b))):
			for x in range(maxi(0, w - 2), w):
				var cr := img.get_pixel(x, y)
				r_tot += 1
				if maxf(cr.r, maxf(cr.g, cr.b)) < 0.08:
					r_black += 1
			for x in range(0, mini(2, w)):
				var cl := img.get_pixel(x, y)
				l_tot += 1
				if maxf(cl.r, maxf(cl.g, cl.b)) < 0.08:
					l_black += 1
		if r_tot > 0 and float(r_black) / float(r_tot) >= 0.72:
			crop_r = 0.84
		if l_tot > 0 and float(l_black) / float(l_tot) >= 0.72:
			crop_l = 0.05
			crop_t = 0.04

	var y_start := int(round(h * clampf(crop_t, 0.0, 0.2)))
	var y_end := maxi(y_start + 4, int(round(h * crop_b)))
	var raw_spirit := _sample_portrait_tint(img, y_start, y_end, false)
	# 整体保持圣杯真金主基调，英灵本命色仅轻度融入以体现微妙个性，避免抢夺金色主调。
	var spirit := COL_WHITE_GOLD.lerp(raw_spirit, 0.30)
	var astral := COL_ASTRAL.lerp(raw_spirit, 0.14)
	return {
		"bg_mode": 0,
		"portrait_crop": Vector4(crop_l, crop_t, crop_r, crop_b),
		"spirit_tint": spirit,
		"astral_tint": astral,
		"aura_tint": astral.lerp(spirit, 0.45),
	}


static func _sample_portrait_tint(img: Image, y0: int, y1: int, alpha_only: bool) -> Color:
	var w := img.get_width()
	var r_sum := 0.0
	var g_sum := 0.0
	var b_sum := 0.0
	var w_sum := 0.0
	for y in range(y0, y1):
		for x in w:
			var c := img.get_pixel(x, y)
			if c.a < 0.25:
				continue
			var mx := maxf(c.r, maxf(c.g, c.b))
			var sat := mx - minf(c.r, minf(c.g, c.b))
			if not alpha_only and (mx < 0.22 or sat < 0.16):
				continue
			var wt := (sat * sat * 2.4 + 0.12) * (c.a if alpha_only else mx)
			r_sum += c.r * wt
			g_sum += c.g * wt
			b_sum += c.b * wt
			w_sum += wt
	if w_sum <= 0.18:
		return COL_WHITE_GOLD
	var avg := Color(r_sum / w_sum, g_sum / w_sum, b_sum / w_sum, 1.0)
	# 低饱和立绘（如灰雾中的赫拉克勒斯）优雅拉回冷白金与天青混合色，避免特效发灰。
	if avg.s < 0.22:
		return COL_WHITE_GOLD.lerp(COL_CYAN_LIGHT, 0.45)
	return Color.from_hsv(avg.h, clampf(avg.s * 0.92, 0.28, 0.86), 0.96, 1.0)


class BaseLayer extends Control:
	var astral_tint: Color = COL_ASTRAL
	var spirit_tint: Color = COL_WHITE_GOLD

	func _draw_tapered_beam(pt: Vector2, angle: float, half_len: float, outer_hw: float, inner_hw: float, outer_col: Color, core_col: Color, alpha: float) -> void:
		if alpha <= 0.001:
			return
		var dv := Vector2(cos(angle), sin(angle))
		var nv := Vector2(-dv.y, dv.x)
		var tl := pt - dv * half_len
		var tr := pt + dv * half_len
		draw_colored_polygon(
			PackedVector2Array([tl, pt + nv * outer_hw, tr, pt - nv * outer_hw]),
			Color(outer_col, 0.50 * alpha)
		)
		draw_colored_polygon(
			PackedVector2Array([tl * 0.92 + pt * 0.08, pt + nv * inner_hw, tr * 0.92 + pt * 0.08, pt - nv * inner_hw]),
			Color(core_col, 0.95 * alpha)
		)

	func _draw_diamond(pos: Vector2, rx: float, ry: float, col: Color) -> void:
		draw_colored_polygon(
			PackedVector2Array([pos + Vector2(0.0, -ry), pos + Vector2(rx, 0.0), pos + Vector2(0.0, ry), pos + Vector2(-rx, 0.0)]),
			col
		)

	func _draw_four_star(pos: Vector2, r_long: float, r_short: float, col: Color) -> void:
		var pts := PackedVector2Array([
			pos + Vector2(0.0, -r_long), pos + Vector2(r_short, -r_short),
			pos + Vector2(r_long, 0.0), pos + Vector2(r_short, r_short),
			pos + Vector2(0.0, r_long), pos + Vector2(-r_short, r_short),
			pos + Vector2(-r_long, 0.0), pos + Vector2(-r_short, -r_short),
		])
		draw_colored_polygon(pts, col)


class Backdrop extends BaseLayer:
	var progress: float = 0.0
	var elapsed: float = 0.0
	var burst_at: float = 0.52
	var burst_energy: float = 0.0
	var center: Vector2 = Vector2.ZERO
	var radius: float = 200.0
	var alpha_env: float = 0.0
	var _stars: Array[Dictionary] = []

	func reset_stars(seed_val: int) -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val
		_stars.clear()
		for i in 68:
			_stars.append({
				"u": rng.randf(),
				"v": rng.randf(),
				"r": rng.randf_range(0.8, 2.3),
				"phase": rng.randf_range(0.0, TAU),
				"speed": rng.randf_range(2.2, 5.8),
				"warm": rng.randf() > 0.72,
			})

	func _draw() -> void:
		if alpha_env <= 0.001:
			return
		# 1. 深渊星夜绀蓝暗幕
		draw_rect(Rect2(Vector2.ZERO, size), Color(COL_NIGHT.r, COL_NIGHT.g, COL_NIGHT.b, 0.86 * alpha_env))
		# 2. 远处星穹微星闪烁
		for st in _stars:
			var twinkle := 0.35 + 0.65 * (0.5 + 0.5 * sin(elapsed * float(st.speed) + float(st.phase)))
			var col: Color = COL_WHITE_GOLD if bool(st.warm) else COL_CYAN_LIGHT
			var sp := Vector2(float(st.u) * size.x, float(st.v) * size.y)
			var sr := float(st.r)
			draw_circle(sp, sr, Color(col, twinkle * 0.42 * alpha_env))
			if sr > 1.75:
				draw_circle(sp, sr * 2.2, Color(col, twinkle * 0.10 * alpha_env))

		# 3. 平滑体积圣光柱（顶点色渐变，零阶梯色带）
		var charge_u := clampf(elapsed / maxf(burst_at, 0.01), 0.0, 1.0)
		var outer_w := radius * (0.28 + 0.26 * pow(charge_u, 2.0) + burst_energy * 1.12 + 0.32 * smoothstep(0.22, 0.78, progress))
		var mid_w := outer_w * 0.44
		var core_w := maxf(4.0, radius * (0.04 + 0.08 * burst_energy))
		var tint_edge := astral_tint.lerp(spirit_tint, 0.20)
		var a_outer := (0.14 + 0.12 * charge_u + burst_energy * 0.24) * alpha_env
		var a_mid := (0.22 + 0.16 * charge_u + burst_energy * 0.32) * alpha_env
		var a_core := (0.18 + 0.20 * charge_u + burst_energy * 0.50) * alpha_env
		_draw_soft_vertical_band(center.x, outer_w, mid_w, Color(tint_edge, 0.0), Color(astral_tint, a_outer), size.y)
		_draw_soft_vertical_band(center.x, mid_w, core_w, Color(astral_tint, 0.0), Color(COL_CYAN_LIGHT, a_mid), size.y)
		_draw_soft_vertical_band(center.x, core_w * 2.2, 0.0, Color(COL_CYAN_LIGHT, 0.0), Color(COL_ICE_WHITE, a_core), size.y)

		# 3b. 主卡身后的平滑径向圣辉光井（替代前景硬边白圆，彻底避免糊脸）
		var glow_r := radius * (1.28 + burst_energy * 0.78)
		_draw_smooth_radial_glow(center, glow_r, Color(astral_tint, (0.16 + burst_energy * 0.26) * alpha_env))
		_draw_smooth_radial_glow(center, glow_r * 0.56, Color(spirit_tint.lerp(COL_ICE_WHITE, 0.55), (0.10 + burst_energy * 0.22) * alpha_env))

		# 3c. 主卡身后的垂直贯穿星辉光锋（主卡挺立于光刃之前，不再劈穿英灵脸部）
		if elapsed >= burst_at:
			var bt := clampf((elapsed - burst_at) / 0.78, 0.0, 1.0)
			var v_fade := pow(1.0 - bt, 1.85) * alpha_env
			_draw_tapered_beam(center, PI * 0.5, size.y * 0.58, 26.0 * v_fade + 3.0, 5.5 * v_fade + 0.8, astral_tint, COL_ICE_WHITE, v_fade * 0.92)
			if bt < 0.42:
				var h_u := 1.0 - bt / 0.42
				_draw_tapered_beam(center, 0.0, size.x * (0.28 + bt * 0.45), 9.0 * h_u + 1.0, 2.0 * h_u + 0.4, spirit_tint, COL_ICE_WHITE, h_u * 0.78 * alpha_env)

		# 4. 蓄势期向内收束的封印结界光带（爆发瞬间崩解）
		if elapsed < burst_at + 0.04:
			var lock_u := 1.0 - smoothstep(0.0, burst_at, elapsed)
			var lock_a := smoothstep(0.0, 0.12, elapsed) * (1.0 - smoothstep(burst_at - 0.05, burst_at + 0.04, elapsed))
			for sgn: float in [-1.0, 1.0]:
				var ang: float = PI * 0.5 + sgn * lerpf(0.18, 0.52, lock_u)
				_draw_tapered_beam(center + Vector2(sgn * lock_u * radius * 0.42, 0.0), ang, size.y * 0.56, 7.0, 1.6, astral_tint, COL_ICE_WHITE, lock_a * 0.62)

		# 5. 平滑四角黑曜暗角
		var vig := 0.56 * alpha_env
		var top_h := size.y * 0.28
		var side_w := size.x * 0.24
		var c0 := Color(0.018, 0.012, 0.004, 0.0)
		var ct := Color(0.018, 0.012, 0.004, vig * 0.72)
		var cb := Color(0.018, 0.012, 0.004, vig * 0.78)
		var cs := Color(0.018, 0.012, 0.004, vig * 0.48)
		draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(size.x, 0), Vector2(size.x, top_h), Vector2(0, top_h)]), PackedColorArray([ct, ct, c0, c0]))
		draw_polygon(PackedVector2Array([Vector2(0, size.y - top_h), Vector2(size.x, size.y - top_h), Vector2(size.x, size.y), Vector2(0, size.y)]), PackedColorArray([c0, c0, cb, cb]))
		draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(side_w, 0), Vector2(side_w, size.y), Vector2(0, size.y)]), PackedColorArray([cs, c0, c0, cs]))
		draw_polygon(PackedVector2Array([Vector2(size.x - side_w, 0), Vector2(size.x, 0), Vector2(size.x, size.y), Vector2(size.x - side_w, size.y)]), PackedColorArray([c0, cs, cs, c0]))

		# 6. 电影感上下黑边（带细真金切线与中央菱星刻度）
		var bar_in := ease(minf(progress / 0.13, 1.0), 0.28)
		var bar_out := 1.0 - smoothstep(0.80, 1.0, progress)
		var bar_h := size.y * 0.068 * bar_in * bar_out
		if bar_h > 1.0:
			var edge_col := Color(COL_ASTRAL.lerp(COL_CYAN_LIGHT, 0.45), 0.62 * alpha_env)
			draw_rect(Rect2(0.0, 0.0, size.x, bar_h), Color(0.016, 0.011, 0.004, 0.94 * alpha_env))
			draw_line(Vector2(0.0, bar_h), Vector2(size.x, bar_h), edge_col, 1.4, true)
			draw_rect(Rect2(0.0, size.y - bar_h, size.x, bar_h), Color(0.016, 0.011, 0.004, 0.94 * alpha_env))
			draw_line(Vector2(0.0, size.y - bar_h), Vector2(size.x, size.y - bar_h), edge_col, 1.4, true)
			_draw_four_star(Vector2(size.x * 0.5, bar_h), 7.5, 2.0, Color(COL_ICE_WHITE, 0.85 * alpha_env))
			_draw_four_star(Vector2(size.x * 0.5, size.y - bar_h), 7.5, 2.0, Color(COL_ICE_WHITE, 0.85 * alpha_env))

	func _draw_soft_vertical_band(cx: float, w_out: float, w_in: float, col_out: Color, col_in: Color, h: float) -> void:
		draw_polygon(
			PackedVector2Array([Vector2(cx - w_out, 0.0), Vector2(cx - w_in, 0.0), Vector2(cx - w_in, h), Vector2(cx - w_out, h)]),
			PackedColorArray([col_out, col_in, col_in, col_out])
		)
		if w_in > 0.5:
			draw_rect(Rect2(cx - w_in, 0.0, w_in * 2.0, h), col_in)
		draw_polygon(
			PackedVector2Array([Vector2(cx + w_in, 0.0), Vector2(cx + w_out, 0.0), Vector2(cx + w_out, h), Vector2(cx + w_in, h)]),
			PackedColorArray([col_in, col_out, col_out, col_in])
		)

	func _draw_smooth_radial_glow(c: Vector2, r: float, col_center: Color) -> void:
		if r <= 1.0 or col_center.a <= 0.001:
			return
		var segs := 40
		var col_edge := Color(col_center.r, col_center.g, col_center.b, 0.0)
		for i in segs:
			var a0 := float(i) * TAU / float(segs)
			var a1 := float(i + 1) * TAU / float(segs)
			draw_polygon(
				PackedVector2Array([c, c + Vector2(cos(a0), sin(a0)) * r, c + Vector2(cos(a1), sin(a1)) * r]),
				PackedColorArray([col_center, col_edge, col_edge])
			)


class AstralAstrolabe extends BaseLayer:
	var age: float = 0.0
	var energy: float = 0.0
	var alpha_env: float = 0.0
	var ring_text: String = "TRUE NAME RELEASE   ✦   NOBLE PHANTASM   ✦   "

	func _draw() -> void:
		if alpha_env <= 0.001:
			return
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.45
		var main_col := astral_tint.lerp(COL_CYAN_LIGHT, 0.35)
		var gold_col := spirit_tint.lerp(COL_WHITE_GOLD, 0.55)

		# 1. 四方长十字星轴
		for k in 4:
			var a := float(k) * PI * 0.5
			var d := Vector2(cos(a), sin(a))
			var len_k := r * (1.24 if k % 2 == 1 else 1.08)
			draw_line(c + d * r * 0.30, c + d * len_k, Color(gold_col, (0.34 + energy * 0.25) * alpha_env), 1.3, true)

		# 2. 十二芒星冠刻度外圈
		draw_arc(c, r * 0.96, 0.0, TAU, 108, Color(main_col, (0.48 + energy * 0.22) * alpha_env), 1.5, true)
		draw_arc(c, r * 0.89, 0.0, TAU, 96, Color(gold_col, 0.28 * alpha_env), 1.0, true)
		for i in 12:
			var a := age * 0.14 + float(i) * (TAU / 12.0)
			var d := Vector2(cos(a), sin(a))
			var inner_r := r * (0.84 if i % 3 == 0 else 0.90)
			var outer_r := r * (1.03 if i % 3 == 0 else 0.985)
			draw_line(c + d * inner_r, c + d * outer_r, Color(COL_ICE_WHITE if i % 3 == 0 else main_col, 0.65 * alpha_env), 1.8 if i % 3 == 0 else 1.1, true)

		# 3. 逆向旋转双正方八芒星框
		var rot_sq := -age * 0.22
		for off: float in [0.0, PI * 0.25]:
			var pts := PackedVector2Array()
			for i in 5:
				var a: float = rot_sq + off + float(i) * PI * 0.5
				pts.append(c + Vector2(cos(a), sin(a)) * r * 0.72)
			draw_polyline(pts, Color(gold_col, (0.36 + energy * 0.24) * alpha_env), 1.15, true)

		# 4. 三条倾斜 3D 浑天仪椭圆星轨 + 环绕发光星点
		_draw_orbit(c, r * 1.06, r * 0.34, 0.36 + sin(age * 0.55) * 0.06, age * 0.85, main_col, 1.8, 3)
		_draw_orbit(c, r * 1.00, r * 0.30, -0.44 - cos(age * 0.45) * 0.05, -age * 1.05 + 1.4, gold_col, 1.5, 2)
		_draw_orbit(c, r * 0.82, r * 0.42, PI * 0.5 + 0.22 * sin(age * 0.4), age * 0.65 + 2.7, COL_CYAN_LIGHT, 1.15, 2)

		# 5. 铭文星环
		var chars := ring_text.length()
		if chars > 0:
			var step := TAU / float(chars)
			var text_r := r * 0.925
			var fsize := maxi(9, roundi(r * 0.044))
			for i in chars:
				var ch := ring_text[i]
				if ch == " ":
					continue
				var a := -age * 0.09 + float(i) * step
				var pos := c + Vector2(cos(a), sin(a)) * text_r
				draw_set_transform(pos, a + PI * 0.5, Vector2.ONE)
				draw_string(SerifEN, Vector2(-fsize * 0.35, fsize * 0.35), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(COL_ICE_WHITE, 0.52 * alpha_env))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	func _draw_orbit(c: Vector2, rx: float, ry: float, tilt: float, phase: float, col: Color, width: float, node_count: int) -> void:
		draw_set_transform(c, tilt, Vector2.ONE)
		var segs := 72
		var pts := PackedVector2Array()
		for i in range(segs + 1):
			var a := float(i) * TAU / float(segs)
			pts.append(Vector2(cos(a) * rx, sin(a) * ry))
		draw_polyline(pts, Color(col, (0.58 + energy * 0.28) * alpha_env), width, true)
		for n in node_count:
			var a := phase + float(n) * (TAU / float(node_count))
			var sp := Vector2(cos(a) * rx, sin(a) * ry)
			draw_circle(sp, 6.2 + energy * 2.5, Color(col, 0.28 * alpha_env))
			_draw_four_star(sp, 7.5 + energy * 3.0, 1.8, Color(COL_ICE_WHITE, 0.94 * alpha_env))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
