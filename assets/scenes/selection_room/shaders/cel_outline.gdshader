shader_type spatial;
render_mode unshaded, cull_front;
uniform vec4 ink_color : source_color = vec4(0.025,0.018,0.04,1.0);
uniform float outline_width = 0.0032;
void vertex() {
	vec3 view_normal = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.xy += normalize(view_normal.xy + vec2(0.000001)) * outline_width * POSITION.w;
}
void fragment() {
	ALBEDO = ink_color.rgb;
}
