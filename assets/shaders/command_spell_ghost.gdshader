shader_type canvas_item;
render_mode unshaded;

// 0 = 纹章灼烧虚影（扣黑底，取上方 0..0.72 印记区域，输出纯发光 alpha）
// 1 = 两翼卡图虚影（柔边裁切 + 低饱和绯金染墨 + 轻微色散感）
// 2 = 实体主卡（完整展示御主令咒卡面 + 纹章自发光提亮 + 金属斜向高光扫过）
// bg_mode:
// 0 = 暗底任意色纹章（按亮度与饱和度智能提取，动态裁切 emblem_cut_y）
// 1 = 透明底 PNG（直接按 Alpha 通道提取，保护黑色/暗色纹章）
// 2 = 亮底 / 满版彩色插画（不硬抠底、不裁切，改为柔边整卡幽影）
uniform int mode = 0;
uniform int bg_mode = 0;
uniform float emblem_cut_y : hint_range(0.4, 1.0) = 0.72;
uniform vec4 tint : source_color = vec4(1.0, 0.22, 0.26, 1.0);
uniform vec4 hot_tint : source_color = vec4(1.0, 0.90, 0.66, 1.0);
uniform float alpha_mult : hint_range(0.0, 2.0) = 1.0;
uniform float heat : hint_range(0.0, 2.0) = 0.0;
uniform float sheen_pos : hint_range(-1.5, 2.5) = -1.5;
uniform float emblem_boost : hint_range(0.0, 3.0) = 0.0;
uniform float chroma_shift : hint_range(0.0, 0.08) = 0.0;
uniform float soft_edge : hint_range(0.0, 0.3) = 0.08;

float emblem_mask(sampler2D tex_src, vec2 uv) {
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > emblem_cut_y) {
		return 0.0;
	}
	vec4 tex = texture(tex_src, uv);
	float edge_fade = smoothstep(0.0, 0.04, uv.x) * smoothstep(1.0, 0.96, uv.x)
		* smoothstep(0.0, 0.03, uv.y);
	if (bg_mode == 1) {
		// 透明底 PNG：直接保留原 alpha，黑色/深色纹章不会被亮度阈值误抠空。
		return smoothstep(0.06, 0.45, tex.a) * edge_fade;
	}
	if (bg_mode == 2) {
		// 亮底/满版插画：不强行抠底，仅返回极弱边缘羽化权重，避免整块白底过曝。
		return 0.0;
	}
	// 暗底任意色纹章：兼顾高饱和冷/暖色与亮白纹章，不再写死偏心红色。
	float lum = max(tex.r, max(tex.g, tex.b));
	float low = min(tex.r, min(tex.g, tex.b));
	float sat = lum - low;
	float signal = max(lum * 0.92, sat * 1.35);
	float bottom_fade = (emblem_cut_y < 0.96) ? smoothstep(emblem_cut_y, max(0.0, emblem_cut_y - 0.06), uv.y) : smoothstep(1.0, 0.95, uv.y);
	return smoothstep(0.15, 0.52, signal) * tex.a * bottom_fade * edge_fade;
}

void fragment() {
	if (mode == 0) {
		if (bg_mode == 2) {
			// 亮底 / 满版自制卡：背后巨型虚影平滑退化为柔边整卡能量残影，绝不糊成大白块。
			vec4 tex_c = texture(TEXTURE, UV);
			vec4 tex_l = texture(TEXTURE, clamp(UV + vec2(-chroma_shift, 0.0), vec2(0.0), vec2(1.0)));
			vec4 tex_r = texture(TEXTURE, clamp(UV + vec2(chroma_shift, 0.0), vec2(0.0), vec2(1.0)));
			vec3 rgb = vec3(tex_l.r, tex_c.g, tex_r.b);
			float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
			vec3 ghost = mix(vec3(luma), rgb, 0.55);
			ghost = mix(ghost, tint.rgb * (0.65 + luma * 0.7), 0.36);
			float qf = smoothstep(0.0, soft_edge * 2.2, UV.x) * smoothstep(1.0, 1.0 - soft_edge * 2.2, UV.x)
				* smoothstep(0.0, soft_edge * 2.2, UV.y) * smoothstep(1.0, 1.0 - soft_edge * 2.2, UV.y);
			COLOR = vec4(ghost * qf, tex_c.a * qf * alpha_mult * 0.52);
		} else {
			// 将整张矩形 UV 映射到卡图有效纹章区（保留 0..emblem_cut_y 纵横范围）
			vec2 base_uv = vec2(UV.x, UV.y * emblem_cut_y);
			float m_c = emblem_mask(TEXTURE, base_uv);
			float m_l = emblem_mask(TEXTURE, base_uv + vec2(-chroma_shift, chroma_shift * 0.15));
			float m_r = emblem_mask(TEXTURE, base_uv + vec2(chroma_shift, -chroma_shift * 0.15));
			// 双层软外发光采样，消除硬边剪纸感
			float px1 = 0.010 + heat * 0.006;
			float px2 = 0.024 + heat * 0.014;
			float glow = 0.0;
			glow += emblem_mask(TEXTURE, base_uv + vec2(px1, 0.0));
			glow += emblem_mask(TEXTURE, base_uv + vec2(-px1, 0.0));
			glow += emblem_mask(TEXTURE, base_uv + vec2(0.0, px1 * emblem_cut_y));
			glow += emblem_mask(TEXTURE, base_uv + vec2(0.0, -px1 * emblem_cut_y));
			glow += emblem_mask(TEXTURE, base_uv + vec2(px2, px2 * emblem_cut_y)) * 0.55;
			glow += emblem_mask(TEXTURE, base_uv + vec2(-px2, px2 * emblem_cut_y)) * 0.55;
			glow += emblem_mask(TEXTURE, base_uv + vec2(px2, -px2 * emblem_cut_y)) * 0.55;
			glow += emblem_mask(TEXTURE, base_uv + vec2(-px2, -px2 * emblem_cut_y)) * 0.55;
			glow /= 6.2;

			float chroma_a = max(m_l, m_r) * 0.38;
			float core_a = max(m_c * 0.88, chroma_a);
			float total_a = clamp(core_a + glow * (0.85 + heat * 0.55), 0.0, 1.0);
			vec3 chroma_col = tint.rgb * m_l * 0.55 + hot_tint.rgb * m_r * 0.48;
			vec3 col = mix(tint.rgb, hot_tint.rgb, clamp(m_c * (0.28 + heat * 0.46), 0.0, 0.85));
			col = mix(chroma_col + tint.rgb * glow * 0.95, col, clamp(m_c * 0.92, 0.0, 1.0));
			col += tint.rgb * glow * (0.55 + heat * 0.45);
			float quad_fade = smoothstep(0.0, soft_edge, UV.x) * smoothstep(1.0, 1.0 - soft_edge, UV.x)
				* smoothstep(0.0, soft_edge, UV.y) * smoothstep(1.0, 1.0 - soft_edge, UV.y);
			COLOR = vec4(col * quad_fade, total_a * quad_fade * alpha_mult);
		}
	} else if (mode == 1) {
		// 翼展虚影：暗底/透明底突出纹章幽影；亮底/满版自动走柔和整卡幽影。
		vec4 tex = texture(TEXTURE, UV);
		vec4 tex_l = texture(TEXTURE, clamp(UV + vec2(-chroma_shift, 0.0), vec2(0.0), vec2(1.0)));
		vec4 tex_r = texture(TEXTURE, clamp(UV + vec2(chroma_shift, 0.0), vec2(0.0), vec2(1.0)));
		vec3 rgb = vec3(tex_l.r, tex.g, tex_r.b);
		float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
		float fade_x = smoothstep(0.0, soft_edge, UV.x) * smoothstep(1.0, 1.0 - soft_edge, UV.x);
		float fade_y = smoothstep(0.0, soft_edge, UV.y) * smoothstep(1.0, 1.0 - soft_edge * 1.2, UV.y);
		float frame_hint = (1.0 - smoothstep(0.0, 0.025, min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y)))) * 0.42;
		if (bg_mode == 2) {
			vec3 card_ghost = mix(vec3(luma), rgb, 0.58);
			card_ghost = mix(card_ghost, tint.rgb * (0.5 + luma * 0.85), 0.38) + tint.rgb * frame_hint;
			COLOR = vec4(card_ghost, 0.48 * tex.a * fade_x * fade_y * alpha_mult);
		} else {
			float em = emblem_mask(TEXTURE, UV);
			float text_zone_fade = (emblem_cut_y < 0.96) ? smoothstep(min(1.0, emblem_cut_y + 0.12), max(0.0, emblem_cut_y - 0.10), UV.y) : 1.0;
			vec3 ghost_col = mix(tint.rgb * (0.5 + luma * 0.9), hot_tint.rgb, em * (0.35 + heat * 0.42));
			ghost_col += tint.rgb * frame_hint;
			float body_alpha = (em * 0.85 + smoothstep(0.08, 0.35, luma) * 0.22 * text_zone_fade + frame_hint * 0.55);
			COLOR = vec4(ghost_col, clamp(body_alpha, 0.0, 1.0) * ((bg_mode == 1) ? 1.0 : tex.a) * fade_x * fade_y * alpha_mult);
		}
	} else {
		// 实体主卡：完整保留原卡面信息，叠加暗红微光、纹章灼烧提亮与斜向扫光。
		vec4 tex = texture(TEXTURE, UV);
		vec3 col = tex.rgb;
		float luma = dot(col, vec3(0.299, 0.587, 0.114));
		col = mix(vec3(luma), col, 1.14);
		col = (col - 0.5) * 1.08 + 0.5;
		if (bg_mode == 0) {
			// 纯黑底轻微压入深酒红呼吸底色，让主卡与法阵融为一体而不死黑。
			float dark_mask = 1.0 - smoothstep(0.03, 0.16, max(col.r, max(col.g, col.b)));
			col = mix(col, tint.rgb * 0.12, dark_mask * (0.72 + heat * 0.2));
		}
		// 给暗底/透明底的纹章本身加上炽燃高亮（亮底/满版不额外叠加，保持原画质感）。
		if (bg_mode != 2) {
			float em = emblem_mask(TEXTURE, UV);
			col += mix(tint.rgb, hot_tint.rgb, clamp(0.20 + heat * 0.42, 0.0, 0.72)) * em * (0.28 + emblem_boost * 0.72);
		}
		// 斜向金属高光扫过。
		float band = UV.x + (UV.y - 0.5) * 0.46;
		float sheen_core = exp(-pow((band - sheen_pos) / 0.055, 2.0));
		float sheen_wide = exp(-pow((band - sheen_pos) / 0.16, 2.0));
		vec3 sheen_col = mix(hot_tint.rgb, vec3(1.0, 0.98, 0.92), 0.72);
		col += sheen_col * (sheen_core * 0.42 + sheen_wide * 0.16);
		// 微妙内描边亮泽。
		float edge_d = min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y));
		float rim = (1.0 - smoothstep(0.0, 0.022, edge_d)) * 0.55;
		col += mix(tint.rgb, hot_tint.rgb, 0.45) * rim * (0.55 + heat * 0.45);
		COLOR = vec4(clamp(col, vec3(0.0), vec3(1.4)), tex.a * alpha_mult);
	}
}
