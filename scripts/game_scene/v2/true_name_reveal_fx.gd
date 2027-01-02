extends RefCounted
## 真名解放卡框、后景圣辉爆发层与底部铭牌层：
## 1. BackBurstFx（置于主卡身后）：放射圣阳神光冕（God Rays）、多重圣环日轮涟漪、外围飘升金色光晶与星芒；
## 2. CardFrame：随 3D 翻牌缩放的双层真金/白金拱顶圣冠卡框与翻面竖刃高光；
## 3. TitlePlate（独立置于卡面下沿外侧）：底部黑曜暗金真名匾额。

const Bg = preload("res://scripts/game_scene/v2/true_name_reveal_bg.gd")
const SerifCN := preload("res://assets/fonts/battle_cn_serif.tres")
const SerifEN := preload("res://assets/fonts/Cinzel-Bold.ttf")


class CardFrame extends Bg.BaseLayer:
	var card_rect: Rect2 = Rect2()
	var alpha_env: float = 0.0
	var energy: float = 0.0
	var flip_sx: float = 1.0

	func _draw() -> void:
		if alpha_env <= 0.001 or card_rect.size.y <= 1.0:
			return
		var c := card_rect.get_center()
		var hw := maxf(2.0, card_rect.size.x * 0.5)
		var hh := card_rect.size.y * 0.5
		draw_set_transform(c, 0.0, Vector2.ONE)
		# 外层温润圣金背光
		for i in range(4, 0, -1):
			var pad := float(i) * 7.5 + energy * 10.0
			var glow_col := astral_tint.lerp(spirit_tint, 0.28)
			draw_rect(Rect2(-hw - pad, -hh - pad, (hw + pad) * 2.0, (hh + pad) * 2.0), Color(glow_col, (0.10 + energy * 0.08) * alpha_env / float(i)), true)
		# 翻过 90° 的瞬时竖直白金刀锋（3D 翻牌高光时刻）
		if flip_sx < 0.24:
			var edge_u := 1.0 - flip_sx / 0.24
			_draw_tapered_beam(Vector2.ZERO, PI * 0.5, hh * 1.48, 12.0 * edge_u + 2.0, 2.8 * edge_u + 0.8, astral_tint, Bg.COL_ICE_WHITE, edge_u * alpha_env)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			return
		# 实体黑曜暗金底衬
		var pad_in := 4.5
		draw_rect(Rect2(-hw - pad_in, -hh - pad_in, (hw + pad_in) * 2.0, (hh + pad_in) * 2.0), Color(0.028, 0.020, 0.008, 0.94 * alpha_env), true)
		# 双层真金/白金圣冠边框
		var outer_col := Color(astral_tint, (0.72 + energy * 0.26) * alpha_env)
		var inner_col := Color(Bg.COL_WHITE_GOLD.lerp(Bg.COL_ICE_WHITE, 0.52), (0.88 + energy * 0.12) * alpha_env)
		draw_rect(Rect2(-hw - pad_in - 1.5, -hh - pad_in - 1.5, (hw + pad_in + 1.5) * 2.0, (hh + pad_in + 1.5) * 2.0), inner_col, false, 2.0)
		draw_rect(Rect2(-hw - pad_in - 7.5, -hh - pad_in - 7.5, (hw + pad_in + 7.5) * 2.0, (hh + pad_in + 7.5) * 2.0), outer_col, false, 1.3)
		# 顶部哥特拱顶圣冠与底部羽刃托饰
		var vis := clampf((flip_sx - 0.24) / 0.45, 0.0, 1.0)
		if vis > 0.05:
			var crown_y := -hh - 13.0
			var crown_w := minf(hw * 0.62, 72.0 * flip_sx)
			var arch := PackedVector2Array([
				Vector2(-crown_w, crown_y + 4.0),
				Vector2(-crown_w * 0.45, crown_y - 4.0),
				Vector2(0.0, crown_y - 16.0),
				Vector2(crown_w * 0.45, crown_y - 4.0),
				Vector2(crown_w, crown_y + 4.0),
			])
			draw_polyline(arch, Color(inner_col, inner_col.a * vis), 1.8, true)
			_draw_four_star(Vector2(0.0, crown_y - 16.0), 9.0 + energy * 3.0, 2.2, Color(Bg.COL_ICE_WHITE, alpha_env * vis))
			var foot_y := hh + 12.0
			draw_line(Vector2(-crown_w * 0.85, foot_y), Vector2(crown_w * 0.85, foot_y), Color(outer_col, outer_col.a * vis), 1.5, true)
			_draw_diamond(Vector2(0.0, foot_y), 6.0 * flip_sx, 8.0, Color(Bg.COL_WHITE_GOLD, alpha_env * vis))
			for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				var cp := Vector2(corner.x * (hw + 12.0), corner.y * (hh + 12.0))
				_draw_four_star(cp, 8.5 + energy * 2.5, 1.7, Color(Bg.COL_ICE_WHITE, 0.92 * alpha_env * vis))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


class BackBurstFx extends Bg.BaseLayer:
	var progress: float = 0.0
	var elapsed: float = 0.0
	var burst_at: float = 0.52
	var burst_t: float = 0.0
	var secondary_t: float = 0.0
	var tertiary_t: float = 0.0
	var center: Vector2 = Vector2.ZERO
	var radius: float = 200.0
	var alpha_env: float = 0.0
	var _rays: Array[Dictionary] = []
	var _motes: Array[Dictionary] = []

	func reset_fx(seed_val: int) -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val
		_rays.clear()
		var ray_count := 24
		for i in ray_count:
			var is_major := (i % 3 == 0)
			_rays.append({
				"angle": float(i) * (TAU / float(ray_count)) + rng.randf_range(-0.04, 0.04),
				"len": rng.randf_range(2.35, 3.35) if is_major else rng.randf_range(1.45, 2.25),
				"half_w": rng.randf_range(0.055, 0.095) if is_major else rng.randf_range(0.025, 0.050),
				"major": is_major,
				"phase": rng.randf_range(0.0, TAU),
			})
		_motes.clear()
		for i in 54:
			_motes.append({
				"x_off": rng.randf_range(-2.15, 2.15),
				"y_start": rng.randf_range(-0.05, 1.35),
				"rise": rng.randf_range(0.65, 2.05),
				"sway": rng.randf_range(-0.26, 0.26),
				"sway_f": rng.randf_range(1.8, 4.6),
				"sz": rng.randf_range(3.0, 9.5),
				"delay": rng.randf_range(0.0, 0.45),
				"life": rng.randf_range(1.0, 2.0),
				"rot0": rng.randf_range(0.0, TAU),
				"rot_spd": rng.randf_range(-2.2, 2.2),
				"is_star": rng.randf() > 0.52,
			})

	func _draw() -> void:
		if alpha_env <= 0.001:
			return
		# 1. 圣阳放射光冕（God Rays，从主卡背后平滑向外辐射，零锯齿、零硬边）
		var ray_env := smoothstep(0.08, burst_at + 0.04, elapsed) * (1.0 - smoothstep(0.76, 1.0, progress))
		var burst_boost := exp(-maxf(elapsed - burst_at, 0.0) * 3.8) if elapsed >= burst_at else 0.0
		if ray_env > 0.001:
			var rot_slow := elapsed * 0.065
			for ray in _rays:
				var shimmer := 0.72 + 0.28 * sin(elapsed * 2.8 + float(ray.phase))
				var ang := float(ray.angle) + rot_slow
				var r_len := radius * float(ray.len) * (0.72 + 0.28 * ray_env + burst_boost * 0.48)
				var hw_ang := float(ray.half_w) * (0.85 + burst_boost * 0.42)
				var base_a := (0.14 if bool(ray.major) else 0.08) * ray_env * shimmer * alpha_env + burst_boost * (0.16 if bool(ray.major) else 0.09) * alpha_env
				var col_core := Bg.COL_ICE_WHITE.lerp(astral_tint, 0.45) if bool(ray.major) else astral_tint.lerp(spirit_tint, 0.35)
				_draw_sun_ray(ang, r_len, hw_ang, col_core, clampf(base_a, 0.0, 0.42))

		# 2. 对称舒展的圣杯日轮光环涟漪（三波卡准主峰/二峰/三峰，全在主卡身后扩散）
		if burst_t > 0.0 and burst_t < 1.0:
			var bt := ease(burst_t, 0.30)
			var fade := 1.0 - smoothstep(0.18, 1.0, burst_t)
			draw_arc(center, radius * (0.68 + bt * 2.25), 0.0, TAU, 128, Color(astral_tint, 0.62 * fade * alpha_env), 3.4 * (1.0 - bt * 0.60), true)
			draw_arc(center, radius * (0.56 + bt * 1.72), 0.0, TAU, 112, Color(Bg.COL_ICE_WHITE, 0.76 * fade * alpha_env), 1.8 * (1.0 - bt * 0.50), true)
			# 八芒圣星虚线外环脉冲
			_draw_octagram_ring(center, radius * (0.62 + bt * 1.88), elapsed * 0.24, spirit_tint, 1.4, fade * 0.62 * alpha_env)

		if secondary_t > 0.0 and secondary_t < 1.0:
			var st := ease(secondary_t, 0.36)
			var sfade := (1.0 - st) * alpha_env
			draw_arc(center, radius * (0.72 + st * 2.05), 0.0, TAU, 112, Color(Bg.COL_WHITE_GOLD, 0.56 * sfade), 2.2 * (1.0 - st * 0.55), true)
			_draw_octagram_ring(center, radius * (0.58 + st * 1.62), -elapsed * 0.18, Bg.COL_CYAN_LIGHT, 1.2, sfade * 0.48)

		if tertiary_t > 0.0 and tertiary_t < 1.0:
			var tt := ease(tertiary_t, 0.42)
			draw_arc(center, radius * (0.80 + tt * 1.56), 0.0, TAU, 96, Color(Bg.COL_CYAN_LIGHT, (1.0 - tt) * 0.42 * alpha_env), 1.6, true)

		# 3. 外围优雅升腾的金色棱镜光晶与四角辉星（全部位于卡面后方与外周空间）
		if elapsed > 0.14:
			var local_e := elapsed - 0.14
			for m in _motes:
				var age := local_e - float(m.delay)
				if age <= 0.0 or age >= float(m.life):
					continue
				var u := age / float(m.life)
				var sx := center.x + float(m.x_off) * radius + sin(u * float(m.sway_f)) * float(m.sway) * radius
				var sy := center.y + (float(m.y_start) - u * float(m.rise)) * radius
				var m_alpha := sin(u * PI) * alpha_env * 0.90
				var rot := float(m.rot0) + age * float(m.rot_spd)
				var sz := float(m.sz) * (0.78 + 0.30 * (1.0 - u))
				var col: Color = Bg.COL_WHITE_GOLD.lerp(spirit_tint, 0.35)
				draw_set_transform(Vector2(sx, sy), rot, Vector2.ONE)
				if bool(m.is_star):
					_draw_four_star(Vector2.ZERO, sz * 1.15, sz * 0.24, Color(col, m_alpha * 0.78))
					_draw_four_star(Vector2.ZERO, sz * 0.65, sz * 0.14, Color(Bg.COL_ICE_WHITE, m_alpha * 0.96))
				else:
					_draw_diamond(Vector2.ZERO, sz * 0.46, sz, Color(col, m_alpha * 0.70))
					_draw_diamond(Vector2.ZERO, sz * 0.22, sz * 0.56, Color(Bg.COL_ICE_WHITE, m_alpha * 0.95))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	func _draw_sun_ray(angle: float, r_len: float, hw_ang: float, col: Color, alpha: float) -> void:
		if alpha <= 0.001:
			return
		var p_mid := center + Vector2(cos(angle), sin(angle)) * r_len
		var p_l := center + Vector2(cos(angle - hw_ang), sin(angle - hw_ang)) * r_len
		var p_r := center + Vector2(cos(angle + hw_ang), sin(angle + hw_ang)) * r_len
		var c_in := Color(col.r, col.g, col.b, alpha)
		var c_out := Color(col.r, col.g, col.b, 0.0)
		draw_polygon(PackedVector2Array([center, p_l, p_mid]), PackedColorArray([c_in, c_out, c_out]))
		draw_polygon(PackedVector2Array([center, p_mid, p_r]), PackedColorArray([c_in, c_out, c_out]))

	func _draw_octagram_ring(c: Vector2, r: float, rot: float, col: Color, width: float, alpha: float) -> void:
		if alpha <= 0.001:
			return
		for off: float in [0.0, PI * 0.25]:
			var pts := PackedVector2Array()
			for i in 5:
				var a: float = rot + off + float(i) * PI * 0.5
				pts.append(c + Vector2(cos(a), sin(a)) * r)
			draw_polyline(pts, Color(col, alpha), width, true)


class TitlePlate extends Bg.BaseLayer:
	var progress: float = 0.0
	var center: Vector2 = Vector2.ZERO
	var radius: float = 200.0
	var alpha_env: float = 0.0
	var title_sub: String = ""

	func _draw() -> void:
		if alpha_env <= 0.001:
			return
		var enter := ease(clampf((progress - 0.08) / 0.13, 0.0, 1.0), 0.24)
		if enter <= 0.001:
			return
		var title_a := enter * alpha_env
		var slide_y := (1.0 - enter) * 16.0
		var y_top := center.y + radius * 0.92 + slide_y
		var plate_w := minf(size.x * 0.72, radius * 3.55) * (0.72 + 0.28 * enter)
		var plate_h := maxf(102.0, radius * 0.42)
		var y_mid := y_top + plate_h * 0.5
		var half_w := plate_w * 0.5
		var core_w := plate_w * 0.26
		var c_edge := Color(0.036, 0.024, 0.008, 0.0)
		var c_mid := Color(0.052, 0.036, 0.012, 0.84 * title_a)
		draw_polygon(PackedVector2Array([Vector2(center.x - half_w, y_top), Vector2(center.x - core_w, y_top), Vector2(center.x - core_w, y_top + plate_h), Vector2(center.x - half_w, y_top + plate_h)]), PackedColorArray([c_edge, c_mid, c_mid, c_edge]))
		draw_rect(Rect2(center.x - core_w, y_top, core_w * 2.0, plate_h), c_mid)
		draw_polygon(PackedVector2Array([Vector2(center.x + core_w, y_top), Vector2(center.x + half_w, y_top), Vector2(center.x + half_w, y_top + plate_h), Vector2(center.x + core_w, y_top + plate_h)]), PackedColorArray([c_mid, c_edge, c_edge, c_mid]))
		_draw_tapered_beam(Vector2(center.x, y_top), 0.0, half_w * 1.08, 1.8, 0.7, astral_tint, Bg.COL_ICE_WHITE, title_a * 0.94)
		_draw_tapered_beam(Vector2(center.x, y_top + plate_h), 0.0, half_w * 0.94, 1.4, 0.5, astral_tint, Bg.COL_WHITE_GOLD, title_a * 0.84)
		for side: float in [-1.0, 1.0]:
			_draw_four_star(Vector2(center.x + side * half_w * 0.74, y_mid), 8.5, 2.0, Color(Bg.COL_ICE_WHITE, 0.90 * title_a))
		var en_size := maxi(10, roundi(radius * 0.048))
		var cn_size := maxi(28, roundi(radius * 0.180))
		var name_size := maxi(15, roundi(radius * 0.084))
		var sub_col := spirit_tint.lerp(Bg.COL_WHITE_GOLD, 0.42)
		_draw_centered_text(SerifEN, Vector2(0.0, y_top + plate_h * 0.24), "TRUE NAME RELEASE", en_size, Color(Bg.COL_CYAN_LIGHT, 0.92 * title_a), 3)
		_draw_centered_text(SerifCN, Vector2(0.0, y_top + plate_h * 0.65), "真 名 解 放", cn_size, Color(Bg.COL_ICE_WHITE, title_a), 7)
		_draw_centered_text(SerifCN, Vector2(0.0, y_top + plate_h * 0.92), title_sub, name_size, Color(sub_col, 0.96 * title_a), 4)

	func _draw_centered_text(font: Font, pos: Vector2, text: String, font_size: int, tint: Color, outline: int) -> void:
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, outline, Color(0.09, 0.055, 0.008, tint.a))
		draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, tint)
