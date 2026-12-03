shader_type canvas_item;
render_mode unshaded, blend_add;

uniform float strength : hint_range(0.0, 1.0) = 0.0;
uniform vec2 source_center = vec2(0.5, 0.64);
uniform vec4 light_color : source_color = vec4(0.40, 0.86, 1.0, 1.0);

void fragment() {
	vec2 p = UV - source_center;
	float pool = exp(-pow(p.x / 0.30, 2.0) - pow(p.y / 0.115, 2.0));
	float height = clamp(-p.y / 0.55, 0.0, 1.0);
	float beam_width = mix(0.19, 0.10, height);
	float shaft = exp(-pow(p.x / beam_width, 2.0));
	shaft *= smoothstep(-0.035, 0.07, -p.y) * (1.0 - smoothstep(0.46, 0.60, -p.y));
	float haze = exp(-pow(p.x / 0.40, 2.0) - pow(p.y / 0.31, 2.0));
	float mask = pool * 0.85 + shaft * 0.72 + haze * 0.17;
	vec3 tint = mix(light_color.rgb, vec3(0.90, 0.98, 1.0), clamp(strength * mask, 0.0, 1.0));
	COLOR = vec4(tint * (1.0 + strength * 2.5), clamp(mask * strength, 0.0, 1.0));
}
