shader_type canvas_item;
render_mode unshaded;

uniform vec4 accent : source_color = vec4(0.941, 0.812, 0.482, 1.0);
uniform vec4 accent_deep : source_color = vec4(0.490, 0.353, 0.110, 1.0);
uniform vec4 aura : source_color = vec4(0.408, 0.784, 1.0, 1.0);
uniform bool defeat = false;
uniform float ratio = 1.7778;
uniform float age = 0.0;
uniform vec2 parallax = vec2(0.0);

void fragment() {
	vec2 uv = UV;
	// Subtle zoom-in so blurred edges never show clamping seams
	vec2 base_uv = (uv - 0.5) * 0.78 + 0.5 + parallax * vec2(-0.012, -0.009);

	// Smooth golden-angle disc blur to dissolve fine card text into ambient light
	vec3 art = texture(TEXTURE, base_uv).rgb * 0.08;
	float total_w = 0.08;
	const float GOLDEN_ANGLE = 2.3999632;
	for (int i = 1; i <= 40; i++) {
		float fi = float(i) / 40.0;
		float rad = sqrt(fi) * 0.135;
		float a = float(i) * GOLDEN_ANGLE;
		float w = exp(-fi * 1.45);
		vec2 off = vec2(cos(a) / max(ratio * 0.68, 0.85), sin(a)) * rad;
		art += texture(TEXTURE, clamp(base_uv + off, vec2(0.002), vec2(0.998))).rgb * w;
		total_w += w;
	}
	art /= total_w;

	// Cinematic color grading matching the HTML backdrop filters
	float luma = dot(art, vec3(0.299, 0.587, 0.114));
	if (defeat) {
		art = mix(vec3(luma), art, 0.45);
		art = pow(max(art, vec3(0.0)), vec3(1.18)) * 0.34;
	} else {
		art = mix(vec3(luma), art, 1.12);
		art = pow(max(art, vec3(0.0)), vec3(1.08)) * 0.44;
	}

	// Stage base radial gradient
	vec2 stage_p = (uv - vec2(0.5, 0.42)) * vec2(ratio * 0.65, 1.0);
	float stage_d = length(stage_p);
	vec3 bg_center = defeat ? vec3(0.141, 0.035, 0.063) : mix(vec3(0.06, 0.08, 0.18), accent_deep.rgb * 0.55, 0.45);
	vec3 bg_mid = defeat ? vec3(0.045, 0.015, 0.030) : vec3(0.024, 0.031, 0.071);
	vec3 bg_edge = vec3(0.010, 0.012, 0.024);
	vec3 base_bg = mix(bg_center, bg_mid, smoothstep(0.0, 0.62, stage_d));
	base_bg = mix(base_bg, bg_edge, smoothstep(0.52, 1.15, stage_d));

	// Mix blurred master art over base stage
	vec3 color = mix(base_bg, art + base_bg * 0.42, 0.78);

	// Central atmospheric glow / defeat crimson heartbeat eclipse
	vec2 center_p = (uv - vec2(0.5, 0.40) + parallax * 0.008) * vec2(ratio, 1.0);
	float r = length(center_p);
	float a = atan(center_p.y, center_p.x);
	if (defeat) {
		float beat = 0.76 + 0.24 * (0.5 + 0.5 * sin(age * 1.55) + 0.18 * pow(max(0.0, sin(age * 3.1 - 0.8)), 4.0));
		float eclipse = exp(-r * r * 6.5) * beat;
		color += vec3(0.84, 0.15, 0.24) * eclipse * 0.42;
		color += vec3(0.36, 0.04, 0.09) * exp(-r * r * 2.8) * 0.35;
	} else {
		float glow = exp(-r * r * 6.8);
		float inner = exp(-r * r * 14.0);
		color += accent.rgb * inner * 0.28 + aura.rgb * glow * 0.16;

		// Soft rotating god rays
		float spin = a - age * 0.088;
		float ray_a = smoothstep(0.45, 0.98, cos(spin * 8.0)) * 0.65;
		float ray_b = smoothstep(0.60, 0.99, cos(spin * 12.0 + 1.1)) * 0.45;
		float ray_mask = exp(-r * r * 3.2) * smoothstep(0.03, 0.18, r);
		color += mix(accent.rgb, aura.rgb, 0.35) * (ray_a + ray_b) * ray_mask * 0.22 * smoothstep(0.0, 1.0, age);
	}

	// Deep cinematic vignette + top/bottom dark veils
	float vignette = 1.0 - smoothstep(0.28, 1.08, length((uv - 0.5) * vec2(1.18, 1.05))) * (defeat ? 0.84 : 0.76);
	float top_veil = smoothstep(0.0, 0.32, uv.y) * 0.42 + 0.58;
	color *= vignette * top_veil;

	COLOR = vec4(color, 1.0);
}
