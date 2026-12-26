shader_type canvas_item;
uniform vec4 tint : source_color = vec4(1.0);
uniform bool breathing = false;
uniform float breath_period : hint_range(0.1, 10.0) = 2.8;
uniform float breath_min : hint_range(0.0, 1.0) = 0.45;
uniform float breath_max : hint_range(1.0, 2.0) = 1.15;
uniform int wipe_mode : hint_range(0, 2) = 0;
uniform float wipe_progress : hint_range(0.0, 1.0) = 1.0;
uniform vec2 wipe_dir = vec2(0.45, -0.89);
uniform float wipe_softness : hint_range(0.005, 0.25) = 0.08;
uniform float sweep_strength : hint_range(0.0, 2.0) = 0.0;
uniform vec4 sweep_color : source_color = vec4(1.0, 0.96, 0.78, 1.0);

varying float layer_alpha;

void vertex() {
	layer_alpha = COLOR.a;
}

void fragment() {
	vec4 ink = texture(TEXTURE, UV);
	float glow = 1.0;
	if (breathing) {
		float pulse = 0.5 - 0.5 * cos(TIME * 6.28318530718 / breath_period);
		// 只调制半透明的辉光；实心符文和独立的数字不参与呼吸。
		float halo_weight = (1.0 - smoothstep(0.25, 0.85, ink.a)) * smoothstep(0.25, 0.32, length(UV - vec2(0.5)));
		glow = mix(1.0, mix(breath_min, breath_max, pulse), halo_weight);
	}
	float wipe_mask = 1.0;
	float sweep_glow = 0.0;
	if (wipe_mode != 0) {
		float dir_len = length(wipe_dir);
		vec2 dir = dir_len > 0.0001 ? (wipe_dir / dir_len) : vec2(0.0, -1.0);
		float span = max(0.001, 0.5 * (abs(dir.x) + abs(dir.y)));
		float u = clamp(dot(UV - vec2(0.5), dir) / (2.0 * span) + 0.5, 0.0, 1.0);
		float edge = mix(-wipe_softness, 1.0 + wipe_softness, wipe_progress);
		float outgoing = smoothstep(edge - wipe_softness, edge + wipe_softness, u);
		wipe_mask = wipe_mode == 1 ? 1.0 - outgoing : outgoing;
		float active = smoothstep(0.0, 0.06, wipe_progress) * (1.0 - smoothstep(0.94, 1.0, wipe_progress));
		float band = 1.0 - smoothstep(wipe_softness * 0.35, wipe_softness * 1.65, abs(u - edge));
		sweep_glow = band * sweep_strength * active;
	}
	vec3 final_rgb = mix(tint.rgb, sweep_color.rgb, clamp(sweep_glow, 0.0, 1.0));
	float final_alpha = clamp(ink.a * (glow * wipe_mask + sweep_glow * 0.65), 0.0, 1.0) * layer_alpha;
	COLOR = vec4(final_rgb, final_alpha);
}
