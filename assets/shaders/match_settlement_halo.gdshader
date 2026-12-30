shader_type canvas_item;
render_mode unshaded;

uniform vec4 color_inner : source_color = vec4(0.941, 0.812, 0.482, 1.0);
uniform vec4 color_outer : source_color = vec4(0.408, 0.784, 1.0, 1.0);
uniform float pad_uv = 0.14;
uniform float pulse = 1.0;
uniform float intensity = 0.34;
uniform float shadow_alpha = 0.72;

float sd_round_box(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + vec2(r);
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 p = UV - vec2(0.5);
	vec2 card_half = vec2(0.5 - pad_uv);
	float d = max(0.0, sd_round_box(p, card_half, 0.014));
	float norm_d = d / max(pad_uv, 0.001);

	float halo = exp(-norm_d * norm_d * 4.6) * (1.0 - smoothstep(0.68, 1.02, norm_d));
	vec3 glow_rgb = mix(color_inner.rgb, color_outer.rgb, smoothstep(0.0, 0.75, norm_d));
	float glow_a = halo * intensity * pulse;

	vec2 sp = UV - vec2(0.5, 0.522);
	float sd = max(0.0, sd_round_box(sp, card_half * 0.99, 0.016));
	float shadow_mask = (1.0 - smoothstep(0.0, pad_uv * 0.62, sd)) * shadow_alpha;

	float out_a = shadow_mask + glow_a * (1.0 - shadow_mask);
	vec3 out_rgb = (vec3(0.0) * shadow_mask + glow_rgb * glow_a * (1.0 - shadow_mask)) / max(out_a, 0.0001);
	COLOR = vec4(out_rgb, clamp(out_a, 0.0, 1.0));
}
