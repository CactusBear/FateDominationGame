shader_type canvas_item;
render_mode unshaded;

uniform vec4 color_top : source_color = vec4(1.0, 0.992, 0.949, 1.0);
uniform vec4 color_mid1 : source_color = vec4(0.969, 0.882, 0.627, 1.0);
uniform vec4 color_mid2 : source_color = vec4(0.835, 0.651, 0.290, 1.0);
uniform vec4 color_bottom : source_color = vec4(0.561, 0.384, 0.118, 1.0);
uniform float top_y = 0.0;
uniform float text_height = 64.0;
uniform float alpha_mult = 1.0;

varying float v_local_y;

void vertex() {
	v_local_y = VERTEX.y;
}

void fragment() {
	float t = clamp((v_local_y - top_y) / max(text_height, 1.0), 0.0, 1.0);
	vec3 grad;
	if (t < 0.34) {
		grad = mix(color_top.rgb, color_mid1.rgb, t / 0.34);
	} else if (t < 0.68) {
		grad = mix(color_mid1.rgb, color_mid2.rgb, (t - 0.34) / 0.34);
	} else {
		grad = mix(color_mid2.rgb, color_bottom.rgb, (t - 0.68) / 0.32);
	}
	vec4 glyph = texture(TEXTURE, UV);
	// Preserve alpha from Label's font glyph texture while coloring with metallic gradient
	COLOR = vec4(grad, glyph.a * COLOR.a * alpha_mult);
}
