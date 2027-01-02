shader_type canvas_item;
render_mode unshaded, blend_add;

uniform float heat : hint_range(0.0, 1.0) = 0.0;
uniform float edge_bias : hint_range(-1.0, 1.0) = 0.0;

void fragment() {
	// The origin follows the right edge of the fill, including during layout changes.
	vec2 p = UV * vec2(54.0, 26.0) - vec2(27.0, 20.0);
	vec3 ember = mix(vec3(1.0, 0.62, 0.14), vec3(1.0, 0.065, 0.01), smoothstep(0.0, 0.75, heat));
	float flicker = 0.92 + 0.08 * sin(TIME * 24.0);
	float glow = exp(-dot(p * vec2(0.12, 0.27), p * vec2(0.12, 0.27)));
	float core = 1.0 - smoothstep(0.9, 3.0, length(p));
	vec3 light = flicker * (ember * glow * (0.82 + heat * 0.46) + vec3(1.0, 0.91, 0.65) * core);
	for (int i = 0; i < 14; i++) {
		float seed = float(i) + 1.0;
		float t = fract(TIME * (1.7 + fract(seed * 0.373) + heat * 0.8) + seed * 0.618);
		float spread = fract(seed * 0.457) * 2.0 - 1.0;
		spread = mix(spread, sign(edge_bias) * abs(spread), abs(edge_bias));
		vec2 v = vec2(spread * 24.0, -15.0 - 19.0 * fract(seed * 0.719));
		vec2 pos = v * t + vec2(0.0, 19.0 * t * t);
		vec2 tail = normalize(v + vec2(0.0, 38.0 * t));
		vec2 d = p - pos;
		float dist = length(d - tail * clamp(dot(d, tail), -1.6, 0.0));
		float spark = (1.0 - smoothstep(0.35, 1.25, dist)) * (1.0 - t * t);
		light += mix(ember, vec3(1.0, 0.94, 0.74), 0.4 * (1.0 - t)) * spark * (i < 9 ? 1.0 : heat);
	}
	COLOR = vec4(light, 1.0);
}
