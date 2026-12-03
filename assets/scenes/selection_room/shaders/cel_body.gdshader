shader_type spatial;
render_mode unshaded;
uniform vec4 base_color : source_color = vec4(0.72, 0.08, 0.15, 1.0);
uniform vec3 key_direction = vec3(-0.45, 0.82, 0.35);
varying vec3 world_normal;
void vertex() {
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}
void fragment() {
	float facing = dot(normalize(world_normal), normalize(key_direction));
	vec3 ink;
	if (facing > 0.28) {
		ink = base_color.rgb;
	} else {
		ink = base_color.rgb * vec3(0.28, 0.33, 0.52) + vec3(0.012, 0.008, 0.03);
	}
	float paint_axis = UV.x + 0.18 * UV.y;
	float painted_highlight = step(0.75, facing) * step(0.72,paint_axis) * (1.0-step(0.90,paint_axis));
	ink = mix(ink, mix(base_color.rgb, vec3(1.0,0.94,0.82),0.35),painted_highlight);
	ALBEDO = ink;
}
