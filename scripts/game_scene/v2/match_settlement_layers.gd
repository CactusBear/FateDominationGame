extends RefCounted

## 纯绘制/VFX 辅助层，负责法阵、边框、卡框、装饰翼、菱形按钮和双层粒子。
## 与 match_settlement.gd 解耦，避免单个脚本过大。

const Serif := preload("res://assets/fonts/Cinzel-Bold.ttf")

class MagicCircle extends Control:
	var accent: Color = Color("f0cf7b")
	var accent_light: Color = Color("fff4cc")
	var aura: Color = Color("68c8ff")
	var defeat: bool = false
	var age: float = 0.0
	var ring_text: String = ""

	func _draw() -> void:
		var c := size * 0.5
		var scale_r := minf(size.x, size.y) * 0.5 / 400.0
		var entrance := 1.0 - pow(1.0 - clampf(age / 1.45, 0.0, 1.0), 3.0)
		var alpha := entrance * 0.92
		var glow_col := Color(accent, alpha * 0.16)
		var main_col := Color(accent, alpha * 0.72)
		var soft_col := Color(accent, alpha * 0.42)
		var bright_col := Color(accent_light, alpha * 0.80)

		var cw := age * (0.057 if defeat else 0.116)
		var ccw := -age * (0.074 if defeat else 0.165)

		# 柔和背光环
		draw_arc(c, 372.0 * scale_r, 0.0, TAU, 96, glow_col, 9.0 * scale_r, true)
		draw_arc(c, 236.0 * scale_r, 0.0, TAU, 80, glow_col, 7.0 * scale_r, true)

		# 外圈：顺时针
		_draw_circle_segmented(c, 372.0 * scale_r, cw, main_col, 1.6 * scale_r, defeat)
		_draw_dashed_ring(c, 358.0 * scale_r, cw, 64, soft_col, 1.0 * scale_r, 0.35)
		_draw_circle_segmented(c, 310.0 * scale_r, cw, Color(accent, alpha * 0.62), 1.3 * scale_r, defeat)

		# 四方刻度
		for i in 4:
			var a := cw + i * PI * 0.5
			var d := Vector2(cos(a), sin(a))
			draw_line(c + d * 352.0 * scale_r, c + d * 384.0 * scale_r, bright_col, 1.5 * scale_r, true)

		# 外圈拉丁铭文环
		_draw_ring_text(c, 330.0 * scale_r, cw, Color(accent, alpha * 0.68), maxf(9.0, 14.0 * scale_r))

		# 中圈：逆时针（八角星 / 两正方交叠）
		_draw_polygon_ring(c, 284.0 * scale_r, 8, ccw, Color(accent, alpha * 0.60), 1.3 * scale_r)
		_draw_polygon_ring(c, 284.0 * scale_r, 4, ccw, Color(accent, alpha * 0.45), 1.1 * scale_r)
		_draw_polygon_ring(c, 284.0 * scale_r, 4, ccw + PI * 0.25, Color(accent, alpha * 0.45), 1.1 * scale_r)
		_draw_circle_segmented(c, 236.0 * scale_r, ccw, main_col, 1.6 * scale_r, defeat)
		_draw_dashed_ring(c, 224.0 * scale_r, ccw, 56, Color(aura, alpha * (0.45 if defeat else 0.72)), 1.0 * scale_r, 0.25)

		# 内圈：呼吸 / 战败碎裂
		var pulse := 1.0 + (0.015 if defeat else 0.025) * sin(age * 1.3)
		var inner_r := 158.0 * scale_r * pulse
		_draw_circle_segmented(c, inner_r, cw * 0.5, Color(accent, alpha * 0.58), 1.3 * scale_r, defeat)
		if defeat:
			for pts in [
				[Vector2(-282, -168), Vector2(-160, -112), Vector2(-85, -48), Vector2(20, -12), Vector2(138, 56), Vector2(292, 142)],
				[Vector2(-85, -48), Vector2(-122, 46), Vector2(-190, 130)],
				[Vector2(20, -12), Vector2(96, -86), Vector2(184, -132)],
			]:
				var line := PackedVector2Array()
				for p in pts:
					line.append(c + p * scale_r)
				draw_polyline(line, Color(accent_light, alpha * 0.46), 1.15 * scale_r, true)
		else:
			_draw_polygon_ring(c, 144.0 * scale_r * pulse, 3, -PI * 0.5 + cw * 0.35, Color(accent_light, alpha * 0.52), 1.05 * scale_r)
			_draw_polygon_ring(c, 144.0 * scale_r * pulse, 3, PI * 0.5 + cw * 0.35, Color(accent_light, alpha * 0.52), 1.05 * scale_r)

	func _draw_circle_segmented(c: Vector2, r: float, angle_off: float, col: Color, width: float, broken: bool) -> void:
		if not broken:
			draw_arc(c, r, 0.0, TAU, 96, col, width, true)
			return
		var segs := [[0.0, 1.85], [2.10, 3.05], [3.42, 5.20], [5.48, 6.08]]
		for s in segs:
			draw_arc(c, r, s[0] + angle_off, s[1] + angle_off, 28, col, width, true)

	func _draw_dashed_ring(c: Vector2, r: float, angle_off: float, count: int, col: Color, width: float, duty: float) -> void:
		var step := TAU / float(count)
		for i in count:
			var a0 := angle_off + i * step
			draw_arc(c, r, a0, a0 + step * duty, 4, col, width, true)

	func _draw_polygon_ring(c: Vector2, r: float, sides: int, angle_off: float, col: Color, width: float) -> void:
		var pts := PackedVector2Array()
		for i in range(sides + 1):
			var a := angle_off + float(i) * TAU / float(sides)
			pts.append(c + Vector2(cos(a), sin(a)) * r)
		draw_polyline(pts, col, width, true)

	func _draw_ring_text(c: Vector2, r: float, angle_off: float, col: Color, fsize: float) -> void:
		if ring_text.is_empty():
			return
		var chars := ring_text.length()
		var step := TAU / float(maxi(chars, 1))
		var isize := roundi(fsize)
		for i in chars:
			var ch := ring_text[i]
			if ch == " ":
				continue
			var a := angle_off + float(i) * step
			var pos := c + Vector2(cos(a), sin(a)) * r
			draw_set_transform(pos, a + PI * 0.5, Vector2.ONE)
			draw_string(Serif, Vector2(-fsize * 0.35, fsize * 0.35), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, isize, col)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


class ParticleField extends Control:
	var accent: Color = Color("f0cf7b")
	var aura: Color = Color("68c8ff")
	var defeat: bool = false
	var is_front: bool = false
	var _particles: Array[Dictionary] = []
	var _age: float = 0.0
	var _rng := RandomNumberGenerator.new()

	func init_particles(count: int, seed_val: int) -> void:
		_rng.seed = seed_val
		_particles.clear()
		for i in count:
			_particles.append(_make_particle(true))

	func _make_particle(random_y: bool) -> Dictionary:
		var w := maxf(size.x, 1280.0)
		var h := maxf(size.y, 720.0)
		var is_ember := defeat and _rng.randf() < (0.46 if is_front else 0.35)
		var vy := 0.0
		if defeat:
			vy = -_rng.randf_range(26.0, 56.0) if is_ember else _rng.randf_range(16.0, 42.0)
		else:
			vy = -_rng.randf_range(22.0, 74.0 if is_front else 48.0)
		var py := _rng.randf_range(0.0, h) if random_y else (h + 24.0 if vy < 0.0 else -24.0)
		return {
			"x": _rng.randf_range(0.0, w),
			"y": py,
			"r": _rng.randf_range(1.6, 3.0) if is_front else _rng.randf_range(1.0, 2.5),
			"vx": _rng.randf_range(-16.0, 16.0),
			"vy": vy,
			"alpha": _rng.randf_range(0.26, 0.72),
			"phase": _rng.randf_range(0.0, TAU),
			"rot": _rng.randf_range(0.0, TAU),
			"vrot": _rng.randf_range(-1.2, 1.2),
			"is_ember": is_ember,
			"is_aura": (not defeat) and _rng.randf() < 0.32,
			"diamond": (not defeat) and _rng.randf() < 0.42,
		}

	func advance(delta: float) -> void:
		_age += delta
		var w := maxf(size.x, 1.0)
		var h := maxf(size.y, 1.0)
		for i in _particles.size():
			var pt := _particles[i]
			pt.y += float(pt.vy) * delta
			pt.x += (float(pt.vx) + sin(_age * 1.15 + float(pt.phase)) * 18.0) * delta
			pt.rot = float(pt.rot) + float(pt.vrot) * delta
			if (float(pt.vy) < 0.0 and float(pt.y) < -32.0) or (float(pt.vy) > 0.0 and float(pt.y) > h + 32.0):
				_particles[i] = _make_particle(false)
			else:
				if float(pt.x) < -32.0:
					pt.x = w + 28.0
				elif float(pt.x) > w + 32.0:
					pt.x = -28.0
				_particles[i] = pt
		queue_redraw()

	func _draw() -> void:
		for pt in _particles:
			var pos := Vector2(float(pt.x), float(pt.y))
			var r := float(pt.r)
			var twinkle := 0.55 + 0.45 * sin(_age * 3.4 + float(pt.phase))
			var a := float(pt.alpha) * twinkle
			if defeat:
				if bool(pt.is_ember):
					draw_circle(pos, r * 4.2, Color(0.84, 0.14, 0.22, a * 0.16))
					draw_circle(pos, r * 2.1, Color(1.0, 0.42, 0.46, a * 0.42))
					draw_circle(pos, r * 0.65, Color(1.0, 0.84, 0.86, minf(1.0, a * 1.1)))
				else:
					draw_set_transform(pos, float(pt.rot), Vector2.ONE)
					var poly := PackedVector2Array([
						Vector2(-r, -r * 0.4), Vector2(r * 0.8, -r * 0.7),
						Vector2(r, r * 0.5), Vector2(-r * 0.6, r * 0.8),
					])
					draw_colored_polygon(poly, Color(0.72, 0.65, 0.68, a * 0.52))
					draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			else:
				var col := aura if bool(pt.is_aura) else accent
				draw_circle(pos, r * 4.5, Color(col, a * 0.14))
				draw_circle(pos, r * 2.2, Color(col, a * 0.34))
				var core := Color(1.0, 0.99, 0.94, minf(1.0, a * 1.15))
				if bool(pt.diamond):
					draw_set_transform(pos, PI * 0.25, Vector2.ONE)
					draw_rect(Rect2(Vector2(-r * 0.65, -r * 0.65), Vector2.ONE * r * 1.3), core)
					draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				else:
					draw_circle(pos, r * 0.72, core)


class BottomVeil extends Control:
	var defeat: bool = false

	func _draw() -> void:
		var h := size.y
		var w := size.x
		var top_col := Color(0.031, 0.008, 0.020, 0.0) if defeat else Color(0.016, 0.027, 0.063, 0.0)
		var mid_col := Color(0.031, 0.008, 0.020, 0.62) if defeat else Color(0.016, 0.027, 0.063, 0.54)
		var bot_col := Color(0.016, 0.004, 0.012, 0.97) if defeat else Color(0.012, 0.020, 0.047, 0.96)
		var pts := PackedVector2Array([Vector2(0, 0), Vector2(w, 0), Vector2(w, h * 0.44), Vector2(0, h * 0.44)])
		var cols := PackedColorArray([top_col, top_col, mid_col, mid_col])
		draw_polygon(pts, cols)
		var pts2 := PackedVector2Array([Vector2(0, h * 0.44), Vector2(w, h * 0.44), Vector2(w, h), Vector2(0, h)])
		var cols2 := PackedColorArray([mid_col, mid_col, bot_col, bot_col])
		draw_polygon(pts2, cols2)


class OrnateFrame extends Control:
	var accent: Color = Color("f0cf7b")
	var accent_light: Color = Color("fff4cc")
	var defeat: bool = false

	func _draw() -> void:
		var unit := minf(size.x / 1280.0, size.y / 720.0)
		var inset := 18.0 * unit
		var outer := Rect2(Vector2.ONE * inset, size - Vector2.ONE * inset * 2.0)
		var inner := outer.grow(-8.0 * unit)
		draw_rect(outer, Color(accent, 0.68), false, 1.2 * unit)
		draw_rect(inner, Color(accent, 0.34), false, 0.7 * unit)

		# 四角折角与斜切装饰线
		var arm := 64.0 * unit
		var bev := 34.0 * unit
		for d in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
			var c: Vector2 = size * 0.5 + d * outer.size * 0.5
			draw_polyline(PackedVector2Array([c - Vector2(d.x * arm, 0), c, c - Vector2(0, d.y * arm)]), Color(accent, 0.9), 2.0 * unit, true)
			draw_line(c - Vector2(d.x * (bev + 8.0 * unit), d.y * 8.0 * unit), c - Vector2(d.x * 8.0 * unit, d.y * (bev + 8.0 * unit)), Color(accent, 0.72), 1.3 * unit, true)

		# 顶部菱形宝珠
		var j := Vector2(size.x * 0.5, inset)
		var outer_j := PackedVector2Array([
			j + Vector2(0, -11.0 * unit), j + Vector2(14.0 * unit, 0),
			j + Vector2(0, 11.0 * unit), j + Vector2(-14.0 * unit, 0),
		])
		draw_colored_polygon(outer_j, Color("18050a") if defeat else Color("060812"))
		var close_j := outer_j.duplicate()
		close_j.append(outer_j[0])
		draw_polyline(close_j, accent, 1.4 * unit, true)
		if defeat:
			draw_line(j + Vector2(-7.0 * unit, -7.0 * unit), j + Vector2(7.0 * unit, 7.0 * unit), accent_light, 1.3 * unit, true)
			# 战败边框裂纹
			var cracks := [
				[Vector2(1.0, 0.02), Vector2(0.935, 0.10), Vector2(0.895, 0.13), Vector2(0.855, 0.20)],
				[Vector2(0.0, 0.98), Vector2(0.072, 0.89), Vector2(0.112, 0.87), Vector2(0.155, 0.81)],
			]
			for path in cracks:
				var line := PackedVector2Array()
				for p in path:
					line.append(p * size)
				draw_polyline(line, Color(accent_light, 0.26), 1.0 * unit, true)
		else:
			var inner_j := PackedVector2Array([
				j + Vector2(0, -5.5 * unit), j + Vector2(6.5 * unit, 0),
				j + Vector2(0, 5.5 * unit), j + Vector2(-6.5 * unit, 0),
			])
			draw_colored_polygon(inner_j, accent_light)


class CardFrame extends Control:
	var accent: Color = Color("f0cf7b")
	var accent_light: Color = Color("fff4cc")
	var defeat: bool = false
	var crack_alpha: float = 0.0

	func _draw() -> void:
		var unit := maxf(size.y / 420.0, 0.5)
		var outer := Rect2(Vector2.ONE * 5.0 * unit, size - Vector2.ONE * 10.0 * unit)
		var inner := outer.grow(-6.0 * unit)
		draw_rect(outer, Color(accent, 0.78 if not defeat else 0.65), false, 1.5 * unit)
		draw_rect(inner, Color(accent, 0.36 if not defeat else 0.42), false, 0.9 * unit)

		# 四角高光折角
		var arm := 30.0 * unit
		for d in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
			var c: Vector2 = size * 0.5 + d * outer.size * 0.5
			draw_polyline(PackedVector2Array([c - Vector2(d.x * arm, 0), c, c - Vector2(0, d.y * arm)]), accent_light, 2.2 * unit, true)

		if defeat:
			if crack_alpha > 0.01:
				var cracks := [
					[Vector2(0.98, 0.12), Vector2(0.71, 0.28), Vector2(0.55, 0.37), Vector2(0.39, 0.54), Vector2(0.17, 0.69), Vector2(0.02, 0.80)],
					[Vector2(0.55, 0.37), Vector2(0.63, 0.51), Vector2(0.81, 0.60)],
					[Vector2(0.39, 0.54), Vector2(0.26, 0.51), Vector2(0.12, 0.54)],
				]
				for i in cracks.size():
					var line := PackedVector2Array()
					for p in cracks[i]:
						line.append(p * size)
					var w := (1.3 if i == 0 else 0.9) * unit
					var a := crack_alpha * (0.55 if i == 0 else 0.32)
					draw_polyline(line, Color(accent_light, a), w, true)
		else:
			# 顶部和底部菱形饰钉
			for fy in [0.0, 1.0]:
				var dj := Vector2(size.x * 0.5, lerpf(5.0 * unit, size.y - 5.0 * unit, fy))
				draw_colored_polygon(PackedVector2Array([
					dj + Vector2(0, -7.0 * unit), dj + Vector2(8.0 * unit, 0),
					dj + Vector2(0, 7.0 * unit), dj + Vector2(-8.0 * unit, 0),
				]), accent_light)


class WingOrnament extends Control:
	var accent: Color = Color("f0cf7b")
	var flip_right: bool = false
	var defeat: bool = false

	func _draw() -> void:
		var h := size.y
		var w := size.x
		var cy := h * 0.5
		if flip_right:
			draw_set_transform(Vector2(w, 0), 0.0, Vector2(-1, 1))
		var tip := w
		var collar := w - 18.0
		if defeat:
			draw_line(Vector2(0, cy), Vector2(w * 0.53, cy), Color(accent, 0.85), 1.4, true)
			draw_line(Vector2(w * 0.62, cy), Vector2(collar, cy), Color(accent, 0.85), 1.4, true)
		else:
			draw_line(Vector2(0, cy), Vector2(collar, cy), Color(accent, 0.85), 1.4, true)
		var diamond := PackedVector2Array([
			Vector2(collar, cy), Vector2(collar + 12.0, cy - 5.0),
			Vector2(tip, cy), Vector2(collar + 12.0, cy + 5.0),
		])
		draw_colored_polygon(diamond, Color(accent, 0.30))
		var outline := diamond.duplicate()
		outline.append(diamond[0])
		draw_polyline(outline, accent, 1.2, true)
		if flip_right:
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


class HexButtonBg extends Control:
	var top_col: Color = Color("f3d689")
	var mid_col: Color = Color("c69539")
	var bot_col: Color = Color("8d611c")
	var border_col: Color = Color("fff4cc")
	var glow_col: Color = Color("f0cf7b")
	var hovered: bool = false

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cut := minf(13.0, h * 0.34)
		var pts := PackedVector2Array([
			Vector2(cut, 0), Vector2(w - cut, 0),
			Vector2(w, h * 0.5), Vector2(w - cut, h),
			Vector2(cut, h), Vector2(0, h * 0.5),
		])
		if hovered:
			draw_colored_polygon(pts, Color(glow_col, 0.25))
		var c1 := top_col.lightened(0.08) if hovered else top_col
		var c2 := mid_col.lightened(0.08) if hovered else mid_col
		var c3 := bot_col.lightened(0.08) if hovered else bot_col
		var upper := PackedVector2Array([
			Vector2(cut, 0), Vector2(w - cut, 0),
			Vector2(w, h * 0.5), Vector2(0, h * 0.5),
		])
		var lower := PackedVector2Array([
			Vector2(0, h * 0.5), Vector2(w, h * 0.5),
			Vector2(w - cut, h), Vector2(cut, h),
		])
		draw_polygon(upper, PackedColorArray([c1, c1, c2, c2]))
		draw_polygon(lower, PackedColorArray([c2, c2, c3, c3]))
		var outline := pts.duplicate()
		outline.append(pts[0])
		draw_polyline(outline, border_col, 1.5, true)


class MedallionRing extends Control:
	var accent: Color = Color("f0cf7b")
	var accent_light: Color = Color("fff4cc")
	var defeat: bool = false
	var age: float = 0.0

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5
		# 柔和外发光
		draw_circle(c, r * 1.12, Color(accent, 0.16))
		# 金属外圈
		draw_circle(c, r, accent.darkened(0.28))
		draw_arc(c, r - 1.0, 0.0, TAU, 48, accent_light, 2.2, true)
		# 外侧虚线轨道
		var count := 20
		var step := TAU / float(count)
		var off := 0.0 if defeat else age * 0.21
		for i in count:
			var a := off + i * step
			draw_arc(c, r + 5.5, a, a + step * 0.45, 3, Color(accent, 0.45), 1.0, true)
