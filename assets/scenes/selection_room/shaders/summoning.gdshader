shader_type canvas_item;
render_mode unshaded;

uniform float angle = 0.0;
uniform float visibility : hint_range(0.0, 1.0) = 0.0;
uniform float glow : hint_range(0.0, 3.0) = 0.0;
uniform vec4 ink : source_color = vec4(0.517647, 0.886275, 0.941176, 1.0);
uniform sampler2D circle_texture : filter_linear, repeat_disable;
uniform sampler2D halo_texture : filter_linear, repeat_disable;
uniform float content_scale = 1.18181818;

float trace_alpha(vec2 uv) {
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return 0.0;
	}
	return texture(circle_texture, uv).a;
}

void fragment() {
	float c = cos(angle);
	float s = sin(angle);
	vec2 uv = mat2(vec2(c, s), vec2(-s, c)) * (UV - vec2(0.5)) + vec2(0.5);
	float core = trace_alpha((uv - vec2(0.5)) * content_scale + vec2(0.5));
	float halo = texture(halo_texture, uv).a;
	vec3 light = mix(ink.rgb, vec3(0.79, 0.97, 1.0), clamp(glow / 3.0, 0.0, 1.0));
	float core_alpha = core * (0.65 + glow * 0.30);
	float halo_alpha = halo * glow * 0.95;
	vec3 soft_light = mix(ink.rgb, light, core);
	COLOR = vec4(soft_light, visibility * clamp(core_alpha + halo_alpha, 0.0, 1.0));
}
