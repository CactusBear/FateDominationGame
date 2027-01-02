shader_type canvas_item;
render_mode unshaded;

// 真名解放专属着色器：
// mode == 0: 巨型英灵立绘虚影（仅取 0..portrait_cut_y 立绘区，宽幅柔边羽化 + 星穹冰蓝/英灵本命色微染 + 轻色散）
// mode == 1: 垂直灵基错位残影（低饱和幽影 + 锐利微光边框）
// mode == 2: 实体主卡（is_back==1 为金色封印卡背带裂隙辉光；is_back==0 为完整从者总览卡带棱镜虹扫光）
uniform int mode = 0;
uniform int bg_mode = 0;
uniform int is_back = 0;
uniform vec4 portrait_crop = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec4 astral_tint : source_color = vec4(0.95, 0.78, 0.36, 1.0);
uniform vec4 spirit_tint : source_color = vec4(1.0, 0.90, 0.62, 1.0);
uniform vec4 core_tint : source_color = vec4(1.0, 0.98, 0.92, 1.0);
uniform float alpha_mult : hint_range(0.0, 2.0) = 1.0;
uniform float energy : hint_range(0.0, 2.5) = 0.0;
uniform float sheen_pos : hint_range(-1.5, 2.5) = -1.5;
uniform float chroma_shift : hint_range(0.0, 0.08) = 0.0;
uniform float seal_crack : hint_range(0.0, 1.5) = 0.0;
uniform float soft_edge : hint_range(0.0, 0.35) = 0.14;

void fragment() {
	if (mode == 0) {
		// 由图像特征动态决定的 portrait_crop（自制满版/透明底卡默认完整 0..1，绝不误切）。
		vec2 p_uv = vec2(mix(portrait_crop.x, portrait_crop.z, UV.x), mix(portrait_crop.y, portrait_crop.w, UV.y));
		vec4 tc = texture(TEXTURE, clamp(p_uv, vec2(0.0), vec2(1.0)));
		vec4 tl = texture(TEXTURE, clamp(p_uv + vec2(-chroma_shift, chroma_shift * 0.1), vec2(0.0), vec2(1.0)));
		vec4 tr = texture(TEXTURE, clamp(p_uv + vec2(chroma_shift, -chroma_shift * 0.1), vec2(0.0), vec2(1.0)));
		vec3 rgb = vec3(tl.r, tc.g, tr.b);
		float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
		// 低饱和幽灵化 + 圣金/微染双色调，既能认出英灵轮廓又绝不抢主卡风头。
		vec3 ghost = mix(vec3(luma), rgb, 0.48);
		vec3 duo = mix(astral_tint.rgb, spirit_tint.rgb, smoothstep(0.20, 0.82, luma));
		ghost = mix(ghost * duo * 1.18, duo * (0.36 + luma * 0.92), 0.46);
		// 四周宽幅柔和羽化，透明底 PNG 直接保留原轮廓柔化。
		float fx = (bg_mode == 1) ? 1.0 : (smoothstep(0.0, soft_edge * 1.85, UV.x) * smoothstep(1.0, 1.0 - soft_edge * 1.85, UV.x));
		float fy = (bg_mode == 1) ? smoothstep(1.0, 0.72, UV.y) : (smoothstep(0.0, soft_edge * 1.45, UV.y) * smoothstep(1.0, 1.0 - soft_edge * 2.15, UV.y));
		float rim_halo = max(0.0, abs(tl.r - tr.r) + abs(tl.b - tr.b)) * 0.42;
		ghost += mix(astral_tint.rgb, core_tint.rgb, 0.5) * rim_halo * (0.38 + energy * 0.42);
		float base_a = (bg_mode == 1) ? smoothstep(0.06, 0.45, tc.a) : (tc.a * (0.36 + smoothstep(0.08, 0.65, luma) * 0.54));
		float a = base_a * fx * fy * alpha_mult;
		COLOR = vec4(clamp(ghost, vec3(0.0), vec3(1.32)), clamp(a, 0.0, 1.0));
	} else if (mode == 1) {
		// 垂直错位灵基残影：按同一通用 portrait_crop 渲染柔边剪影与纤细星辉边线。
		vec2 p_uv = vec2(mix(portrait_crop.x, portrait_crop.z, UV.x), mix(portrait_crop.y, portrait_crop.w, UV.y));
		vec4 tc = texture(TEXTURE, clamp(p_uv, vec2(0.0), vec2(1.0)));
		float luma = dot(tc.rgb, vec3(0.299, 0.587, 0.114));
		vec3 tint = mix(astral_tint.rgb, spirit_tint.rgb, 0.35);
		vec3 col = mix(vec3(luma) * tint, tint * (0.55 + luma * 0.8), 0.65);
		float edge_d = min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y));
		float border = (bg_mode == 1) ? 0.0 : ((1.0 - smoothstep(0.0, 0.018, edge_d)) * 0.72);
		col += mix(tint, core_tint.rgb, 0.6) * border;
		float fade = (bg_mode == 1) ? 1.0 : (smoothstep(0.0, 0.08, UV.x) * smoothstep(1.0, 0.92, UV.x)
			* smoothstep(0.0, 0.08, UV.y) * smoothstep(1.0, 0.88, UV.y));
		float a = clamp(fade * (0.28 + luma * 0.38) + border * 0.48, 0.0, 1.0) * tc.a * alpha_mult;
		COLOR = vec4(col, a);
	} else if (is_back == 1) {
		// 封印卡背：沉稳圣金微暗底 + 从中央竖轴亮起的破封裂隙光芒。
		vec4 tex = texture(TEXTURE, UV);
		vec3 col = tex.rgb;
		float luma = dot(col, vec3(0.299, 0.587, 0.114));
		col = mix(col * 0.86, col * vec3(1.04, 1.02, 1.12), seal_crack * 0.5);
		// 中央竖直破封能量缝
		float dx = abs(UV.x - 0.5);
		float seam = exp(-pow(dx / (0.018 + seal_crack * 0.055), 2.0)) * seal_crack;
		float seam_core = exp(-pow(dx / (0.004 + seal_crack * 0.010), 2.0)) * seal_crack;
		// 符文高亮透光
		float glyph = smoothstep(0.45, 0.85, luma) * seal_crack;
		vec3 glow_col = mix(astral_tint.rgb, core_tint.rgb, 0.65);
		col += glow_col * (seam * 0.75 + glyph * 0.42);
		col += core_tint.rgb * seam_core * 1.15;
		float edge_d = min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y));
		float rim = (1.0 - smoothstep(0.0, 0.024, edge_d)) * (0.35 + seal_crack * 0.55);
		col += mix(astral_tint.rgb, spirit_tint.rgb, 0.5) * rim;
		COLOR = vec4(clamp(col, vec3(0.0), vec3(1.45)), tex.a * alpha_mult);
	} else {
		// 完整从者总览卡正面：保真原画，零遮挡；仅留极克制的柔光质感与细腻内缘光泽。
		vec4 tex = texture(TEXTURE, UV);
		vec3 col = tex.rgb;
		float luma = dot(col, vec3(0.299, 0.587, 0.114));
		col = mix(vec3(luma), col, 1.05);
		col = (col - 0.5) * 1.03 + 0.5;
		// 极细腻边缘扫光（避免强白光带遮盖卡面原画）
		float band = UV.x + (UV.y - 0.5) * 0.36;
		float core_beam = exp(-pow((band - sheen_pos) / 0.048, 2.0));
		col += core_tint.rgb * core_beam * 0.16;
		// 精致圣金内描边
		float edge_d = min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y));
		float rim = (1.0 - smoothstep(0.0, 0.018, edge_d)) * 0.42;
		col += mix(astral_tint.rgb, core_tint.rgb, 0.52) * rim * (0.45 + energy * 0.35);
		COLOR = vec4(clamp(col, vec3(0.0), vec3(1.25)), tex.a * alpha_mult);
	}
}
